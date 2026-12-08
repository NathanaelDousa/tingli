import SwiftUI
import WebKit
import AVKit

/// Shows the right player for the media: YouTube's or Bilibili's official
/// embedded player (nothing is downloaded), or AVPlayer for a local file.
struct MediaPlayerView: View {
    let media: Media
    @ObservedObject var player: PlayerController

    var body: some View {
        switch media {
        case .file(let url):
            FilePlayerView(url: url, player: player)
        default:
            WebPlayerView(media: media, player: player)
        }
    }
}

// MARK: - Web players (YouTube, Bilibili)

struct WebPlayerView: NSViewRepresentable {
    let media: Media
    @ObservedObject var player: PlayerController

    func makeCoordinator() -> Coordinator { Coordinator(player: player) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(context.coordinator, name: "player")
        config.userContentController.addUserScript(WKUserScript(
            source: BilibiliLink.bridgeScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        // Bilibili serves its desktop player to a desktop Safari user agent.
        webView.customUserAgent = WebPlayerView.safariUserAgent
        player.attach(webView: webView, api: media.isBilibili ? "tp" : "player")
        load(media, in: webView)
        context.coordinator.loaded = media
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if context.coordinator.loaded != media {
            context.coordinator.loaded = media
            player.attach(webView: webView, api: media.isBilibili ? "tp" : "player")
            load(media, in: webView)
        }
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "player")
        webView.loadHTMLString("", baseURL: nil)
    }

    static let safariUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

    private func load(_ media: Media, in webView: WKWebView) {
        switch media {
        case .youtube(let id):
            webView.loadHTMLString(Self.youTubePage(id: id), baseURL: URL(string: Self.youTubeOrigin))
        case .bilibili(let bvid, let page):
            webView.load(URLRequest(url: BilibiliLink.playerURL(bvid: bvid, page: page)))
        case .file:
            break
        }
    }

    static let youTubeOrigin = "https://tingli.local"

    static func youTubePage(id: String) -> String {
        """
        <!DOCTYPE html>
        <html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          html, body { margin: 0; height: 100%; background: #000; overflow: hidden; }
          #player { position: absolute; inset: 0; width: 100%; height: 100%; }
        </style>
        </head><body>
        <div id="player"></div>
        <script src="https://www.youtube.com/iframe_api"></script>
        <script>
          var player;
          function post(m) { window.webkit.messageHandlers.player.postMessage(m); }
          function onYouTubeIframeAPIReady() {
            player = new YT.Player('player', {
              videoId: '\(id)',
              playerVars: { playsinline: 1, rel: 0, iv_load_policy: 3, cc_load_policy: 0, origin: '\(youTubeOrigin)' },
              events: {
                onReady: function () { post({ type: 'ready', duration: player.getDuration() }); },
                onStateChange: function (e) { post({ type: 'state', state: e.data }); },
                onError: function (e) { post({ type: 'error', code: e.data }); }
              }
            });
          }
          setInterval(function () {
            if (player && player.getCurrentTime) {
              post({ type: 'time', t: player.getCurrentTime(), d: player.getDuration ? player.getDuration() : 0 });
            }
          }, 50);
        </script>
        </body></html>
        """
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        let player: PlayerController
        var loaded: Media?

        init(player: PlayerController) { self.player = player }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            MainActor.assumeIsolated {
                switch type {
                case "time":
                    if let t = body["t"] as? Double, abs(t - player.currentTime) > 0.001 { player.currentTime = t }
                    if let d = body["d"] as? Double, d.isFinite, d > 0 { player.duration = d }
                    if let s = body["state"] as? Int { player.isPlaying = (s == 1 || s == 3) }
                case "state":
                    // 1 = playing, 2 = paused, 0 = ended, 3 = buffering
                    if let s = body["state"] as? Int { player.isPlaying = (s == 1 || s == 3) }
                case "meta":
                    let title = (body["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    let thumbnail = (body["thumbnail"] as? String)
                        .map { $0.replacingOccurrences(of: "http://", with: "https://") }
                        .flatMap { $0.isEmpty ? nil : URL(string: $0 + "@320w_180h.jpg") }
                    player.onMetadata?(title, thumbnail)
                case "ready":
                    player.isReady = true
                    if let d = body["duration"] as? Double, d.isFinite { player.duration = d }
                    player.errorMessage = nil
                    player.applyRate()
                case "error":
                    let code = body["code"] as? Int ?? 0
                    if code == -1 {
                        player.errorMessage = "Bilibili couldn't play this video here."
                    } else {
                        player.errorMessage = code == 101 || code == 150 || code == 152 || code == 153
                            ? "The owner of this video doesn't allow it to be played outside YouTube."
                            : "YouTube couldn't play this video (error \(code))."
                    }
                default: break
                }
            }
        }
    }
}

// MARK: - Local files

struct FilePlayerView: NSViewRepresentable {
    let url: URL
    @ObservedObject var player: PlayerController

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.player = player.attach(fileURL: url)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if player.fileURL != url { view.player = player.attach(fileURL: url) }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
    }
}

// MARK: - Controller

/// One interface to whichever player is showing.
@MainActor
final class PlayerController: ObservableObject {
    @Published var currentTime: Double = 0
    @Published var isPlaying = false
    @Published var isReady = false
    var duration: Double = 0
    /// The page found the video's title and cover picture.
    var onMetadata: ((String?, URL?) -> Void)?
    @Published var errorMessage: String?
    /// Playback speed, kept across seeks and reloads.
    private(set) var rate: Double = 1

    private weak var webView: WKWebView?
    private var api = "player"
    private(set) var fileURL: URL?
    private var avPlayer: AVPlayer?
    private var timeObserver: Any?
    private var observations: [NSKeyValueObservation] = []

    func reset() {
        currentTime = 0
        duration = 0
        isReady = false
        isPlaying = false
        errorMessage = nil
    }

    func attach(webView: WKWebView, api: String) {
        detachFile()
        self.webView = webView
        self.api = api
    }

    func attach(fileURL url: URL) -> AVPlayer {
        detachFile()
        webView = nil
        fileURL = url
        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        avPlayer = player
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.currentTime = time.seconds
                self.isPlaying = player.rate != 0
            }
        }
        observations = [
            item.observe(\.status) { [weak self] item, _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        switch item.status {
                        case .readyToPlay:
                            self.isReady = true
                            self.duration = item.duration.seconds.isFinite ? item.duration.seconds : 0
                        case .failed:
                            self.errorMessage = "This file can't be played: \(item.error?.localizedDescription ?? "unknown error")."
                        default: break
                        }
                    }
                }
            },
            player.observe(\.rate) { [weak self] p, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.isPlaying = p.rate != 0 } }
            },
        ]
        return player
    }

    private func detachFile() {
        if let timeObserver { avPlayer?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        observations = []
        avPlayer?.pause()
        avPlayer = nil
        fileURL = nil
    }

    func play() {
        if let avPlayer { avPlayer.playImmediately(atRate: Float(rate)) } else { run("\(api).playVideo()") }
    }

    func pause() {
        if let avPlayer { avPlayer.pause() } else { run("\(api).pauseVideo()") }
    }

    func togglePlay() { isPlaying ? pause() : play() }

    func setRate(_ rate: Double) {
        self.rate = rate
        applyRate()
    }

    func applyRate() {
        if let avPlayer {
            avPlayer.defaultRate = Float(rate)
            if avPlayer.rate != 0 { avPlayer.rate = Float(rate) }
        } else {
            run("\(api).setPlaybackRate(\(rate))")
        }
    }

    func seek(to seconds: Double, play: Bool = true) {
        let target = max(0, seconds)
        currentTime = target
        if let avPlayer {
            avPlayer.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            if play { self.play() }
        } else {
            run("\(api).seekTo(\(target), true);" + (play ? "\(api).playVideo();" : ""))
        }
    }

    private func run(_ js: String) {
        webView?.evaluateJavaScript("if (window.\(api) && \(api).seekTo) { \(js) }", completionHandler: nil)
    }
}

extension Media {
    var isBilibili: Bool { if case .bilibili = self { return true } else { return false } }
}
