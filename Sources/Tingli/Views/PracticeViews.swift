import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Shadowing

/// Listen to a line, say it yourself, and see how your tones compare.
struct ShadowingView: View {
    @EnvironmentObject var session: StudySession
    let line: StudyLine
    @StateObject private var recorder = VoiceRecorder()
    @StateObject private var result = LocalState<[ToneCoach.Syllable]?>(nil)
    @StateObject private var autoStop = LocalState<Timer?>(nil)
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Shadowing").font(.system(size: 17, weight: .semibold))
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(PillButtonStyle())
            }

            FlowLayout(spacing: 4, lineSpacing: 10, maxWidth: 620) {
                ForEach(line.tokens) { token in
                    TokenView(token: token, state: .spoken, showPinyin: true)
                }
            }
            .frame(maxWidth: .infinity)
            if let t = line.translation {
                Text(t).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity)
            }

            HStack(spacing: 12) {
                Button { session.playLineOnce(line) } label: {
                    Label("Listen", systemImage: "speaker.wave.2.fill")
                }
                .buttonStyle(PillButtonStyle())

                Button { recorder.isRecording ? stop() : record() } label: {
                    Label(recorder.isRecording ? "Stop" : "Record", systemImage: recorder.isRecording ? "stop.fill" : "mic.fill")
                }
                .buttonStyle(PillButtonStyle(prominent: true))
                .keyboardShortcut(.space, modifiers: [])

                if recorder.isRecording {
                    Capsule().fill(Theme.accent)
                        .frame(width: CGFloat(min(1, recorder.level * 12)) * 120 + 4, height: 6)
                        .animation(.linear(duration: 0.05), value: recorder.level)
                } else if !recorder.samples.isEmpty {
                    Button { recorder.playBack() } label: { Label("My recording", systemImage: "play.fill") }
                        .buttonStyle(PillButtonStyle())
                }
                Spacer()
            }
            .frame(maxWidth: .infinity)

            if let error = recorder.error {
                Text(error).font(.system(size: 12)).foregroundStyle(Theme.accent)
            }

            if let syllables = result.value {
                ToneChart(syllables: syllables)
                summary(syllables)
            } else {
                Text("Press Listen, then Record and say the line. Your pitch on each syllable is drawn over the shape its tone should have.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textFaint)
            }
        }
        .padding(22)
        .frame(width: 680)
        .onDisappear { recorder.stop(); autoStop.value?.invalidate() }
    }

    private func record() {
        result.value = nil
        session.player.pause()
        Task {
            await recorder.start()
            // Stop on its own a little after the line's length.
            let seconds = max(2.5, (line.end - line.start) * 1.6 + 1.5)
            autoStop.value = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
                MainActor.assumeIsolated { stop() }
            }
        }
    }

    private func stop() {
        autoStop.value?.invalidate()
        guard recorder.isRecording else { return }
        recorder.stop()
        let samples = recorder.samples
        let line = self.line
        Task.detached {
            let assessed = ToneCoach.assess(samples: samples, line: line)
            await MainActor.run { result.value = assessed }
        }
    }

    private func summary(_ syllables: [ToneCoach.Syllable]) -> some View {
        let heard = syllables.filter { $0.contour.count > 1 }.count
        return Text(heard == 0
            ? "Couldn't hear enough voice. Try again a little louder."
            : "White is your pitch, dashed is the tone's shape. Hover a syllable for a reminder.")
            .font(.system(size: 12))
            .foregroundStyle(Theme.textSecondary)
    }
}

/// One box per syllable: the tone's ideal shape (dashed) and your pitch (solid).
struct ToneChart: View {
    let syllables: [ToneCoach.Syllable]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(syllables) { s in
                    VStack(spacing: 4) {
                        Canvas { context, size in
                            func y(_ semis: Double) -> CGFloat { size.height / 2 - CGFloat(semis) * size.height / 16 }
                            var ideal = Path()
                            for step in 0...20 {
                                let x = Double(step) / 20
                                let p = CGPoint(x: CGFloat(x) * size.width, y: y(ToneCoach.template(tone: s.tone, at: x)))
                                step == 0 ? ideal.move(to: p) : ideal.addLine(to: p)
                            }
                            if (1...4).contains(s.tone) {
                                context.stroke(ideal, with: .color(Theme.tone(s.tone).opacity(0.6)),
                                               style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                            }
                            guard s.contour.count > 1 else { return }
                            var mine = Path()
                            for (i, v) in s.contour.enumerated() {
                                let p = CGPoint(x: CGFloat(i) / CGFloat(s.contour.count - 1) * size.width, y: y(v))
                                i == 0 ? mine.move(to: p) : mine.addLine(to: p)
                            }
                            context.stroke(mine, with: .color(.white), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        }
                        .frame(width: 58, height: 70)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.panelRaised))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.tone(s.tone).opacity(0.35)))
                        Text(s.hanzi).font(.system(size: 18, weight: .medium))
                        Text(s.pinyin).font(.system(size: 11)).foregroundStyle(Theme.tone(s.tone))
                    }
                    .help(s.hint)
                }
            }
            .padding(.vertical, 4)
        }
    }

}

// MARK: - Flashcards

struct ReviewView: View {
    @EnvironmentObject var session: StudySession
    @Environment(\.dismiss) private var dismiss
    @StateObject private var revealed = LocalState<Bool>(false)
    @StateObject private var clipPlayer = PlayerController()
    @StateObject private var reviewedCount = LocalState<Int>(0)

    var body: some View {
        let card = session.dueCards.first
        VStack(spacing: 18) {
            HStack {
                Text("Review").font(.system(size: 17, weight: .semibold))
                Text("\(session.dueCards.count) due · \(reviewedCount.value) done")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                Spacer()
                Button { AnkiExport.run(session.savedWords) } label: {
                    Label("Export for Anki…", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(PillButtonStyle())
                .disabled(session.savedWords.isEmpty)
                Button("Done") { dismiss() }.buttonStyle(PillButtonStyle())
            }

            if let card {
                cardView(card)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.seal").font(.system(size: 34, weight: .light))
                    Text(session.savedWords.isEmpty ? "Save words from the subtitles to review them here."
                         : "All caught up.")
                        .font(.system(size: 15, weight: .medium))
                    if let next = session.savedWords.map(\.due).min(), !session.savedWords.isEmpty {
                        Text("Next card \(next.formatted(.relative(presentation: .named)))")
                            .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 260)
            }
        }
        .padding(22)
        .frame(width: 640)
        .onChange(of: card?.id) { _, _ in revealed.value = false }
    }

    @ViewBuilder
    private func cardView(_ card: SavedWord) -> some View {
        VStack(spacing: 14) {
            Text(card.word).font(.system(size: 54, weight: .semibold))
            Text(highlighted(card.sentence, word: card.word))
                .font(.system(size: 17))
                .multilineTextAlignment(.center)

            if revealed.value {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        ForEach(Array(card.pinyin.split(separator: " ").enumerated()), id: \.offset) { _, syllable in
                            Text(syllable).foregroundStyle(Theme.tone(ChineseText.tone(of: String(syllable))))
                        }
                    }
                    .font(.system(size: 20, weight: .medium))
                    Text(card.meaning).font(.system(size: 15)).multilineTextAlignment(.center)
                    if let t = card.sentenceTranslation {
                        Text(t).font(.system(size: 13)).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
                    }
                }
                .transition(.opacity)
            }

            if let media = Media(key: card.videoID), mediaAvailable(media) {
                ClipView(media: media, start: card.time, end: card.lineEnd ?? card.time + 4, player: clipPlayer)
                    .id(card.id)
                    .frame(width: 400, height: 225)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            if revealed.value {
                HStack(spacing: 10) {
                    ForEach(SavedWord.Grade.allCases, id: \.self) { grade in
                        Button {
                            session.grade(card, grade)
                            reviewedCount.value += 1
                        } label: {
                            VStack(spacing: 2) {
                                Text(name(grade)).font(.system(size: 13, weight: .semibold))
                                Text(card.preview(grade)).font(.system(size: 10)).foregroundStyle(Theme.textFaint)
                            }
                            .frame(width: 90, height: 44)
                            .background(RoundedRectangle(cornerRadius: 10).fill(grade == .good ? Theme.accent.opacity(0.8) : Theme.panelRaised))
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(KeyEquivalent(Character(String(grade.rawValue + 1))), modifiers: [])
                    }
                }
            } else {
                Button { withAnimation { revealed.value = true } } label: {
                    Text("Show answer").frame(width: 200)
                }
                .buttonStyle(PillButtonStyle(prominent: true))
                .keyboardShortcut(.space, modifiers: [])
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func mediaAvailable(_ media: Media) -> Bool {
        if case .file(let url) = media { return FileManager.default.fileExists(atPath: url.path) }
        return true
    }

    private func name(_ grade: SavedWord.Grade) -> String {
        switch grade {
        case .again: return "Again"
        case .hard: return "Hard"
        case .good: return "Good"
        case .easy: return "Easy"
        }
    }

    private func highlighted(_ sentence: String, word: String) -> AttributedString {
        var text = AttributedString(sentence)
        if let range = text.range(of: word) {
            text[range].foregroundColor = Theme.accent
        }
        return text
    }
}

/// Plays the moment a card's word was heard, then stops.
struct ClipView: View {
    let media: Media
    let start: Double
    let end: Double
    @ObservedObject var player: PlayerController
    @StateObject private var started = LocalState<Bool>(false)

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            MediaPlayerView(media: media, player: player)
            Button { playClip() } label: {
                Label("Play clip", systemImage: "play.fill")
            }
            .buttonStyle(PillButtonStyle(prominent: true))
            .padding(8)
        }
        .background(Color.black)
        .onChange(of: player.isReady) { _, ready in
            if ready && !started.value { started.value = true; playClip() }
        }
        .onChange(of: player.currentTime) { _, t in
            if player.isPlaying && t > end + 0.4 && t < end + 3 { player.pause() }
        }
    }

    private func playClip() { player.seek(to: max(0, start - 0.3)) }
}

enum AnkiExport {
    /// Writes a tab-separated file Anki imports directly (File › Import).
    @MainActor
    static func run(_ words: [SavedWord]) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "txt") ?? .plainText]
        panel.nameFieldStringValue = "Mandarin words.txt"
        panel.message = "Export saved words for Anki"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        func clean(_ s: String) -> String {
            s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
        }
        var out = "#separator:tab\n#html:true\n#columns:Hanzi\tPinyin\tMeaning\tSentence\tSentence translation\tSource\n#tags column:7\n"
        for w in words {
            let sentence = clean(w.sentence).replacingOccurrences(of: w.word, with: "<b>\(w.word)</b>")
            let source = Media(key: w.videoID).map { sourceLink($0, time: w.time) } ?? ""
            out += [clean(w.word), clean(w.pinyin), clean(w.meaning), sentence,
                    clean(w.sentenceTranslation ?? ""), source, "tingli"].joined(separator: "\t") + "\n"
        }
        try? out.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func sourceLink(_ media: Media, time: Double) -> String {
        switch media {
        case .youtube(let id): return "https://youtu.be/\(id)?t=\(Int(time))"
        case .bilibili(let bvid, let page): return "https://www.bilibili.com/video/\(bvid)?p=\(page)&t=\(Int(time))"
        case .file(let url): return "\(url.lastPathComponent) \(time.timestamp)"
        }
    }
}

// MARK: - Known words

struct KnownWordsButton: View {
    @EnvironmentObject var session: StudySession
    @ObservedObject var known: KnownWords
    @StateObject private var open = LocalState<Bool>(false)
    @AppStorage("highlightUnknown") private var highlightUnknown = true

    var body: some View {
        Button { open.value.toggle() } label: {
            if let share = session.knownShare {
                Label("\(Int((share * 100).rounded()))% known", systemImage: "chart.bar.fill")
            } else {
                Label("Known words", systemImage: "chart.bar")
            }
        }
        .buttonStyle(PillButtonStyle())
        .help("How many of this video's words you already know")
        .popover(isPresented: $open.value, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Known words").font(.system(size: 15, weight: .semibold))
                if let share = session.knownShare {
                    Text("You know \(Int((share * 100).rounded()))% of the words spoken in this video. Around 90–95% is the sweet spot for learning from context.")
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("\(known.words.count) words marked as known")
                    .font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                Toggle("Underline words I don't know yet", isOn: $highlightUnknown)
                    .font(.system(size: 12))
                Divider()
                Text("Start from an HSK level").font(.system(size: 12, weight: .medium))
                HStack(spacing: 6) {
                    ForEach(1...6, id: \.self) { level in
                        Button("1–\(level)") {
                            known.markKnown(ChineseDictionary.shared.hskWords(upTo: level))
                        }
                        .buttonStyle(PillButtonStyle())
                        .help("Mark all HSK 1–\(level) words as known")
                    }
                }
                Text("Click a word in the subtitles to mark it known or unknown.")
                    .font(.system(size: 11)).foregroundStyle(Theme.textFaint)
            }
            .padding(16)
            .frame(width: 360)
        }
    }
}
