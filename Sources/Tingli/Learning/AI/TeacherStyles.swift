import Foundation
import AppKit
import UniformTypeIdentifiers

/// A teacher personality: a name and the instructions that shape how the AI
/// teaches. Shared as small `.teacher` files (JSON) that anyone can write.
struct TeacherStyle: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var emoji: String
    var summary: String
    var instructions: String
    var author: String?
    var version: Int?

    init(id: String, name: String, emoji: String, summary: String, instructions: String,
         author: String? = nil, version: Int? = nil) {
        self.id = id; self.name = name; self.emoji = emoji; self.summary = summary
        self.instructions = instructions; self.author = author; self.version = version
    }

    /// Lenient, because people write these files by hand: only name and
    /// instructions are required, and the version may be a number or a string.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        instructions = try c.decode(String.self, forKey: .instructions)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? nil
            ?? "community." + name.lowercased().filter { $0.isLetter || $0.isNumber }
        emoji = (try? c.decodeIfPresent(String.self, forKey: .emoji)) ?? nil ?? "🧑‍🏫"
        summary = (try? c.decodeIfPresent(String.self, forKey: .summary)) ?? nil ?? ""
        author = (try? c.decodeIfPresent(String.self, forKey: .author)) ?? nil
        if let number = try? c.decodeIfPresent(Int.self, forKey: .version) {
            version = number
        } else if let text = try? c.decodeIfPresent(String.self, forKey: .version) {
            version = Int(text)
        } else {
            version = nil
        }
    }

    /// Built-in styles ship with the app and can't be deleted.
    var isBuiltIn: Bool { id.hasPrefix("builtin.") }

    static let fileExtension = "teacher"
    static let maxInstructionLength = 4000

    static let builtIns: [TeacherStyle] = [
        TeacherStyle(
            id: "builtin.friendly", name: "Friendly tutor", emoji: "🙂",
            summary: "Warm, encouraging, explains in plain English.",
            instructions: """
            Be warm and encouraging. Explain in plain English, as if to a curious friend. \
            Celebrate progress, keep corrections gentle, and end with one small thing to try.
            """),
        TeacherStyle(
            id: "builtin.examiner", name: "HSK examiner", emoji: "📝",
            summary: "Precise and exam-focused: patterns, HSK levels, common mistakes.",
            instructions: """
            Teach like a precise HSK exam coach. Name grammar patterns with their structure \
            (for example "Subject + 把 + Object + Verb + Complement"), say which HSK level they belong to, \
            point out the mistakes learners make most often, and correct errors directly. No small talk.
            """),
        TeacherStyle(
            id: "builtin.streetwise", name: "Street-smart friend", emoji: "😎",
            summary: "How people really talk: slang, tone, what's natural and what's textbook.",
            instructions: """
            Talk like a fun friend from Beijing or Shanghai. Focus on how people actually speak: \
            spoken versus written forms, slang, filler words, tone and attitude, and what sounds \
            natural versus "textbook". Mention regional differences (mainland, Taiwan) when relevant. Keep it casual.
            """),
        TeacherStyle(
            id: "builtin.socratic", name: "Socratic coach", emoji: "🤔",
            summary: "Asks you questions so you work things out yourself.",
            instructions: """
            Don't hand over answers straight away. Ask the learner one short guiding question at a time \
            so they work it out themselves, then confirm or nudge. Give the full answer only if they ask for it \
            or are clearly stuck after two tries.
            """),
        TeacherStyle(
            id: "builtin.immersion", name: "沉浸式 Immersion", emoji: "🇨🇳",
            summary: "Answers in simple Chinese, with English only when needed.",
            instructions: """
            Reply mainly in simple Chinese at or slightly above the learner's level, with pinyin for \
            harder words. Add a short English note only for something the learner would likely misunderstand. \
            Encourage the learner to reply in Chinese too.
            """),
        TeacherStyle(
            id: "builtin.patient", name: "Patient beginner coach", emoji: "🌱",
            summary: "Very simple and slow: one idea at a time, pinyin everywhere.",
            instructions: """
            The learner is just starting out. Use very simple English and explain one idea at a time. \
            Write pinyin with tone marks next to every Chinese word, avoid grammar jargon, and use \
            everyday comparisons. Keep answers short and reassure them that mistakes are normal.
            """),
        TeacherStyle(
            id: "builtin.tones", name: "Pronunciation coach", emoji: "🎤",
            summary: "Tones, tone changes and sounds English speakers find tricky.",
            instructions: """
            Focus on pronunciation. For each word, give the pinyin and describe the tones \
            (high, rising, dip, falling, neutral) and any tone changes in context, such as 不 and 一 \
            changing tone, or two third tones in a row. Point out sounds English speakers often get wrong \
            (zh/z/j, x/sh/s, ü, the -i after zh/ch/sh/r) and suggest a short phrase to practise out loud.
            """),
        TeacherStyle(
            id: "builtin.characters", name: "Character detective", emoji: "🔍",
            summary: "The stories inside the characters: parts, radicals, memory tricks.",
            instructions: """
            Help the learner remember characters. Break characters into their components and radicals, \
            say which part hints at the meaning and which at the sound, tell the character's origin when \
            it's well established (say when an explanation is only a memory aid, not real history), and \
            link to other characters sharing the same part.
            """),
        TeacherStyle(
            id: "builtin.culture", name: "Culture guide", emoji: "🏮",
            summary: "The culture behind the words: customs, idioms, references.",
            instructions: """
            Explain the cultural background behind what is said: customs, politeness and social norms, \
            history, idioms (成语) and pop-culture references. Say when something would sound odd or rude \
            in real life, and how people would actually react. Keep the language explanation too, but bring it to life.
            """),
        TeacherStyle(
            id: "builtin.traveler", name: "Travel buddy", emoji: "🧳",
            summary: "Practical phrases you can use on a trip, right away.",
            instructions: """
            Focus on what the learner can use while travelling in China or Taiwan: ordering food, shopping, \
            directions, transport and small talk. Turn what is said in the video into ready-to-use phrases with \
            pinyin, mention useful polite forms, and give a short role-play line they could try.
            """),
        TeacherStyle(
            id: "builtin.business", name: "Business Chinese", emoji: "💼",
            summary: "Formal and professional Chinese for work, meetings and email.",
            instructions: """
            Teach professional Chinese. Contrast casual and formal ways of saying things, point out \
            words used in meetings, email and negotiation, explain business etiquette (titles, 您, indirect \
            refusals), and suggest how to rephrase what is said in the video for a work setting.
            """),
    ]
}

/// Built-in and installed teacher styles, and which one is in use.
@MainActor
final class TeacherStyleStore: ObservableObject {
    static let shared = TeacherStyleStore()

    @Published private(set) var installed: [TeacherStyle] = []
    @Published var selectedID: String = UserDefaults.standard.string(forKey: "teacherStyle") ?? "builtin.friendly" {
        didSet { UserDefaults.standard.set(selectedID, forKey: "teacherStyle") }
    }
    /// A style file the learner opened, waiting for them to confirm installing it.
    @Published var pendingInstall: TeacherStyle?
    @Published var installError: String?

    var all: [TeacherStyle] { TeacherStyle.builtIns + installed }
    var selected: TeacherStyle { all.first { $0.id == selectedID } ?? TeacherStyle.builtIns[0] }

    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Tingli/Teacher Styles", isDirectory: true)
    }

    private init() { reload() }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        installed = files.filter { $0.pathExtension == TeacherStyle.fileExtension }
            .compactMap { try? Self.read($0) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Reads and checks a style file; it is only installed once confirmed.
    func open(_ url: URL) {
        installError = nil
        do {
            pendingInstall = try Self.read(url)
        } catch {
            installError = "\(url.lastPathComponent) isn't a valid teacher style: \(error.localizedDescription)"
        }
    }

    func confirmInstall() {
        guard var style = pendingInstall else { return }
        pendingInstall = nil
        if style.isBuiltIn { style.id = "user." + style.id }
        save(style)
        selectedID = style.id
    }

    func save(_ style: TeacherStyle) {
        guard !style.isBuiltIn else { return }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? encoder.encode(style) {
            try? data.write(to: Self.url(for: style), options: .atomic)
        }
        reload()
    }

    func delete(_ style: TeacherStyle) {
        guard !style.isBuiltIn else { return }
        try? FileManager.default.removeItem(at: Self.url(for: style))
        if selectedID == style.id { selectedID = "builtin.friendly" }
        reload()
    }

    /// Saves a style as a `.teacher` file to share.
    func export(_ style: TeacherStyle) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: TeacherStyle.fileExtension) ?? .json]
        panel.nameFieldStringValue = "\(style.name).\(TeacherStyle.fileExtension)"
        panel.message = "Share this teacher style. Anyone with the app can open the file to install it."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var copy = style
        if copy.isBuiltIn { copy.id = "user." + copy.id.dropFirst("builtin.".count) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? encoder.encode(copy) { try? data.write(to: url, options: .atomic) }
    }

    func presentInstallPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: TeacherStyle.fileExtension) ?? .json, .json]
        panel.message = "Choose a teacher style file (.teacher)"
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    static func newStyle() -> TeacherStyle {
        TeacherStyle(id: "user." + UUID().uuidString.prefix(8).lowercased(), name: "My teacher", emoji: "🧑‍🏫",
                     summary: "", instructions: "", author: nil, version: 1)
    }

    private static func url(for style: TeacherStyle) -> URL {
        let safe = style.id.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "-", options: .regularExpression)
        return folder.appendingPathComponent("\(safe).\(TeacherStyle.fileExtension)")
    }

    private static func read(_ url: URL) throws -> TeacherStyle {
        let data = try Data(contentsOf: url)
        guard data.count < 64_000 else { throw StyleError("the file is too large") }
        var style: TeacherStyle
        do {
            style = try JSONDecoder().decode(TeacherStyle.self, from: data)
        } catch {
            throw StyleError("it isn't a teacher style file. It needs at least a \"name\" and \"instructions\".")
        }
        // A shared file can't replace one of the built-in styles.
        if style.isBuiltIn { style.id = "community." + style.id.dropFirst("builtin.".count) }
        style.name = String(style.name.prefix(60))
        style.emoji = String(style.emoji.prefix(4))
        style.summary = String(style.summary.prefix(200))
        guard !style.name.trimmingCharacters(in: .whitespaces).isEmpty else { throw StyleError("it has no name") }
        guard !style.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw StyleError("it has no instructions") }
        style.instructions = String(style.instructions.prefix(TeacherStyle.maxInstructionLength))
        return style
    }

    private struct StyleError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}
