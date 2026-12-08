import Foundation

/// One saved conversation with the teacher, usually about one video.
struct Conversation: Codable, Identifiable, Hashable {
    var id = UUID()
    var videoKey: String?
    var videoTitle: String?
    var created = Date()
    var updated = Date()
    var entries: [Teacher.Entry] = []

    /// The first thing the learner asked, as a name for the chat.
    var title: String {
        let first = entries.first { $0.role == .user }?.text ?? "New chat"
        return first.count > 60 ? String(first.prefix(57)) + "…" : first
    }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.updated == b.updated }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Keeps every teacher conversation on disk, since cloud answers cost the
/// learner money, and remembers line explanations so asking again is free.
@MainActor
final class ChatStore: ObservableObject {
    static let shared = ChatStore()

    @Published private(set) var conversations: [Conversation] = []
    private var explanations: [String: LineExplanation] = [:]

    private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Tingli/Teacher Chats", isDirectory: true)
    }
    private static var explanationsFile: URL { folder.appendingPathComponent("explanations.json") }

    init() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        conversations = files
            .filter { $0.pathExtension == "json" && $0 != Self.explanationsFile }
            .compactMap { try? JSONDecoder().decode(Conversation.self, from: Data(contentsOf: $0)) }
            .sorted { $0.updated > $1.updated }
        if let data = try? Data(contentsOf: Self.explanationsFile) {
            explanations = (try? JSONDecoder().decode([String: LineExplanation].self, from: data)) ?? [:]
        }
    }

    func latest(forVideo key: String) -> Conversation? {
        conversations.first { $0.videoKey == key }
    }

    func save(_ conversation: Conversation) {
        guard !conversation.entries.isEmpty else { return }
        var c = conversation
        c.updated = Date()
        conversations.removeAll { $0.id == c.id }
        conversations.insert(c, at: 0)
        if let data = try? JSONEncoder().encode(c) {
            try? data.write(to: Self.folder.appendingPathComponent("\(c.id.uuidString).json"), options: .atomic)
        }
    }

    func delete(_ conversation: Conversation) {
        conversations.removeAll { $0.id == conversation.id }
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent("\(conversation.id.uuidString).json"))
    }

    // MARK: Saved explanations

    private static func explanationKey(line: String, style: String) -> String { style + "|" + line }

    func explanation(for line: String, style: String) -> LineExplanation? {
        explanations[Self.explanationKey(line: line, style: style)]
    }

    func remember(_ explanation: LineExplanation, for line: String, style: String) {
        explanations[Self.explanationKey(line: line, style: style)] = explanation
        if let data = try? JSONEncoder().encode(explanations) {
            try? data.write(to: Self.explanationsFile, options: .atomic)
        }
    }
}
