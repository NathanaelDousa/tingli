import Foundation

/// Words the learner already knows. Unknown words get highlighted in the
/// subtitles, and each video gets a "% known" score.
@MainActor
final class KnownWords: ObservableObject {
    @Published private(set) var words: Set<String> = []

    private static var url: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Tingli/known-words.json")
    }

    init() {
        if let data = try? Data(contentsOf: Self.url),
           let list = try? JSONDecoder().decode([String].self, from: data) {
            words = Set(list)
        }
    }

    func isKnown(_ word: String) -> Bool { words.contains(word) }

    func toggle(_ word: String) {
        if words.contains(word) { words.remove(word) } else { words.insert(word) }
        save()
    }

    func markKnown<S: Sequence>(_ list: S) where S.Element == String {
        words.formUnion(list)
        save()
    }

    func markUnknown(_ word: String) {
        guard words.remove(word) != nil else { return }
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(words.sorted()) {
            try? data.write(to: Self.url, options: .atomic)
        }
    }
}

/// A saved word, which is also a flashcard.
struct SavedWord: Codable, Identifiable, Hashable {
    var id = UUID()
    var word: String
    var pinyin: String
    var meaning: String
    var sentence: String
    var sentenceTranslation: String?
    /// The video it came from (YouTube id, or a media key such as "bili:BV…").
    var videoID: String
    var time: Double
    var lineEnd: Double?
    var added = Date()

    // Spaced repetition (SM-2).
    var due = Date()
    var interval: Double = 0
    var ease: Double = 2.5
    var reps = 0
    var lapses = 0

    init(word: String, pinyin: String, meaning: String, sentence: String, sentenceTranslation: String?,
         videoID: String, time: Double, lineEnd: Double?) {
        self.word = word
        self.pinyin = pinyin
        self.meaning = meaning
        self.sentence = sentence
        self.sentenceTranslation = sentenceTranslation
        self.videoID = videoID
        self.time = time
        self.lineEnd = lineEnd
    }

    // Words saved by earlier versions have no scheduling fields yet.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        word = try c.decode(String.self, forKey: .word)
        pinyin = try c.decodeIfPresent(String.self, forKey: .pinyin) ?? ""
        meaning = try c.decodeIfPresent(String.self, forKey: .meaning) ?? ""
        sentence = try c.decodeIfPresent(String.self, forKey: .sentence) ?? ""
        sentenceTranslation = try c.decodeIfPresent(String.self, forKey: .sentenceTranslation)
        videoID = try c.decodeIfPresent(String.self, forKey: .videoID) ?? ""
        time = try c.decodeIfPresent(Double.self, forKey: .time) ?? 0
        lineEnd = try c.decodeIfPresent(Double.self, forKey: .lineEnd)
        added = try c.decodeIfPresent(Date.self, forKey: .added) ?? Date()
        due = try c.decodeIfPresent(Date.self, forKey: .due) ?? Date()
        interval = try c.decodeIfPresent(Double.self, forKey: .interval) ?? 0
        ease = try c.decodeIfPresent(Double.self, forKey: .ease) ?? 2.5
        reps = try c.decodeIfPresent(Int.self, forKey: .reps) ?? 0
        lapses = try c.decodeIfPresent(Int.self, forKey: .lapses) ?? 0
    }

    var isDue: Bool { due <= Date() }

    enum Grade: Int, CaseIterable { case again, hard, good, easy }

    /// SM-2 scheduling, the algorithm Anki is based on.
    mutating func review(_ grade: Grade, now: Date = Date()) {
        switch grade {
        case .again:
            lapses += 1
            reps = 0
            interval = 0
            ease = max(1.3, ease - 0.2)
            due = now.addingTimeInterval(60)          // see it again in a minute
            return
        case .hard:
            ease = max(1.3, ease - 0.15)
            interval = reps == 0 ? 1 : max(1, interval * 1.2)
        case .good:
            interval = reps == 0 ? 1 : (reps == 1 ? 3 : interval * ease)
        case .easy:
            ease += 0.15
            interval = reps == 0 ? 4 : interval * ease * 1.3
        }
        reps += 1
        due = now.addingTimeInterval(interval * 86_400)
    }

    /// What each grade would schedule, for the button labels.
    func preview(_ grade: Grade) -> String {
        var copy = self
        copy.review(grade)
        let seconds = copy.due.timeIntervalSinceNow
        if seconds < 3600 { return "<1h" }
        let days = seconds / 86_400
        if days < 1.5 { return "1d" }
        if days < 30 { return "\(Int(days.rounded()))d" }
        return "\(Int((days / 30).rounded()))mo"
    }
}
