import Foundation

struct DictionaryEntry: Hashable {
    var simplified: String
    var traditional: String
    var pinyin: String
    var definitions: [String]

    /// Proper nouns (capitalised pinyin) and "variant of" entries are less useful.
    var isProperNoun: Bool { pinyin.first?.isUppercase == true }
    var isOnlyVariant: Bool { definitions.allSatisfy { $0.contains("variant of") } }

    /// Measure words appear as "CL:個|个[ge4]".
    var measureWords: [String] {
        definitions.filter { $0.hasPrefix("CL:") }
            .flatMap { $0.dropFirst(3).split(separator: ",") }
            .compactMap { cl in cl.split(separator: "|").last.map { String($0.prefix(while: { $0 != "[" })) } }
    }

    var meanings: [String] { definitions.filter { !$0.hasPrefix("CL:") } }
}

struct CharacterInfo {
    var character: String
    /// Ideographic description, e.g. "⿰女子".
    var decomposition: String
    var radical: String
    var definition: String
    var etymologyType: String
    var etymologyHint: String

    /// The components in the decomposition (structure symbols and unknowns removed).
    var components: [String] {
        decomposition.unicodeScalars
            .filter { !(0x2FF0...0x2FFF).contains($0.value) && $0 != "？" }
            .map { String($0) }
    }
}

struct WordLevel {
    /// HSK level (1–6, 7 = the 7–9 band), 0 if not in the HSK lists.
    var hsk: Int
    /// Frequency rank, lower is more common.
    var frequency: Int
}

/// CC-CEDICT, HSK levels, character breakdowns and stroke outlines, loaded from
/// the files bundled with the app. Loading takes a moment, so it happens in the
/// background at launch; lookups before that simply return nothing.
final class ChineseDictionary: @unchecked Sendable {
    static let shared = ChineseDictionary()

    private let lock = NSLock()
    private var entries: [String: [DictionaryEntry]] = [:]
    private var levels: [String: WordLevel] = [:]
    private var characters: [String: CharacterInfo] = [:]
    private var strokeLines: [String: String]?
    private(set) var isLoaded = false

    private static var dataFolder: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("Data", isDirectory: true)
    }

    func loadInBackground() {
        DispatchQueue.global(qos: .userInitiated).async { self.load() }
    }

    private func load() {
        guard let folder = Self.dataFolder else { return }
        var entries: [String: [DictionaryEntry]] = [:]
        entries.reserveCapacity(130_000)
        Self.eachLine(folder.appendingPathComponent("cedict.tsv")) { fields in
            guard fields.count == 4 else { return }
            let entry = DictionaryEntry(simplified: String(fields[0]), traditional: String(fields[1]),
                                        pinyin: String(fields[2]),
                                        definitions: fields[3].components(separatedBy: " / "))
            entries[entry.simplified, default: []].append(entry)
            if entry.traditional != entry.simplified {
                entries[entry.traditional, default: []].append(entry)
            }
        }

        var levels: [String: WordLevel] = [:]
        Self.eachLine(folder.appendingPathComponent("hsk.tsv")) { fields in
            guard fields.count == 3 else { return }
            levels[String(fields[0])] = WordLevel(hsk: Int(fields[1]) ?? 0, frequency: Int(fields[2]) ?? 0)
        }

        var characters: [String: CharacterInfo] = [:]
        Self.eachLine(folder.appendingPathComponent("chars.tsv")) { fields in
            guard fields.count >= 6 else { return }
            characters[String(fields[0])] = CharacterInfo(
                character: String(fields[0]), decomposition: String(fields[1]), radical: String(fields[2]),
                definition: String(fields[3]), etymologyType: String(fields[4]), etymologyHint: String(fields[5]))
        }

        lock.lock()
        self.entries = entries
        self.levels = levels
        self.characters = characters
        isLoaded = true
        lock.unlock()
    }

    private static func eachLine(_ url: URL, _ body: ([Substring]) -> Void) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            body(line.split(separator: "\t", omittingEmptySubsequences: false))
        }
    }

    // MARK: Lookups

    /// Entries for a word, the reading matching `pinyin` first, then common
    /// meanings before proper nouns and bare variants.
    func lookup(_ word: String, pinyin: String? = nil) -> [DictionaryEntry] {
        lock.lock(); let found = entries[word] ?? []; lock.unlock()
        let wanted = pinyin.map(Self.normalize)
        func rank(_ e: DictionaryEntry) -> Int {
            var r = 0
            if let wanted, Self.normalize(e.pinyin) == wanted { r -= 10 }
            if e.isProperNoun { r += 5 }
            if e.isOnlyVariant { r += 3 }
            return r
        }
        return found.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    /// A short gloss for compact places (saved words, flashcards).
    func gloss(_ word: String, pinyin: String? = nil) -> String? {
        guard let entry = lookup(word, pinyin: pinyin).first else { return nil }
        return entry.meanings.prefix(3).joined(separator: "; ")
    }

    func level(of word: String) -> WordLevel? {
        lock.lock(); defer { lock.unlock() }
        return levels[word]
    }

    /// All HSK words up to and including a level (for "I know HSK 1–3").
    func hskWords(upTo level: Int) -> [String] {
        lock.lock(); defer { lock.unlock() }
        return levels.filter { $0.value.hsk > 0 && $0.value.hsk <= level }.map(\.key)
    }

    func character(_ c: String) -> CharacterInfo? {
        lock.lock(); defer { lock.unlock() }
        return characters[c]
    }

    /// SVG outlines of a character's strokes, in stroke order (1024-unit box).
    func strokes(for c: String) -> [String] {
        lock.lock()
        if strokeLines == nil {
            lock.unlock()
            var lines: [String: String] = [:]
            if let folder = Self.dataFolder {
                Self.eachLine(folder.appendingPathComponent("strokes.tsv")) { fields in
                    guard fields.count == 2 else { return }
                    lines[String(fields[0])] = String(fields[1])
                }
            }
            lock.lock()
            strokeLines = lines
        }
        let line = strokeLines?[c]
        lock.unlock()
        return line?.components(separatedBy: "|") ?? []
    }

    /// Compares readings ignoring spacing and case.
    private static func normalize(_ pinyin: String) -> String {
        pinyin.lowercased().replacingOccurrences(of: " ", with: "")
    }
}
