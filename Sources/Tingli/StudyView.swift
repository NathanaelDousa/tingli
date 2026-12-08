import SwiftUI

struct StudyView: View {
    @EnvironmentObject var session: StudySession
    @ObservedObject var player: PlayerController
    @AppStorage("showPinyin") private var showPinyin = true
    @AppStorage("showTranslation") private var showTranslation = true
    @AppStorage("traditional") private var traditional = false
    @StateObject private var showSaved = LocalState<Bool>(false)
    @StateObject private var showReview = LocalState<Bool>(false)
    @StateObject private var shadowLine = LocalState<StudyLine?>(nil)
    @StateObject private var dropTargeted = LocalState<Bool>(false)

    var body: some View {
        let current = session.currentLineIndex

        HStack(spacing: 0) {
            VStack(spacing: 0) {
                topBar
                ZStack {
                    if let media = session.media {
                        MediaPlayerView(media: media, player: player)
                    }
                    if let message = player.errorMessage {
                        errorOverlay(message)
                    }
                    if session.waitingForSubtitles {
                        VStack {
                            Spacer()
                            Label("Subtitles are catching up…", systemImage: "waveform")
                                .font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 14)
                                .frame(height: 32)
                                .background(.black.opacity(0.75), in: Capsule())
                                .padding(.bottom, 54)
                        }
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    }
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 20)

                Group {
                    if session.lines.isEmpty {
                        if session.source == .automatic {
                            AutoSubtitleCard(transcriber: session.transcriber)
                        } else {
                            SubtitleDropCard()
                        }
                    } else {
                        SubtitleStage(
                            known: session.known,
                            line: current.map { session.lines[$0] },
                            time: session.subtitleTime,
                            showPinyin: showPinyin,
                            showTranslation: showTranslation
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if !session.lines.isEmpty { controls }
            }
            .frame(maxWidth: .infinity)

            if !session.lines.isEmpty {
                Sidebar(currentIndex: current)
                    .frame(width: session.sidebarTab == .teacher ? 380 : 330)
            }
        }
        .overlay {
            if dropTargeted.value {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Theme.accent, lineWidth: 3)
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            if url.isFileURL, ["srt", "vtt"].contains(url.pathExtension.lowercased()) {
                session.loadSubtitles(from: url)
                return true
            }
            return session.openVideo(url.isFileURL ? url.path : url.absoluteString)
        } isTargeted: { dropTargeted.value = $0 }
        .translationTask(session.translationConfig) { translator in
            await session.translateAll(using: translator)
        }
        .sheet(isPresented: $showReview.value) { ReviewView() }
        .onReceive(NotificationCenter.default.publisher(for: .showReview)) { _ in showReview.value = true }
        .sheet(item: $shadowLine.value) { line in ShadowingView(line: line) }
    }

    // MARK: Pieces

    private var topBar: some View {
        HStack(spacing: 14) {
            Button {
                player.pause()
                session.closeVideo()
            } label: {
                Label("New video", systemImage: "chevron.left")
            }
            .buttonStyle(PillButtonStyle())

            SubtitleSourceBadge(transcriber: session.transcriber)
            if let status = session.translationStatus {
                Text(status)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textFaint)
                    .lineLimit(2)
                    .help(status)
                if status.hasPrefix("Translations need") {
                    Button("Download") { session.downloadTranslationLanguages() }
                        .buttonStyle(PillButtonStyle(prominent: true))
                }
            }

            Spacer()

            KnownWordsButton(known: session.known)
            Toggle("Pinyin", isOn: $showPinyin).toggleStyle(PillToggleStyle())
            Toggle("Translation", isOn: $showTranslation).toggleStyle(PillToggleStyle())
            Toggle("繁", isOn: $traditional).toggleStyle(PillToggleStyle())
                .help("Show Traditional characters")

            Button { showReview.value = true } label: {
                let due = session.dueCards.count
                Label(due > 0 ? "Review \(due)" : "Review", systemImage: "rectangle.stack")
            }
            .buttonStyle(PillButtonStyle(prominent: !session.dueCards.isEmpty))
            .help("Flashcards from your saved words")

            Button { showSaved.value.toggle() } label: {
                Label("\(session.savedWords.count)", systemImage: "bookmark.fill")
            }
            .buttonStyle(PillButtonStyle())
            .popover(isPresented: $showSaved.value, arrowEdge: .bottom) { SavedWordsView() }
        }
        // Leave room for the window's traffic-light buttons.
        .padding(.leading, 76)
        .padding(.trailing, 20)
        .frame(height: 52)
    }

    private var controls: some View {
        HStack(spacing: 18) {
            PracticeToggle(symbol: "repeat.1", help: "Loop this line (L)", isOn: session.loopLine) {
                session.setLoop(!session.loopLine)
            }
            .singleKeyShortcut("l", off: session.isTyping)
            PracticeToggle(symbol: "pause.circle", help: "Pause after every line (P)", isOn: session.autoPause) {
                session.autoPause.toggle()
            }
            .singleKeyShortcut("p", off: session.isTyping)
            ControlButton(symbol: "backward.end.fill", help: "Previous line (←)") { session.previousLine() }
                .singleKeyShortcut(.leftArrow, off: session.isTyping)
            ControlButton(symbol: "arrow.counterclockwise", help: "Replay line (R)") { session.replayLine() }
                .singleKeyShortcut("r", off: session.isTyping)
            ControlButton(symbol: player.isPlaying ? "pause.fill" : "play.fill", help: "Play / pause (Space)", prominent: true) {
                player.togglePlay()
            }
            .singleKeyShortcut(.space, off: session.isTyping)
            ControlButton(symbol: "forward.end.fill", help: "Next line (→)") { session.nextLine() }
                .singleKeyShortcut(.rightArrow, off: session.isTyping)
            Menu {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5], id: \.self) { rate in
                    Button(rate == 1 ? "Normal speed" : "\(rate.formatted())×") { session.speed = rate }
                }
            } label: {
                Text(session.speed == 1 ? "1×" : "\(session.speed.formatted())×")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Playback speed")
            ControlButton(symbol: "mic.fill", help: "Shadow this line: say it and check your tones (S)") {
                player.pause()
                if let i = session.currentLineIndex { shadowLine.value = session.lines[i] }
            }
            .singleKeyShortcut("s", off: session.isTyping)
            Text(player.currentTime.timestamp)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.textFaint)
                .frame(width: 60)
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) { SyncControl().padding(.trailing, 20) }
        .padding(.bottom, 18)
    }

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 28))
            Text(message).multilineTextAlignment(.center)
        }
        .foregroundStyle(Theme.textSecondary)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }
}

// MARK: - Empty state

struct SubtitleDropCard: View {
    @EnvironmentObject var session: StudySession

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "captions.bubble").font(.system(size: 30, weight: .light))
            Text("Add Chinese subtitles for this video")
                .font(.system(size: 16, weight: .medium))
            Text("Drop an .srt or .vtt file anywhere in the window, or choose one.\nBilingual files work too: English lines become the translation.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button("Choose subtitle file…") { SubtitlePicker.present(for: session) }
                .buttonStyle(PillButtonStyle(prominent: true))
                .padding(.top, 4)
            if let error = session.loadError {
                Text(error).font(.system(size: 13)).foregroundStyle(Theme.accent)
            }
        }
        .padding(24)
    }
}

// MARK: - Transcript

struct Sidebar: View {
    @EnvironmentObject var session: StudySession
    let currentIndex: Int?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                tab("Transcript", "text.alignleft", .transcript)
                tab("Teacher", "graduationcap", .teacher)
            }
            .padding(3)
            .background(Capsule().fill(Theme.background.opacity(0.6)))
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            switch session.sidebarTab {
            case .transcript: TranscriptSidebar(currentIndex: currentIndex)
            case .teacher: TeacherPanel(teacher: session.teacher)
            }
        }
        .background(Theme.panel.ignoresSafeArea())
    }

    private func tab(_ title: String, _ symbol: String, _ value: StudySession.SidebarTab) -> some View {
        let selected = session.sidebarTab == value
        return Button { session.sidebarTab = value } label: {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(selected ? Theme.textPrimary : Theme.textFaint)
                .padding(.horizontal, 14)
                .frame(height: 26)
                .background(Capsule().fill(selected ? Theme.panelRaised : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// A one-key shortcut (Space, L, …) that switches off while the user is typing.
    func singleKeyShortcut(_ key: KeyEquivalent, off: Bool) -> some View {
        keyboardShortcut(off ? nil : KeyboardShortcut(key, modifiers: []))
    }
}

struct TranscriptSidebar: View {
    @EnvironmentObject var session: StudySession
    let currentIndex: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(session.lines) { line in
                            TranscriptRow(line: line, isCurrent: line.id == currentIndex)
                                .id(line.id)
                                .onTapGesture { session.seek(toLine: line.id) }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 20)
                }
                .onChange(of: currentIndex) { _, index in
                    guard let index else { return }
                    withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(index, anchor: .center) }
                }
            }
        }
        .background(Theme.panel)
    }
}

struct TranscriptRow: View, Equatable {
    let line: StudyLine
    let isCurrent: Bool

    static func == (a: Self, b: Self) -> Bool {
        a.line.id == b.line.id && a.isCurrent == b.isCurrent && a.line.translation == b.line.translation
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(line.start.timestamp)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(isCurrent ? Theme.accent : Theme.textFaint)
                .frame(width: 40, alignment: .leading)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 3) {
                Text(line.text)
                    .font(.system(size: 16))
                    .foregroundStyle(isCurrent ? Theme.textPrimary : Theme.textSecondary)
                if let t = line.translation {
                    Text(t).font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(isCurrent ? Theme.panelRaised : .clear))
        .contentShape(Rectangle())
    }
}

// MARK: - Saved words

struct SavedWordsView: View {
    @EnvironmentObject var session: StudySession

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Saved words")
                .font(.system(size: 15, weight: .semibold))
                .padding(16)
            Divider()
            if session.savedWords.isEmpty {
                Text("Click any word in the subtitles to see its meaning and save it.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(16)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(session.savedWords) { word in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(word.word).font(.system(size: 20, weight: .medium))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(word.pinyin).font(.system(size: 12)).foregroundStyle(Theme.accent)
                                    Text(word.meaning).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                                }
                                Spacer()
                                Button {
                                    if word.videoID != session.videoID, let media = Media(key: word.videoID) {
                                        session.open(media, at: word.time)
                                    } else {
                                        session.player.seek(to: word.time)
                                    }
                                } label: {
                                    Image(systemName: "play.circle")
                                }
                                .buttonStyle(.plain)
                                .help("Jump to where you saw it")
                                Button { session.savedWords.removeAll { $0.id == word.id } } label: {
                                    Image(systemName: "xmark").font(.system(size: 10))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.textFaint)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                        }
                    }
                }
                .frame(maxHeight: 400)
            }
        }
        .frame(width: 340)
    }
}

// MARK: - Small components

struct PracticeToggle: View {
    let symbol: String
    let help: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isOn ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 38, height: 38)
                .background(Circle().fill(isOn ? Theme.accent.opacity(0.85) : Theme.panelRaised))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct ControlButton: View {
    let symbol: String
    let help: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: prominent ? 18 : 14, weight: .semibold))
                .frame(width: prominent ? 52 : 38, height: prominent ? 52 : 38)
                .background(Circle().fill(prominent ? Theme.accent : Theme.panelRaised))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct PillButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Capsule().fill(prominent ? Theme.accent : Theme.panelRaised))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct PillToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(configuration.isOn ? Theme.textPrimary : Theme.textFaint)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Capsule().fill(configuration.isOn ? Theme.panelRaised : .clear))
                .overlay(Capsule().stroke(Theme.panelRaised))
        }
        .buttonStyle(.plain)
    }
}

/// Wraps its children onto centered rows, like words in a sentence.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4
    var lineSpacing: CGFloat = 8
    var maxWidth: CGFloat = 860

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // With no width offered, still wrap at a readable width.
        let available = min(proposal.width ?? maxWidth, maxWidth)
        let rows = arrange(width: available, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: available, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX + (bounds.width - row.width) / 2
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + row.height - size.height), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let isFirst = rows[rows.count - 1].indices.isEmpty
            rows[rows.count - 1].indices.append(index)
            rows[rows.count - 1].width += isFirst ? size.width : size.width + spacing
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}


// MARK: - Automatic subtitles

/// Shown while the first automatic subtitles are on their way.
struct AutoSubtitleCard: View {
    @EnvironmentObject var session: StudySession
    @ObservedObject var transcriber: TranscriptionService

    var body: some View {
        VStack(spacing: 12) {
            switch transcriber.phase {
            case .downloadingModel(let fraction):
                Image(systemName: "arrow.down.circle").font(.system(size: 28, weight: .light))
                Text("Downloading Apple's Mandarin speech model (one time only)")
                    .font(.system(size: 15, weight: .medium))
                ProgressView(value: fraction).frame(width: 260).tint(Theme.accent)
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle").font(.system(size: 28, weight: .light))
                Text(message)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
                HStack {
                    Button("Try again") { session.useAutomaticSubtitles() }
                        .buttonStyle(PillButtonStyle(prominent: true))
                    Button("Use a subtitle file…") { SubtitlePicker.present(for: session) }
                        .buttonStyle(PillButtonStyle())
                }
            case .finished:
                Image(systemName: "speaker.slash").font(.system(size: 28, weight: .light))
                Text("No Mandarin speech was found in this video.")
                    .font(.system(size: 15, weight: .medium))
            default:
                ProgressView().controlSize(.small)
                Text("Listening to the video…")
                    .font(.system(size: 15, weight: .medium))
                Text("Subtitles are made on this Mac from the video's audio.\nPress play whenever you like: they stay in sync.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(24)
    }
}

/// Top-bar label saying where the subtitles come from and how far along they are.
struct SubtitleSourceBadge: View {
    @EnvironmentObject var session: StudySession
    @ObservedObject var transcriber: TranscriptionService

    var body: some View {
        HStack(spacing: 8) {
            switch session.source {
            case .file(let name):
                Label(name, systemImage: "captions.bubble")
                Button("Auto") { session.useAutomaticSubtitles() }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
                    .help("Switch back to automatic subtitles")
            case .automatic:
                Label(autoText, systemImage: "waveform")
                Button { SubtitlePicker.present(for: session) } label: { Image(systemName: "doc.badge.plus") }
                    .buttonStyle(.plain)
                    .help("Use a subtitle file instead")
            case .none:
                EmptyView()
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.textSecondary)
        .lineLimit(1)
    }

    private var autoText: String {
        switch transcriber.phase {
        case .downloadingModel(let f): return "Downloading speech model \(Int(f * 100))%"
        case .starting: return "Auto subtitles · starting"
        case .listening:
            let ahead = transcriber.frontier - session.player.currentTime
            return ahead > 1 ? "Auto subtitles · \(Int(ahead))s ahead" : "Auto subtitles · listening"
        case .failed: return "Auto subtitles · stopped"
        case .finished, .idle: return "Auto subtitles"
        }
    }
}

/// Nudges the subtitles earlier or later against the video.
struct SyncControl: View {
    @EnvironmentObject var session: StudySession

    var body: some View {
        HStack(spacing: 6) {
            Button { session.syncOffset -= 0.1 } label: { Image(systemName: "minus") }
                .help("Subtitles earlier")
            Text(session.syncOffset == 0 ? "Sync" : String(format: "%+.1fs", session.syncOffset))
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 44)
                .onTapGesture(count: 2) { session.syncOffset = 0 }
                .help("Subtitle timing. Double-click to reset.")
            Button { session.syncOffset += 0.1 } label: { Image(systemName: "plus") }
                .help("Subtitles later")
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Theme.textFaint)
    }
}
