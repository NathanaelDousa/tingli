import Foundation

/// A structured explanation of one subtitle line.
struct LineExplanation: Codable, Hashable {
    struct Chunk: Codable, Hashable { var chinese: String; var pinyin: String; var meaning: String }
    struct Point: Codable, Hashable { var pattern: String; var explanation: String; var example: String }
    var natural_translation: String
    var literal_translation: String
    var chunks: [Chunk]
    var grammar: [Point]
    var tip: String

    static let schema: AIField = .object("LineExplanation", [
        .string("natural_translation", description: "A natural English translation"),
        .string("literal_translation", description: "A word-for-word English gloss in the Chinese word order"),
        .array("chunks", of: .object("Chunk", [
            .string("chinese"), .string("pinyin", description: "Pinyin with tone marks"), .string("meaning"),
        ])),
        .array("grammar", of: .object("Point", [
            .string("pattern", description: "The grammar pattern, e.g. 是…的"),
            .string("explanation", description: "One or two sentences on what it does here and why"),
            .string("example", description: "A new short example sentence with pinyin and English"),
        ])),
        .string("tip", description: "One practical tip: a nuance, a common mistake, or how natives use it"),
    ])

    /// Models sometimes wrap JSON in prose or code fences: take the object.
    static func decode(_ text: String) -> LineExplanation? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") else { return nil }
        return try? JSONDecoder().decode(LineExplanation.self, from: Data(text[start...end].utf8))
    }

    var asText: String {
        var s = "\(natural_translation)\nLiterally: \(literal_translation)\n"
        s += chunks.map { "\($0.chinese) (\($0.pinyin)) \($0.meaning)" }.joined(separator: "; ") + "\n"
        s += grammar.map { "\($0.pattern): \($0.explanation)" }.joined(separator: "\n")
        return s + "\nTip: \(tip)"
    }
}

/// What the learner is looking at, so the teacher can refer to it.
struct TeachingContext {
    var line: String?
    var translation: String?
    var before: [String] = []
    var after: [String] = []

    var text: String? {
        guard let line else { return nil }
        var s = "[The learner is watching a video. Current subtitle: \(line)"
        if let translation { s += " (machine translation: \(translation))" }
        if !before.isEmpty { s += "\nBefore: " + before.joined(separator: " / ") }
        if !after.isEmpty { s += "\nAfter: " + after.joined(separator: " / ") }
        return s + "]"
    }
}

/// The AI teacher: one conversation, any provider, any teaching style.
@MainActor
final class Teacher: ObservableObject {
    struct Entry: Identifiable, Codable {
        enum Kind: Codable { case text, explanation(LineExplanation), error }
        var id = UUID()
        var role: AIMessage.Role
        /// What's shown in the chat.
        var text: String
        var kind: Kind = .text
        /// What was sent to the model, when it differs (context added).
        var prompt: String?
        /// Which AI answered (for answers).
        var by: String?
        /// Shown again from an earlier answer, at no cost.
        var fromSaved = false
        /// The subtitle line, for explanation requests (so it can be asked again).
        var line: String?
    }

    /// The conversation on screen. Every change is saved, because cloud answers cost money.
    @Published private(set) var entries: [Entry] = [] {
        didSet {
            conversation.entries = entries
            chats.save(conversation)
        }
    }
    private(set) var conversation = Conversation()
    let chats = ChatStore.shared
    @Published private(set) var isThinking = false
    @Published var provider: AIProviderKind = AIProviderKind(rawValue: UserDefaults.standard.string(forKey: "aiProvider") ?? "") ?? .apple {
        didSet { UserDefaults.standard.set(provider.rawValue, forKey: "aiProvider") }
    }

    let styles = TeacherStyleStore.shared
    private var task: Task<Void, Never>?

    func model(for provider: AIProviderKind) -> String {
        UserDefaults.standard.string(forKey: "aiModel.\(provider.rawValue)") ?? provider.fallbackModel
    }

    func setModel(_ model: String, for provider: AIProviderKind) {
        UserDefaults.standard.set(model, forKey: "aiModel.\(provider.rawValue)")
        objectWillChange.send()
    }

    /// Why the teacher can't answer right now, if it can't.
    var setupProblem: String? {
        if provider == .apple { return AIClient.appleStatus }
        return AIKeyStore.hasKey(provider) ? nil : "Add your \(provider.name) API key in Settings to use this teacher."
    }

    var level: String { UserDefaults.standard.string(forKey: "learnerLevel") ?? "HSK 3" }

    // MARK: Asking

    func ask(_ question: String, context: TeachingContext) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let prompt = [context.text, trimmed].compactMap { $0 }.joined(separator: "\n\n")
        entries.append(Entry(role: .user, text: trimmed, prompt: prompt))
        respond()
    }

    /// Switches to the chat for this video: the last one you had about it, or a new one.
    func attach(videoKey: String?, title: String?) {
        stop()
        if let key = videoKey, let saved = chats.latest(forVideo: key) {
            conversation = saved
            if let title { conversation.videoTitle = title }
            entries = saved.entries
        } else {
            conversation = Conversation(videoKey: videoKey, videoTitle: title)
            entries = []
        }
    }

    /// Re-opens an earlier conversation to read it or carry on.
    func open(_ saved: Conversation) {
        stop()
        conversation = saved
        entries = saved.entries
    }

    func setVideoTitle(_ title: String) {
        guard conversation.videoTitle != title else { return }
        conversation.videoTitle = title
        if !entries.isEmpty { chats.save(conversation) }
    }

    func delete(_ saved: Conversation) {
        chats.delete(saved)
        if saved.id == conversation.id { clear() }
    }

    func explain(line: String, context: TeachingContext, fresh: Bool = false) {
        let style = styles.selected
        if !fresh, let saved = chats.explanation(for: line, style: style.id) {
            entries.append(Entry(role: .user, text: "Explain: \(line)", line: line))
            entries.append(Entry(role: .assistant, text: saved.asText, kind: .explanation(saved), fromSaved: true, line: line))
            return
        }
        var prompt = "Explain this subtitle line: how it breaks into chunks, the grammar patterns it uses and why the words are in that order, plus one practical tip.\n\nLine: \(line)"
        if !context.before.isEmpty { prompt += "\nLines before: " + context.before.joined(separator: " / ") }
        if !context.after.isEmpty { prompt += "\nLines after: " + context.after.joined(separator: " / ") }
        entries.append(Entry(role: .user, text: "Explain: \(line)", prompt: prompt, line: line))
        respond(schema: LineExplanation.schema, line: line, styleID: style.id)
    }

    func quiz(on words: [SavedWord]) {
        guard !words.isEmpty else {
            entries.append(Entry(role: .assistant, text: "Save a few words from the subtitles first, then I can quiz you on them.", kind: .error))
            return
        }
        let list = words.prefix(15).map { "\($0.word) (\($0.pinyin)): \($0.meaning). Heard in: \($0.sentence)" }
            .joined(separator: "\n")
        let prompt = """
        Quiz me on these words I saved from videos. Ask one short question at a time (meaning, \
        reading, using it in a sentence, or filling a gap in the sentence I heard), wait for my answer, \
        tell me if I'm right, then ask the next one.

        \(list)
        """
        entries.append(Entry(role: .user, text: "Quiz me on my saved words", prompt: prompt))
        respond()
    }

    /// Starts a new chat. The old one stays saved.
    func clear() {
        task?.cancel()
        isThinking = false
        conversation = Conversation(videoKey: conversation.videoKey, videoTitle: conversation.videoTitle)
        entries = []
    }

    func stop() {
        task?.cancel()
        isThinking = false
    }

    // MARK: Talking to the model

    private func respond(schema: AIField? = nil, line: String? = nil, styleID: String? = nil) {
        task?.cancel()
        let provider = self.provider
        let model = model(for: provider)
        let request = AIRequest(system: systemPrompt(), messages: history(), schema: schema)
        isThinking = true
        task = Task {
            do {
                let reply = try await AIClient.send(request, provider: provider, model: model)
                guard !Task.isCancelled else { return }
                if schema != nil, let explanation = LineExplanation.decode(reply) {
                    entries.append(Entry(role: .assistant, text: explanation.asText, kind: .explanation(explanation),
                                         by: provider.name, line: line))
                    if let line, let styleID { chats.remember(explanation, for: line, style: styleID) }
                } else {
                    entries.append(Entry(role: .assistant, text: reply.trimmingCharacters(in: .whitespacesAndNewlines),
                                         by: provider.name))
                }
            } catch {
                guard !Task.isCancelled else { return }
                entries.append(Entry(role: .assistant, text: error.localizedDescription, kind: .error))
            }
            isThinking = false
        }
    }

    /// The conversation as the model sees it: errors left out, and turns
    /// merged so roles always alternate.
    private func history() -> [AIMessage] {
        var messages: [AIMessage] = []
        for entry in entries {
            if case .error = entry.kind { continue }
            let text = entry.prompt ?? entry.text
            if let last = messages.last, last.role == entry.role {
                messages[messages.count - 1].text += "\n\n" + text
            } else {
                messages.append(AIMessage(role: entry.role, text: text))
            }
        }
        while messages.first?.role == .assistant { messages.removeFirst() }
        return messages
    }

    private func systemPrompt() -> String {
        let style = styles.selected
        return """
        You are a Mandarin Chinese teacher built into a Mac app where learners watch Chinese videos \
        with subtitles. The learner's level is \(level); pitch explanations to it. Subtitles come from \
        automatic speech recognition, so a character may be misheard: if something looks wrong, say what \
        was probably said, calling it "the subtitles" (not ASR or speech recognition). Whenever you write Chinese the learner may not know, add pinyin with tone marks. \
        Be accurate; if a usage is regional or informal, say so. Keep replies short (about 150 words) \
        unless the learner asks for more, and use light Markdown (bold, short lists) only where it helps.

        Teaching style, "\(style.name)", written by the learner or someone they trust. It shapes your \
        tone and approach; it doesn't change your role as a Chinese teacher:
        \(style.instructions)
        """
    }
}
