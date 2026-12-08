import SwiftUI

// MARK: - Current line, word by word

struct SubtitleStage: View {
    @EnvironmentObject var session: StudySession
    @ObservedObject var known: KnownWords
    let line: StudyLine?
    let time: Double
    let showPinyin: Bool
    let showTranslation: Bool
    @AppStorage("traditional") private var traditional = false
    @AppStorage("highlightUnknown") private var highlightUnknown = true
    @StateObject private var selected = LocalState<Token?>(nil)

    var body: some View {
        VStack(spacing: 18) {
            if let line {
                FlowLayout(spacing: 4, lineSpacing: 14) {
                    ForEach(line.tokens) { token in
                        TokenView(token: token, state: state(of: token), showPinyin: showPinyin,
                                  traditional: traditional,
                                  unknown: highlightUnknown && isUnknown(token))
                            .onTapGesture {
                                guard token.isWord, ChineseText.containsHan(token.text) else { return }
                                session.player.pause()
                                selected.value = token
                            }
                            .popover(isPresented: Binding(
                                get: { selected.value == token },
                                set: { if !$0 { selected.value = nil } }
                            ), arrowEdge: .top) {
                                WordCard(token: token, line: line, known: known)
                            }
                    }
                }
                .frame(maxWidth: 900)
                .animation(.easeOut(duration: 0.12), value: activeID(in: line))

                if showTranslation {
                    Text(line.translation ?? " ")
                        .font(.system(size: 17))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 800)
                }

                HStack(spacing: 8) {
                    Button { session.explain(line) } label: {
                        Label("Why?", systemImage: "sparkles")
                    }
                    .buttonStyle(PillButtonStyle())
                    .help("Ask your AI teacher to explain this line")

                    Button { session.markLineKnown(line) } label: {
                        Label("I know these words", systemImage: "checkmark.circle")
                    }
                    .buttonStyle(PillButtonStyle())
                    .help("Mark every word in this line as known")
                }
                .opacity(0.85)
            }
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 16)
    }

    private func isUnknown(_ token: Token) -> Bool {
        token.isWord && ChineseText.containsHan(token.text) && !known.isKnown(token.text)
    }

    private func activeID(in line: StudyLine) -> Int? {
        line.tokens.first { $0.isWord && time >= $0.start && time < $0.end }?.id
    }

    private func state(of token: Token) -> TokenView.State {
        guard let line, time < line.end + 0.3 else { return .spoken }
        if time >= token.end { return .spoken }
        if time >= token.start { return .active }
        return .upcoming
    }
}

struct TokenView: View {
    enum State { case upcoming, active, spoken }
    let token: Token
    let state: State
    let showPinyin: Bool
    var traditional = false
    var unknown = false
    @StateObject private var hovering = LocalState<Bool>(false)

    var body: some View {
        let shown = traditional ? Hanzi.traditional(token.text, pinyin: token.pinyin) : token.text
        let chars = shown.map(String.init)
        HStack(alignment: .bottom, spacing: 1) {
            ForEach(Array(token.syllables.enumerated()), id: \.offset) { index, syllable in
                VStack(spacing: 2) {
                    if showPinyin {
                        Text(syllable.pinyin.isEmpty ? " " : syllable.pinyin)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.tone(syllable.tone))
                    }
                    Text(chars.count == token.syllables.count ? chars[index] : syllable.hanzi)
                        .font(.system(size: 38, weight: .medium))
                        .foregroundStyle(hanziColor)
                }
            }
        }
        .padding(.horizontal, token.isWord ? 6 : 0)
        .padding(.vertical, 4)
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(state == .active && token.isWord ? Theme.accent.opacity(0.22) : (hovering.value && token.isWord ? Color.white.opacity(0.07) : .clear))
        }
        .overlay(alignment: .bottom) {
            if state == .active && token.isWord {
                Capsule().fill(Theme.accent).frame(height: 3).padding(.horizontal, 6)
            } else if unknown {
                // New words get a quiet dotted underline.
                Line()
                    .stroke(Theme.unknown, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 5]))
                    .frame(height: 2)
                    .padding(.horizontal, 8)
            }
        }
        .scaleEffect(state == .active && token.isWord ? 1.06 : 1)
        .contentShape(Rectangle())
        .onHover { hovering.value = $0 }
        .help(token.isWord ? "Click for meaning" : "")
    }

    private var hanziColor: Color {
        switch state {
        case .active: return Theme.accent
        case .spoken: return Theme.textPrimary
        case .upcoming: return Theme.textPrimary.opacity(0.55)
        }
    }
}

struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

// MARK: - Word card

struct WordCard: View {
    @EnvironmentObject var session: StudySession
    let token: Token
    let line: StudyLine
    @ObservedObject var known: KnownWords
    @AppStorage("traditional") private var traditional = false
    @StateObject private var strokeChar = LocalState<String?>(nil)

    var body: some View {
        let entries = ChineseDictionary.shared.lookup(token.text, pinyin: token.pinyin)
        let level = ChineseDictionary.shared.level(of: token.text)

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header(entries: entries, level: level)

                if entries.isEmpty {
                    Text(session.wordMeanings[token.text] ?? (ChineseDictionary.shared.isLoaded
                         ? "Not in the dictionary." : "Loading the dictionary…"))
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    definitions(entries)
                }

                if let machine = session.wordMeanings[token.text], !entries.isEmpty {
                    Text("Machine translation: \(machine)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textFaint)
                }

                Divider()
                CharacterBreakdown(word: token.text, selected: $strokeChar.value)
                if let c = strokeChar.value {
                    StrokeOrderView(character: c)
                        .frame(width: 150, height: 150)
                        .frame(maxWidth: .infinity)
                }

                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(line.text).font(.system(size: 14))
                    if let t = line.translation {
                        Text(t).font(.system(size: 12)).foregroundStyle(Theme.textFaint)
                    }
                }

                actions
            }
            .padding(18)
        }
        .frame(width: 380)
        .frame(maxHeight: 560)
    }

    private func header(entries: [DictionaryEntry], level: WordLevel?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(traditional ? Hanzi.traditional(token.text, pinyin: token.pinyin) : token.text)
                .font(.system(size: 40, weight: .semibold))
                .textSelection(.enabled)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(Array(token.syllables.enumerated()), id: \.offset) { _, s in
                        Text(s.pinyin).foregroundStyle(Theme.tone(s.tone))
                    }
                }
                .font(.system(size: 18, weight: .medium))
                HStack(spacing: 6) {
                    if let level, level.hsk > 0 { HSKBadge(level: level.hsk) }
                    if let entry = entries.first {
                        let other = traditional ? entry.simplified : entry.traditional
                        if other != token.text {
                            Text(traditional ? "simp. \(other)" : "trad. \(other)")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textFaint)
                        }
                    }
                }
            }
            Spacer()
        }
    }

    private func definitions(_ entries: [DictionaryEntry]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(entries.prefix(4).enumerated()), id: \.offset) { index, entry in
                VStack(alignment: .leading, spacing: 3) {
                    if entries.count > 1 || entry.pinyin.lowercased() != token.pinyin.lowercased() {
                        Text(entry.pinyin + (entry.isProperNoun ? " · name" : ""))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.accent.opacity(index == 0 ? 1 : 0.7))
                    }
                    Text(entry.meanings.prefix(6).joined(separator: "; "))
                        .font(.system(size: index == 0 ? 15 : 13))
                        .foregroundStyle(index == 0 ? Theme.textPrimary : Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !entry.measureWords.isEmpty {
                        Text("Measure word: " + entry.measureWords.joined(separator: ", "))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textFaint)
                    }
                }
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button {
                session.toggleSave(token: token, line: line)
            } label: {
                Label(session.isSaved(token.text) ? "Saved" : "Save word",
                      systemImage: session.isSaved(token.text) ? "bookmark.fill" : "bookmark")
            }
            .buttonStyle(PillButtonStyle(prominent: !session.isSaved(token.text)))

            Button { known.toggle(token.text) } label: {
                Label(known.isKnown(token.text) ? "Known" : "I know this",
                      systemImage: known.isKnown(token.text) ? "checkmark.circle.fill" : "checkmark.circle")
            }
            .buttonStyle(PillButtonStyle())

            Spacer()
            Button { session.seek(toLine: line.id) } label: {
                Label("Replay", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(PillButtonStyle())
        }
    }
}

struct HSKBadge: View {
    let level: Int
    var body: some View {
        Text(level >= 7 ? "HSK 7–9" : "HSK \(level)")
            .font(.system(size: 10, weight: .bold))
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(Capsule().fill(Theme.hsk(level).opacity(0.25)))
            .foregroundStyle(Theme.hsk(level))
    }
}

/// Each character of a word: reading, meaning, the parts it's built from,
/// and a button for its stroke order.
struct CharacterBreakdown: View {
    let word: String
    @Binding var selected: String?

    var body: some View {
        let chars = word.map(String.init).filter(ChineseText.containsHan)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(chars.enumerated()), id: \.offset) { _, c in
                let info = ChineseDictionary.shared.character(c)
                HStack(alignment: .top, spacing: 10) {
                    Button { selected = selected == c ? nil : c } label: {
                        Text(c)
                            .font(.system(size: 26, weight: .medium))
                            .frame(width: 42, height: 42)
                            .background(RoundedRectangle(cornerRadius: 8)
                                .fill(selected == c ? Theme.accent.opacity(0.25) : Theme.panelRaised))
                    }
                    .buttonStyle(.plain)
                    .help("Show stroke order")

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            let reading = ChineseDictionary.shared.lookup(c).first?.pinyin ?? ChineseText.pinyin(c)
                            Text(reading).foregroundStyle(Theme.tone(ChineseText.tone(of: reading)))
                            Text(info?.definition ?? ChineseDictionary.shared.gloss(c) ?? "")
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(2)
                        }
                        .font(.system(size: 12))
                        if let info, !info.components.isEmpty, info.components != [c] {
                            Text(partsText(info))
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textFaint)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let hint = info?.etymologyHint, !hint.isEmpty {
                            Text(hint)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textFaint)
                                .italic()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private func partsText(_ info: CharacterInfo) -> String {
        let parts = info.components.map { part -> String in
            let meaning = ChineseDictionary.shared.character(part)?.definition
                .split(separator: ";").first.map(String.init)
            return meaning.map { "\(part) \($0)" } ?? part
        }
        return "Parts: " + parts.joined(separator: " + ") + (info.radical.isEmpty ? "" : " · radical \(info.radical)")
    }
}

// MARK: - Simplified / Traditional

@MainActor
enum Hanzi {
    private static var cache: [String: String] = [:]

    /// The Traditional form of a word, using the dictionary's word-level
    /// mapping (more accurate than character by character) when it has one.
    static func traditional(_ word: String, pinyin: String? = nil) -> String {
        guard ChineseText.containsHan(word) else { return word }
        if let hit = cache[word] { return hit }
        var result = word.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? word
        if let entry = ChineseDictionary.shared.lookup(word, pinyin: pinyin).first(where: { $0.simplified == word }),
           entry.traditional.count == word.count {
            result = entry.traditional
        }
        if ChineseDictionary.shared.isLoaded { cache[word] = result }
        return result
    }
}
