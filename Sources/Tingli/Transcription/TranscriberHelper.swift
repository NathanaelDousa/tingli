import AppKit
import AVFAudio
import AVFoundation
import CoreMedia
import Speech
import WebKit

/// Messages the helper sends to the app, one JSON object per line on stdout.
struct HelperMessage: Codable {
    enum Kind: String, Codable { case status, model, segment, progress, done, error }
    struct Word: Codable { var t: String; var s: Double; var e: Double }

    var type: Kind
    var text: String?
    var words: [Word]?
    var heard: Double?
    var finalized: Double?
    var fraction: Double?
}

/// Runs as a separate, windowless copy of the app:
/// `Tingli --transcribe <target> --source youtube|bilibili|file --from <seconds> --rate <speed>`.
///
/// It plays the video in a hidden YouTube player, ahead of the person watching
/// and faster than real time, with its sound muted at the system level. It
/// listens to that player's audio only, transcribes it on-device, and reports
/// each word with the exact video time it is spoken.
@MainActor
final class TranscriberHelper: NSObject, WKScriptMessageHandler {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--transcribe"), i + 1 < args.count else { return }
        func value(_ flag: String) -> Double? {
            guard let j = args.firstIndex(of: flag), j + 1 < args.count else { return nil }
            return Double(args[j + 1])
        }
        let source = args.firstIndex(of: "--source").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "youtube"
        let helper = TranscriberHelper(target: args[i + 1], source: source,
                                       from: value("--from") ?? 0, rate: value("--rate") ?? 2)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        helper.start()
        app.run()
        exit(0)
    }

    /// YouTube id, "BVid:page" for Bilibili, or a file path.
    let target: String
    let source: String
    let from: Double
    let rate: Double
    /// The page's player object: YouTube's, or our bridge on Bilibili.
    private var api: String { source == "bilibili" ? "tp" : "player" }

    private var window: NSWindow?
    private var webView: WKWebView?
    private var timeline: AudioVideoTimeline
    private var tap: ProcessAudioTap?
    private var tappedProcesses: [AudioObjectID] = []
    private var listening = false
    private var playerReady = false
    private var beganPlayback = false
    private var ended = false
    private var lastVideoTime = 0.0

    // Audio pipeline (touched from the real-time audio queue).
    private let clock = AudioClock()
    private var analyzerFormat: AVAudioFormat?
    private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var analyzer: SpeechAnalyzer?

    init(target: String, source: String, from: Double, rate: Double) {
        self.target = target
        self.source = source
        self.from = from
        // A file is read directly: its audio time is its video time.
        self.rate = source == "file" ? 1 : rate
        self.timeline = AudioVideoTimeline(rate: self.rate)
    }

    // MARK: Startup

    private var activity: NSObjectProtocol?

    func start() {
        watchParent()
        // Keep macOS from napping this windowless process.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical, .idleSystemSleepDisabled],
            reason: "Transcribing video audio")
        Task {
            do {
                try await prepareSpeech()
                if source == "file" {
                    try readFile()
                } else {
                    loadPlayer()
                    startWatchingAudioProcesses()
                }
                startProgressReports()
            } catch {
                fail("Couldn't start transcription: \(error.localizedDescription)")
            }
        }
    }

    private func prepareSpeech() async throws {
        send(.init(type: .status, text: "Preparing Mandarin speech recognition…"))
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "zh-CN")) else {
            throw HelperError("Mandarin speech recognition isn't available on this Mac.")
        }
        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [],
            attributeOptions: [.audioTimeRange]
        )

        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            send(.init(type: .model, fraction: 0))
            let progress = request.progress
            let reporter = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.send(.init(type: .model, fraction: progress.fractionCompleted)) }
            }
            defer { reporter.invalidate() }
            try await request.downloadAndInstall()
            send(.init(type: .model, fraction: 1))
        }

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw HelperError("No audio format available for speech recognition.")
        }
        analyzerFormat = format
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        inputContinuation = continuation
        try await analyzer.start(inputSequence: stream)

        Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    self?.handle(result)
                }
            } catch {
                self?.fail("Speech recognition stopped: \(error.localizedDescription)")
            }
        }
    }

    // MARK: Hidden player

    private func loadPlayer() {
        send(.init(type: .status, text: "Listening ahead…"))
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(self, name: "player")

        // Off-screen, so it is never seen, but still a real window so WebKit
        // keeps playing at full speed.
        let frame = NSRect(x: -30000, y: -30000, width: 640, height: 360)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        // A hidden page normally gets its timers and media slowed down. This
        // player must run at full speed, so opt out where WebKit allows it.
        for key in ["hiddenPageDOMTimerThrottlingEnabled", "pageVisibilityBasedProcessSuppressionEnabled",
                    "hiddenPageCSSAnimationSuspensionEnabled"] {
            let setter = NSSelectorFromString("_set" + key.prefix(1).uppercased() + key.dropFirst() + ":")
            if config.preferences.responds(to: setter) { config.preferences.setValue(false, forKey: key) }
        }
        let webView = WKWebView(frame: NSRect(origin: .zero, size: frame.size), configuration: config)
        if webView.responds(to: NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")) {
            webView.setValue(false, forKey: "windowOcclusionDetectionEnabled")
        }
        window.contentView = webView
        window.orderFrontRegardless()
        self.window = window
        self.webView = webView

        if source == "bilibili" {
            let parts = target.split(separator: ":")
            let page = parts.count > 1 ? Int(parts[1]) ?? 1 : 1
            config.userContentController.addUserScript(WKUserScript(
                source: BilibiliLink.bridgeScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            webView.customUserAgent = WebPlayerView.safariUserAgent
            webView.load(URLRequest(url: BilibiliLink.playerURL(bvid: String(parts[0]), page: page, start: from)))
            return
        }

        let origin = "https://tingli.local"
        let html = """
        <!DOCTYPE html><html><head><style>html,body{margin:0;background:#000}</style></head><body>
        <div id="player"></div>
        <script src="https://www.youtube.com/iframe_api"></script>
        <script>
          var player;
          function post(m) { window.webkit.messageHandlers.player.postMessage(m); }
          function onYouTubeIframeAPIReady() {
            player = new YT.Player('player', {
              width: 640, height: 360, videoId: '\(target)',
              playerVars: { playsinline: 1, start: \(Int(from)), origin: '\(origin)' },
              events: {
                onReady: function () {
                  // Volume 0 rather than mute: YouTube won't unmute a video that
                  // started muted, but the audio stream must exist for the tap.
                  player.setVolume(0);
                  player.setPlaybackRate(\(rate));
                  post({ type: 'ready', duration: player.getDuration() });
                },
                onStateChange: function (e) { post({ type: 'state', state: e.data }); },
                onError: function (e) { post({ type: 'error', code: e.data }); }
              }
            });
          }
          setInterval(function () {
            if (player && player.getCurrentTime) {
              post({ type: 'time', t: player.getCurrentTime(), state: player.getPlayerState(), rate: player.getPlaybackRate() });
            }
          }, 40);
        </script></body></html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: origin))
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        MainActor.assumeIsolated {
            switch type {
            case "time":
                guard let t = body["t"] as? Double else { return }
                lastVideoTime = t
                let state = body["state"] as? Int ?? -1
                if beganPlayback, (body["rate"] as? Double).map({ abs($0 - rate) > 0.01 }) == true {
                    run("\(api).setPlaybackRate(\(rate))")
                }
                // Only a playing player gives a trustworthy anchor.
                if listening && state == 1 {
                    timeline.add(audio: clock.seconds, video: t)
                }
            case "ready":
                if source == "bilibili" { run("tp.setVolume(0); tp.setPlaybackRate(\(rate));") }
                playerReady = true
                beginIfPossible()
                // WebKit may only open its audio stream once something plays:
                // start silently (volume 0) if the tap hasn't attached by then.
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.tap == nil else { return }
                        self.run("\(self.api).setVolume(0); \(self.api).playVideo();")
                    }
                }
            case "state":
                if body["state"] as? Int == 0 { finish() }
            case "error":
                let code = body["code"] as? Int ?? 0
                fail(code == -1 ? "Bilibili couldn't play this video, so it can't be transcribed."
                     : code == 101 || code == 150 || code == 152 || code == 153
                     ? "This video can't be played outside YouTube, so it can't be transcribed."
                     : "YouTube couldn't play this video (error \(code)).")
            default:
                break
            }
        }
    }

    private func run(_ js: String) {
        webView?.evaluateJavaScript("if (window.\(api) && \(api).seekTo) { \(js) }", completionHandler: nil)
    }

    // MARK: Audio capture

    /// WebKit starts its audio process only once playback begins, so keep
    /// looking and (re)attach the tap whenever our set of audio processes changes.
    private func startWatchingAudioProcesses() {
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshTap() }
        }
    }

    private func refreshTap() {
        let processes = AudioProcesses.owned().sorted()
        guard !processes.isEmpty, processes != tappedProcesses else { return }
        tappedProcesses = processes
        tap?.stop()
        do {
            let clock = self.clock
            guard let analyzerFormat else { return }
            var converter: AVAudioConverter?
            let continuation = inputContinuation
            tap = try ProcessAudioTap(processes: processes, muted: true) { buffer in
                if converter == nil || converter?.inputFormat != buffer.format {
                    converter = AVAudioConverter(from: buffer.format, to: analyzerFormat)
                }
                guard let converter, let converted = Self.convert(buffer, with: converter) else { return }
                if Self.debug { Self.logLevel(converted) }
                // Buffers go in back to back, so the recognizer's timeline is
                // exactly our audio clock.
                _ = clock.advance(by: converted.frameLength, sampleRate: analyzerFormat.sampleRate)
                continuation?.yield(AnalyzerInput(buffer: converted))
            }
        } catch {
            fail("Couldn't listen to the video's audio: \(error.localizedDescription). Allow Tingli to record system audio in System Settings › Privacy & Security.")
            return
        }

        beginIfPossible()
    }

    /// Once the player is loaded and its audio is being captured (and silenced
    /// at the system level), turn its volume up and play from the start point.
    private func beginIfPossible() {
        guard playerReady, tap != nil, !beganPlayback else { return }
        beganPlayback = true
        run("\(api).setVolume(100); \(api).unMute(); \(api).setPlaybackRate(\(rate)); \(api).seekTo(\(from), true); \(api).playVideo();")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated { self?.listening = true }
        }
    }

    /// `TINGLI_DEBUG=1` prints the captured audio level to stderr.
    nonisolated static let debug = ProcessInfo.processInfo.environment["TINGLI_DEBUG"] != nil
    nonisolated(unsafe) private static var levelCount = 0
    nonisolated private static func logLevel(_ buffer: AVAudioPCMBuffer) {
        levelCount += 1
        guard levelCount % 50 == 0 else { return }
        var peak: Float = 0
        if let f = buffer.floatChannelData?[0] {
            for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(f[i])) }
        } else if let i16 = buffer.int16ChannelData?[0] {
            for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(Float(i16[i]) / 32768)) }
        }
        FileHandle.standardError.write(Data("tap peak \(peak)\n".utf8))
    }

    nonisolated private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) -> AVAudioPCMBuffer? {
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil && output.frameLength > 0 ? output : nil
    }

    // MARK: Local files

    /// Audio time the recogniser has finalised, so file reading stays only a
    /// little ahead of it instead of loading a whole film into memory.
    private let finalizedAudio = LockedValue(0.0)

    /// Reads the file's audio straight into the recogniser, much faster than
    /// real time. File time is exact, so no player or tap is needed.
    private func readFile() throws {
        guard let analyzerFormat else { throw HelperError("Speech recognition isn't ready.") }
        let asset = AVURLAsset(url: URL(fileURLWithPath: target))
        let reader = try AVAssetReader(asset: asset)
        let duration = CMTimeGetSeconds(asset.duration)
        if from > 0 {
            reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), end: .positiveInfinity)
        }
        let audioTracks = asset.tracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else { throw HelperError("This file has no sound to transcribe.") }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: analyzerFormat.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: settings)
        reader.add(output)
        guard reader.startReading() else {
            throw HelperError("Couldn't read this file's audio: \(reader.error?.localizedDescription ?? "unknown error").")
        }
        guard let floatFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: analyzerFormat.sampleRate,
                                              channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: floatFormat, to: analyzerFormat) else {
            throw HelperError("Couldn't prepare the audio converter.")
        }

        timeline.add(audio: 0, video: from)
        listening = true
        let clock = self.clock
        let continuation = inputContinuation
        let start = from
        let finalized = finalizedAudio
        Thread.detachNewThread { [weak self] in
            while let sample = output.copyNextSampleBuffer() {
                guard let buffer = Self.pcmBuffer(from: sample, format: floatFormat),
                      let converted = Self.convert(buffer, with: converter) else { continue }
                let at = clock.advance(by: converted.frameLength, sampleRate: analyzerFormat.sampleRate)
                continuation?.yield(AnalyzerInput(buffer: converted))
                let now = at + Double(converted.frameLength) / analyzerFormat.sampleRate
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.timeline.add(audio: now, video: start + now) }
                }
                // Stay about a minute ahead of recognition.
                while now - finalized.value > 60 { Thread.sleep(forTimeInterval: 0.1) }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if reader.status == .failed {
                        self.fail("Couldn't read this file's audio: \(reader.error?.localizedDescription ?? "unknown error").")
                    } else {
                        self.lastVideoTime = duration
                        self.finish()
                    }
                }
            }
        }
    }

    nonisolated private static func pcmBuffer(from sample: CMSampleBuffer, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }

    // MARK: Results

    private func handle(_ result: SpeechTranscriber.Result) {
        guard result.isFinal else { return }
        var words: [HelperMessage.Word] = []
        for run in result.text.runs {
            let text = String(result.text[run.range].characters)
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            guard let range = run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self] else { continue }
            guard let start = timeline.videoTime(atAudio: range.start.seconds),
                  let end = timeline.videoTime(atAudio: range.end.seconds),
                  end >= start else { continue }
            words.append(.init(t: text, s: start, e: end))
        }
        if !words.isEmpty {
            send(.init(type: .segment, words: words))
        }
        finalizedAudio.value = result.resultsFinalizationTime.seconds
        let finalized = timeline.videoTime(atAudio: result.resultsFinalizationTime.seconds)
        send(.init(type: .progress, heard: heardVideoTime(), finalized: finalized))
        timeline.trim(before: result.resultsFinalizationTime.seconds - 30)
    }

    private func heardVideoTime() -> Double? {
        listening ? timeline.videoTime(atAudio: clock.seconds - 0.05) ?? timeline.anchors.last?.video : nil
    }

    private func startProgressReports() {
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.listening else { return }
                self.send(.init(type: .progress, heard: self.heardVideoTime()))
            }
        }
    }

    // MARK: Finishing

    private func finish() {
        guard !ended else { return }
        ended = true
        Task {
            // Let the last audio drain into the recognizer.
            try? await Task.sleep(for: .seconds(1))
            inputContinuation?.finish()
            try? await analyzer?.finalizeAndFinishThroughEndOfInput()
            try? await Task.sleep(for: .seconds(0.5))
            tap?.stop()
            send(.init(type: .done))
            exit(0)
        }
    }

    private func fail(_ message: String) {
        send(.init(type: .error, text: message))
        tap?.stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { exit(1) }
    }

    /// Quit when the app goes away (our stdin closes).
    private func watchParent() {
        Thread.detachNewThread {
            while FileHandle.standardInput.availableData.count > 0 {}
            exit(0)
        }
    }

    private func send(_ message: HelperMessage) {
        guard var data = try? JSONEncoder().encode(message) else { return }
        data.append(0x0A)
        FileHandle.standardOutput.write(data)
    }
}

struct HelperError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Seconds of audio fed to the recognizer so far; shared with the audio thread.
final class AudioClock: @unchecked Sendable {
    private let lock = NSLock()
    private var frames: Double = 0
    private var rate: Double = 16_000

    var seconds: Double {
        lock.lock(); defer { lock.unlock() }
        return frames / rate
    }

    /// Adds a buffer and returns the time at which it starts.
    func advance(by count: AVAudioFrameCount, sampleRate: Double) -> Double {
        lock.lock(); defer { lock.unlock() }
        rate = sampleRate
        let start = frames / rate
        frames += Double(count)
        return start
    }
}

/// A value shared between threads.
final class LockedValue<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
