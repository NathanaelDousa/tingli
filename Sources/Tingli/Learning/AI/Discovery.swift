import Foundation

/// A search the teacher suggests for finding videos at your level.
struct SearchIdea: Codable, Hashable, Identifiable {
    var query: String
    var why: String
    var id: String { query }
}

/// A video found on the search page that's open in Discover.
struct FoundVideo: Codable, Hashable {
    var url: String
    var title: String
    var duration: String?
}

/// A video the teacher picked from the search results, and why.
struct VideoPick: Codable, Hashable, Identifiable {
    var url: String
    var title: String
    var reason: String
    var difficulty: String
    var id: String { url }
}

enum DiscoverSource: String, CaseIterable, Identifiable {
    case youtube, bilibili
    var id: String { rawValue }
    var name: String { self == .youtube ? "YouTube" : "Bilibili" }

    func searchURL(_ query: String) -> URL {
        var c: URLComponents
        switch self {
        case .youtube:
            c = URLComponents(string: "https://www.youtube.com/results")!
            c.queryItems = [.init(name: "search_query", value: query)]
        case .bilibili:
            c = URLComponents(string: "https://search.bilibili.com/all")!
            c.queryItems = [.init(name: "keyword", value: query)]
        }
        return c.url!
    }

    var home: URL {
        self == .youtube ? searchURL("learn Chinese comprehensible input") : URL(string: "https://search.bilibili.com/all?keyword=%E4%B8%AD%E6%96%87%E5%90%AC%E5%8A%9B")!
    }
}

/// Finds videos that suit the learner: the teacher writes searches from
/// their level, interests and how much they understood recently, then picks
/// the best results from the real search page. Answers are kept, since cloud
/// teachers cost money.
@MainActor
final class Discovery: ObservableObject {
    @Published private(set) var ideas: [SearchIdea] = []
    @Published var interests: String = UserDefaults.standard.string(forKey: "discoverInterests") ?? "" {
        didSet { UserDefaults.standard.set(interests, forKey: "discoverInterests") }
    }
    @Published var source: DiscoverSource = DiscoverSource(rawValue: UserDefaults.standard.string(forKey: "discoverSource") ?? "") ?? .youtube {
        didSet { UserDefaults.standard.set(source.rawValue, forKey: "discoverSource") }
    }
    /// The search on screen.
    @Published var query = ""
    @Published private(set) var picks: [VideoPick] = []
    @Published private(set) var picksFor: String?
    @Published private(set) var thinkingIdeas = false
    @Published private(set) var thinkingPicks = false
    @Published var problem: String?

    private let teacher: Teacher
    private let history: VideoHistory
    private let known: KnownWords
    private var savedPicks: [String: [VideoPick]] = [:]
    /// The in-app search page; kept so coming back to Discover shows where you were.
    let browser = DiscoverBrowser()

    init(teacher: Teacher, history: VideoHistory, known: KnownWords) {
        self.teacher = teacher
        self.history = history
        self.known = known
        if let data = UserDefaults.standard.data(forKey: "discoverIdeas"),
           let saved = try? JSONDecoder().decode([SearchIdea].self, from: data) {
            ideas = saved
        }
    }

    var providerName: String { teacher.provider.name }

    // MARK: Suggested searches

    func suggestSearches() {
        guard !thinkingIdeas else { return }
        if let setup = teacher.setupProblem { problem = setup; return }
        thinkingIdeas = true
        problem = nil
        let source = self.source
        let ask = """
        Suggest 6 searches I can type into \(source.name) to find videos that are good for my \
        Mandarin listening practice right now. Mix: some for learner content at my level (slow speech, \
        comprehensible input, graded stories, HSK), some for real native content on my interests that \
        isn't too hard. \(source == .bilibili ? "Write the searches in Chinese, as Bilibili is Chinese." : "Write each search in English or Chinese, whichever finds better videos on YouTube.") \
        Keep each search short (2–6 words). For each, say in one short sentence why it suits me.

        \(profile())
        """
        let schema: AIField = .object("Suggestions", [
            .array("searches", of: .object("Search", [
                .string("query", description: "The search text"),
                .string("why", description: "One short sentence on why it suits the learner"),
            ])),
        ])
        Task {
            defer { thinkingIdeas = false }
            do {
                let reply = try await send(ask, schema: schema)
                struct Reply: Decodable { var searches: [SearchIdea] }
                guard let decoded: Reply = Self.decode(reply), !decoded.searches.isEmpty else {
                    problem = "The teacher's answer couldn't be read. Try again."
                    return
                }
                ideas = Array(decoded.searches.prefix(8))
                if let data = try? JSONEncoder().encode(ideas) { UserDefaults.standard.set(data, forKey: "discoverIdeas") }
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    // MARK: Picking from the results

    /// Picks saved earlier for this search, so asking again is free.
    func restorePicks() {
        let key = source.rawValue + "|" + query
        picks = savedPicks[key] ?? []
        picksFor = picks.isEmpty ? nil : query
    }

    func pick(from found: [FoundVideo]) {
        guard !thinkingPicks else { return }
        if let setup = teacher.setupProblem { problem = setup; return }
        let candidates = Array(found.prefix(20))
        guard candidates.count >= 2 else {
            problem = "Wait for the search results to load, then try again."
            return
        }
        thinkingPicks = true
        problem = nil
        let key = source.rawValue + "|" + query
        let list = candidates.enumerated().map { i, v in
            "\(i + 1). \(v.title)" + (v.duration.map { " [\($0)]" } ?? "")
        }.joined(separator: "\n")
        let ask = """
        Here are videos from a \(source.name) search. Pick the 3 or 4 that would be best for my Mandarin \
        listening practice: mostly Mandarin speech (not videos *about* learning in English), at a level \
        I can mostly follow, and interesting to me. Skip anything that looks like it's in another dialect, \
        music only, or very long. Judge from the titles. For each pick give the number, one short reason, \
        and a difficulty: "easy", "just right" or "challenging".

        \(list)

        \(profile())
        """
        let schema: AIField = .object("Picks", [
            .array("picks", of: .object("Pick", [
                .string("number", description: "The video's number in the list"),
                .string("reason", description: "One short sentence on why it suits the learner"),
                .string("difficulty", description: "easy, just right, or challenging"),
            ])),
        ])
        Task {
            defer { thinkingPicks = false }
            do {
                let reply = try await send(ask, schema: schema)
                struct Item: Decodable { var number: String; var reason: String; var difficulty: String }
                struct Reply: Decodable { var picks: [Item] }
                guard let decoded: Reply = Self.decode(reply) else {
                    problem = "The teacher's answer couldn't be read. Try again."
                    return
                }
                // Only ever open links that were really on the page.
                let chosen: [VideoPick] = decoded.picks.compactMap { item in
                    let digits = item.number.filter(\.isNumber)
                    guard let n = Int(digits), candidates.indices.contains(n - 1) else { return nil }
                    let video = candidates[n - 1]
                    return VideoPick(url: video.url, title: video.title, reason: item.reason, difficulty: item.difficulty.lowercased())
                }
                var seen = Set<String>()
                picks = chosen.filter { seen.insert($0.url).inserted }
                picksFor = query
                savedPicks[key] = picks
                if picks.isEmpty { problem = "The teacher didn't find a good match here. Try another search." }
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    // MARK: Helpers

    /// What the teacher knows about the learner, for both prompts.
    private func profile() -> String {
        var lines = ["About me:", "- Level: \(teacher.level)", "- Words I've marked as known: \(known.words.count)"]
        let interests = self.interests.trimmingCharacters(in: .whitespacesAndNewlines)
        if !interests.isEmpty { lines.append("- Interests: \(interests)") }
        let recent = history.videos.prefix(6).map { video -> String in
            var line = "  - \(video.title)"
            if let u = video.understood { line += ": I knew \(Int((u * 100).rounded()))% of the words" }
            return line
        }
        if !recent.isEmpty {
            lines.append("- Videos I watched recently (aim for ones where I'd know around 90–95% of the words):")
            lines += recent
        }
        return lines.joined(separator: "\n")
    }

    private func send(_ text: String, schema: AIField) async throws -> String {
        let system = """
        You help a Mandarin learner find videos to learn from, inside a Mac app that adds subtitles, \
        pinyin and translations to YouTube and Bilibili videos. Be practical and honest; never invent \
        video titles or links.
        """
        return try await AIClient.send(
            AIRequest(system: system, messages: [AIMessage(role: .user, text: text)], schema: schema),
            provider: teacher.provider, model: teacher.model(for: teacher.provider))
    }

    private static func decode<T: Decodable>(_ text: String) -> T? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(text[start...end].utf8))
    }
}
