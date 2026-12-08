import Foundation
import SwiftUI
import Translation
import Combine

struct StudyLine: Identifiable {
    let id: Int
    var start: Double
    var end: Double
    var text: String
    var tokens: [Token]
    var translation: String?
}

@MainActor
final class StudySession: ObservableObject {
    enum Source: Equatable {
        case none
        case automatic
        case file(String)
    }

    @Published var media: Media?
    /// The media's stable key (a YouTube id, "bili:…", "file:…").
    var videoID: String? { media?.key }
    @Published var lines: [StudyLine] = []
    @Published var source: Source = .none
    @Published var wordMeanings: [String: String] = [:]
    @Published var translationConfig: TranslationSession.Configuration?
    @Published var translationStatus: String?
    @Published var loadError: String?
    @Published var savedWords: [SavedWord] = [] { didSet { persistSavedWords() } }
    /// True while playback is held because the subtitles haven't caught up yet.
    @Published var waitingForSubtitles = false
    /// Shifts the subtitles against the video, in seconds (+ = subtitles later).
    @Published var syncOffset: Double = UserDefaults.standard.double(forKey: "syncOffset") {
        didSet { UserDefaults.standard.set(syncOffset, forKey: "syncOffset") }
    }

    enum SidebarTab: Hashable { case transcript, teacher }
    @Published var sidebarTab: SidebarTab = .transcript
    /// True while a text field has focus, so one-key shortcuts don't fire.
    @Published var isTyping = false
    let teacher = Teacher()
    let history = VideoHistory()
    lazy var discovery = Discovery(teacher: teacher, history: history, known: known)
    @Published var showDiscover = false
    /// Where to start once the player is ready (resuming, or jumping to a saved word).
    private var resumeAt: Double?
    private var readyWatch: AnyCancellable?
    private var lastHistoryTime: Double = -100
    /// Pause when playback reaches this video time (for "Listen" in shadowing).
    private var stopAt: Double?

    let player = PlayerController()
    let transcriber = TranscriptionService()
    let known = KnownWords()

    // Practice modes.
    @Published var loopLine = false
    @Published var autoPause = false
    @Published var speed: Double = 1 { didSet { player.setRate(speed) } }
    private var loopingLine: Int?
    private var pausedAfterLine: Int?
    private var lastLineIndex: Int?
    private var playerTimeWatch: AnyCancellable?

    private var cache: TranscriptCache?
    private var lineTranslations: [String: String] = [:]
    private var monitor: Timer?
    private var translationRetry: Timer?
    private var checkingAvailability = false
    private var translating = false
    private static var askedForLanguageDownload = false
    private var translationPending = false
    private var lastSave = Date.distantPast

    init() {
        if let data = UserDefaults.standard.data(forKey: "savedWords"),
           let words = try? JSONDecoder().decode([SavedWord].self, from: data) {
            savedWords = words
        }
        transcriber.onLines = { [weak self] lines in self?.receive(lines) }
        playerTimeWatch = player.$currentTime.sink { [weak self] t in
            MainActor.assumeIsolated {
                self?.applyPracticeModes(at: t)
                self?.recordPosition(t)
            }
        }
        player.onMetadata = { [weak self] title, thumbnail in
            guard let self, let media = self.media else { return }
            self.history.setDetails(media, title: title, thumbnail: thumbnail)
        }
        readyWatch = player.$isReady.sink { [weak self] ready in
            MainActor.assumeIsolated {
                guard ready, let self, let time = self.resumeAt else { return }
                self.resumeAt = nil
                self.player.seek(to: time, play: false)
            }
        }
        monitor = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepSubtitlesAhead() }
        }
        translationRetry = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.retryTranslationIfReady() }
        }
    }

    /// Remembers how far you got, every few seconds of watching.
    private func recordPosition(_ time: Double) {
        guard let media, player.isReady, resumeAt == nil, abs(time - lastHistoryTime) >= 5 else { return }
        lastHistoryTime = time
        history.update(media, position: time, duration: player.duration)
        history.setUnderstood(media, knownShare)
    }

    /// The video time the subtitles should show.
    var subtitleTime: Double { player.currentTime - syncOffset }

    // MARK: Opening

    /// Opens a YouTube or Bilibili link or a media file. Returns false if the
    /// text isn't something it can play.
    @discardableResult
    func openVideo(_ link: String) -> Bool {
        if let media = Media.parse(link) {
            open(media)
            return true
        }
        if BilibiliLink.isShortLink(link) {
            Task {
                if let media = await BilibiliLink.resolveShortLink(link) { open(media) }
            }
            return true
        }
        return false
    }

    /// Opens a video. With no time given, it picks up where you left off.
    func open(_ media: Media, at time: Double? = nil) {
        if media == self.media {
            if let time { player.seek(to: time) }
            return
        }
        if let current = self.media { history.update(current, position: player.currentTime, duration: player.duration) }
        transcriber.stop()
        self.media = media
        lines = []
        wordMeanings = [:]
        lineTranslations = [:]
        loadError = nil
        waitingForSubtitles = false
        loopLine = false
        autoPause = false
        player.reset()
        let saved = history.position(for: media) ?? 0
        resumeAt = time ?? (saved > 5 ? saved : nil)
        lastHistoryTime = -100
        history.opened(media)
        teacher.attach(videoKey: media.key, title: history.videos.first { $0.key == media.key }?.title)

        // Transcribe automatically, starting right away so the hidden player
        // gets a head start while you get ready to watch.
        source = .automatic
        cache = TranscriptCache.load(media: media) ?? TranscriptCache(videoID: media.cacheName)
        rebuildLines()
        if !lines.isEmpty { requestTranslation() }

        // A subtitle file next to a video file (same name) is used right away.
        if case .file(let url) = media {
            for ext in ["srt", "vtt"] {
                let sidecar = url.deletingPathExtension().appendingPathExtension(ext)
                if FileManager.default.fileExists(atPath: sidecar.path) {
                    loadSubtitles(from: sidecar)
                    if source != .automatic { return }
                }
            }
        }
        if cache?.complete != true, cache?.coverage.range(containing: 0) == nil {
            transcriber.start(media: media, from: 0)
        }
    }

    func closeVideo() {
        if let media { history.update(media, position: player.currentTime, duration: player.duration) }
        resumeAt = nil
        transcriber.stop()
        saveCache(force: true)
        media = nil
        lines = []
        source = .none
        cache = nil
        waitingForSubtitles = false
    }

    func loadSubtitles(from url: URL) {
        loadError = nil
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        guard let data = try? Data(contentsOf: url) else {
            loadError = "Couldn't read \(url.lastPathComponent)."
            return
        }
        let content = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(decoding: data, as: UTF8.self)
        let cues = SubtitleParser.parse(content)
        guard !cues.isEmpty else {
            loadError = "\(url.lastPathComponent) doesn't look like an .srt or .vtt subtitle file."
            return
        }
        guard cues.contains(where: { ChineseText.containsHan($0.text) }) else {
            loadError = "These subtitles don't contain any Chinese text."
            return
        }

        transcriber.stop()
        waitingForSubtitles = false
        source = .file(url.lastPathComponent)
        lines = cues.enumerated().map { index, cue in
            StudyLine(id: index, start: cue.start, end: cue.end, text: cue.text,
                      tokens: ChineseText.tokens(for: cue), translation: cue.providedTranslation)
        }
        requestTranslation()
    }

    /// Go back to automatic subtitles after using a file.
    func useAutomaticSubtitles() {
        guard let media else { return }
        source = .automatic
        cache = TranscriptCache.load(media: media) ?? TranscriptCache(videoID: media.cacheName)
        rebuildLines()
        keepSubtitlesAhead()
    }

    // MARK: Automatic subtitles

    private func receive(_ new: [TimedLine]) {
        guard source == .automatic, var cache else { return }
        if cache.merge(new) {
            self.cache = cache
            rebuildLines()
            requestTranslation()
        }
        updateCoverage()
        saveCache()
    }

    private func updateCoverage() {
        guard var cache else { return }
        let end = transcriber.frontier.isFinite ? transcriber.frontier : (player.duration > 0 ? player.duration : transcriber.finalizedUntil)
        cache.coverage.add(transcriber.runStart, end)
        if transcriber.phase == .finished { cache.complete = cache.coverage.range(containing: 0) != nil && cache.coverage.ranges.count == 1 }
        self.cache = cache
    }

    private func rebuildLines() {
        guard let cache else { return }
        lines = cache.lines.enumerated().map { index, line in
            StudyLine(id: index, start: line.start, end: line.end, text: line.text,
                      tokens: ChineseText.tokens(text: line.text, charTimes: line.charTimes),
                      translation: lineTranslations[line.text])
        }
    }

    /// Runs four times a second: keeps the hidden transcriber ahead of you, holds
    /// playback when you catch up with it, and follows your seeks.
    private func keepSubtitlesAhead() {
        guard source == .automatic, let id = media, cache != nil else { return }
        if transcriber.isRunning || transcriber.phase == .finished { updateCoverage() }
        guard let cache else { return }
        if cache.complete {
            releaseHold()
            return
        }

        let t = player.currentTime
        let covered = cache.coverage.range(containing: t)
        let runFrontier = transcriber.frontier
        let runCoversT = transcriber.isRunning && transcriber.runStart - 1 <= t && t <= runFrontier + 30

        // You jumped somewhere that isn't transcribed and isn't about to be:
        // start listening from there.
        if covered == nil && !runCoversT && !(transcriber.phase.isFailure) {
            transcriber.start(media: id, from: max(0, t - 1))
        }

        // Coming up on the end of what's transcribed: continue from there.
        if let covered, !transcriber.isRunning, !transcriber.phase.isFailure,
           covered.end - t < 60, player.duration == 0 || covered.end < player.duration - 1 {
            transcriber.start(media: id, from: covered.end)
        }

        // The run reached a stretch that is already done: skip past it.
        if transcriber.isRunning, let next = cache.coverage.next(after: transcriber.runStart + 1),
           runFrontier > next.start + 2 {
            if player.duration == 0 || next.end < player.duration - 1 {
                transcriber.start(media: id, from: next.end)
            } else {
                transcriber.stop()
            }
        }

        // Hold playback while the subtitles catch up, like video buffering.
        let ahead = (covered?.end ?? runFrontier) - t
        if transcriber.isRunning && (covered == nil || covered!.end <= runFrontier + 0.1) {
            if player.isPlaying && ahead < 0.6 {
                player.pause()
                waitingForSubtitles = true
            } else if waitingForSubtitles && ahead > 5 {
                releaseHold()
            }
        } else {
            releaseHold()
        }
    }

    private func releaseHold() {
        guard waitingForSubtitles else { return }
        waitingForSubtitles = false
        player.play()
    }

    private func saveCache(force: Bool = false) {
        guard let cache, force || Date().timeIntervalSince(lastSave) > 3 else { return }
        lastSave = Date()
        cache.save()
    }

    // MARK: Translation (on-device, Apple Translation framework)

    /// Lines still without English: once the language pack is installed (for
    /// example after you download it), translate them without being asked.
    private func retryTranslationIfReady() {
        guard !translating, !checkingAvailability,
              lines.contains(where: { $0.translation == nil }) else { return }
        checkingAvailability = true
        Task {
            let status = await LanguageAvailability().status(
                from: Locale.Language(identifier: "zh-Hans"), to: Locale.Language(identifier: "en"))
            checkingAvailability = false
            if status == .installed { requestTranslation() }
        }
    }

    /// Shows the system's language download dialog again.
    func downloadTranslationLanguages() {
        Self.askedForLanguageDownload = false
        requestTranslation()
    }

    private func requestTranslation() {
        if translating {
            translationPending = true
            return
        }
        if translationConfig == nil {
            translationConfig = TranslationSession.Configuration(
                source: Locale.Language(identifier: "zh-Hans"),
                target: Locale.Language(identifier: "en")
            )
        } else {
            translationConfig?.invalidate()
        }
    }

    func translateAll(using session: TranslationSession) async {
        translating = true
        defer {
            translating = false
            if translationPending {
                translationPending = false
                requestTranslation()
            }
        }
        var requests: [TranslationSession.Request] = []
        for line in lines where line.translation == nil && lineTranslations[line.text] == nil {
            requests.append(.init(sourceText: line.text, clientIdentifier: "line:\(line.text)"))
        }
        let words = Set(lines.flatMap { $0.tokens.filter { $0.isWord && ChineseText.containsHan($0.text) }.map(\.text) })
        for word in words where wordMeanings[word] == nil {
            requests.append(.init(sourceText: word, clientIdentifier: "word:\(word)"))
        }
        guard !requests.isEmpty else { return }

        let availability = await LanguageAvailability().status(
            from: Locale.Language(identifier: "zh-Hans"), to: Locale.Language(identifier: "en"))
        if availability != .installed {
            // Offer the language download once; after that, don't keep asking.
            guard !Self.askedForLanguageDownload else { return }
            Self.askedForLanguageDownload = true
        }

        if translationStatus == nil { translationStatus = "Translating…" }
        do {
            // Asks macOS to download the Chinese → English pack the first time.
            try await session.prepareTranslation()
            // Lines first so the subtitles fill in quickly, then the word list.
            for chunk in stride(from: 0, to: requests.count, by: 40).map({ Array(requests[$0..<min($0 + 40, requests.count)]) }) {
                let responses = try await session.translations(from: chunk)
                for response in responses {
                    guard let key = response.clientIdentifier else { continue }
                    if key.hasPrefix("line:") {
                        let text = String(key.dropFirst(5))
                        lineTranslations[text] = response.targetText
                        for i in lines.indices where lines[i].text == text { lines[i].translation = response.targetText }
                    } else if key.hasPrefix("word:") {
                        wordMeanings[String(key.dropFirst(5))] = response.targetText
                    }
                }
            }
            translationStatus = nil
        } catch {
            let status = await LanguageAvailability().status(
                from: Locale.Language(identifier: "zh-Hans"), to: Locale.Language(identifier: "en"))
            translationStatus = status == .installed
                ? "Translation failed: \(error.localizedDescription)"
                : "Translations need Chinese (Simplified) and English downloaded."
        }
    }

    // MARK: Playback position

    /// The line being spoken, or the last one before a pause.
    var currentLineIndex: Int? {
        let t = subtitleTime
        var low = 0, high = lines.count - 1, found: Int?
        while low <= high {
            let mid = (low + high) / 2
            // A line becomes current a moment before its first word, so jumping
            // to a line (which starts just ahead of it) shows that line.
            if lines[mid].start <= t + 0.3 { found = mid; low = mid + 1 } else { high = mid - 1 }
        }
        // Before the first line starts, show it as "coming up".
        return found ?? (lines.isEmpty ? nil : 0)
    }

    func seek(toLine index: Int) {
        guard lines.indices.contains(index) else { return }
        if loopLine { loopingLine = index }
        pausedAfterLine = nil
        player.seek(to: max(0, lines[index].start + syncOffset - 0.15))
    }

    func previousLine() {
        guard let i = currentLineIndex else { return seek(toLine: 0) }
        // Like a music player: go to the start of this line first, then back one.
        if subtitleTime - lines[i].start > 1.0 { seek(toLine: i) } else { seek(toLine: max(0, i - 1)) }
    }

    func nextLine() {
        let next = (currentLineIndex ?? -1) + 1
        seek(toLine: min(next, lines.count - 1))
    }

    func replayLine() {
        seek(toLine: currentLineIndex ?? 0)
    }

    // MARK: Saved words

    func isSaved(_ word: String) -> Bool { savedWords.contains { $0.word == word } }

    func toggleSave(token: Token, line: StudyLine) {
        if let index = savedWords.firstIndex(where: { $0.word == token.text }) {
            savedWords.remove(at: index)
        } else {
            let meaning = ChineseDictionary.shared.gloss(token.text, pinyin: token.pinyin)
                ?? wordMeanings[token.text] ?? ""
            savedWords.insert(SavedWord(
                word: token.text, pinyin: token.pinyin, meaning: meaning,
                sentence: line.text, sentenceTranslation: line.translation,
                videoID: videoID ?? "", time: line.start, lineEnd: line.end
            ), at: 0)
            // A word worth saving isn't one you know yet.
            known.markUnknown(token.text)
        }
    }

    var dueCards: [SavedWord] { savedWords.filter(\.isDue).sorted { $0.due < $1.due } }

    func grade(_ card: SavedWord, _ grade: SavedWord.Grade) {
        guard let i = savedWords.firstIndex(where: { $0.id == card.id }) else { return }
        savedWords[i].review(grade)
    }

    // MARK: Known words

    /// Share of the words in this video's subtitles that you know.
    var knownShare: Double? {
        var total = 0, knownCount = 0
        for line in lines {
            for token in line.tokens where token.isWord && ChineseText.containsHan(token.text) {
                total += 1
                if known.isKnown(token.text) { knownCount += 1 }
            }
        }
        return total >= 10 ? Double(knownCount) / Double(total) : nil
    }

    func markLineKnown(_ line: StudyLine) {
        known.markKnown(line.tokens.filter { $0.isWord && ChineseText.containsHan($0.text) }.map(\.text))
    }

    // MARK: Practice modes

    /// Loop the current line, or pause when it ends, using the subtitle timing.
    private func applyPracticeModes(at time: Double) {
        if let stop = stopAt, player.isPlaying, time >= stop {
            stopAt = nil
            player.pause()
        }
        guard loopLine || autoPause, let index = currentLineIndex, lines.indices.contains(index) else {
            lastLineIndex = currentLineIndex
            return
        }
        let t = time - syncOffset
        let line = lines[index]
        let lineEnd = min(line.end, lines.indices.contains(index + 1) ? lines[index + 1].start : line.end)

        if loopLine {
            if loopingLine == nil { loopingLine = index }
            if let looping = loopingLine, lines.indices.contains(looping), player.isPlaying {
                let target = lines[looping]
                let targetEnd = min(target.end, lines.indices.contains(looping + 1) ? lines[looping + 1].start : target.end)
                if t > targetEnd + 0.15 || t < target.start - 1.5 { seek(toLine: looping) }
            }
        } else {
            loopingLine = nil
        }

        if autoPause && !loopLine, player.isPlaying, t >= lineEnd - 0.05, pausedAfterLine != index {
            pausedAfterLine = index
            player.pause()
        }
        lastLineIndex = index
    }

    /// Plays one line and pauses at its end.
    func playLineOnce(_ line: StudyLine) {
        stopAt = line.end + syncOffset + 0.1
        player.seek(to: max(0, line.start + syncOffset - 0.15))
    }

    // MARK: AI teacher

    /// The line on screen and its neighbours, for the teacher.
    func teachingContext(for line: StudyLine? = nil) -> TeachingContext {
        guard let line = line ?? currentLineIndex.map({ lines[$0] }),
              let index = lines.firstIndex(where: { $0.id == line.id }) else { return TeachingContext() }
        return TeachingContext(
            line: line.text, translation: line.translation,
            before: lines[max(0, index - 2)..<index].map(\.text),
            after: lines.indices.contains(index + 1) ? lines[(index + 1)..<min(index + 3, lines.count)].map(\.text) : [])
    }

    /// "Why?": open the teacher and explain the line.
    func explain(_ line: StudyLine) {
        player.pause()
        sidebarTab = .teacher
        teacher.explain(line: line.text, context: teachingContext(for: line))
    }

    func setLoop(_ on: Bool) {
        loopLine = on
        loopingLine = on ? currentLineIndex : nil
    }

    private func persistSavedWords() {
        if let data = try? JSONEncoder().encode(savedWords) {
            UserDefaults.standard.set(data, forKey: "savedWords")
        }
    }
}

extension TranscriptionService.Phase {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}
