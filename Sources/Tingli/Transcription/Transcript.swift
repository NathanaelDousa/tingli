import Foundation

/// A transcribed subtitle line with a real time for every character.
struct TimedLine: Codable, Hashable {
    var text: String
    var start: Double
    var end: Double
    /// One [start, end] per Character of `text`, in video seconds.
    var chars: [[Double]]

    var charTimes: [(Double, Double)] { chars.map { ($0[0], $0[1]) } }
}

/// Turns recognised words into readable subtitle lines.
enum LineBuilder {
    /// The recogniser stretches a word's end over any pause that follows it;
    /// a syllable is rarely longer than this.
    private static let maxSyllable = 0.42

    static func lines(from words: [HelperMessage.Word]) -> [TimedLine] {
        var lines: [TimedLine] = []
        var text = ""
        var chars: [[Double]] = []
        var hanCount = 0
        var lastEnd: Double?

        func flush() {
            defer { text = ""; chars = []; hanCount = 0 }
            while text.last == " " { text.removeLast(); chars.removeLast() }
            guard ChineseText.containsHan(text), let first = chars.first else { return }
            let lastSpoken = chars.last(where: { $0[1] > $0[0] }) ?? chars[chars.count - 1]
            lines.append(TimedLine(text: text, start: first[0], end: lastSpoken[1] + 0.5, chars: chars))
        }

        for word in words {
            let pieces = Array(word.t)
            let han = pieces.filter { ChineseText.containsHan(String($0)) }.count
            let spoken = max(han, pieces.contains(where: { $0.isLetter || $0.isNumber }) ? 1 : 0)
            // The recogniser's word ranges sit back to back, so a word's start
            // swallows any pause before it while its end is accurate. Time the
            // syllables backwards from the end.
            let span = min(word.e - word.s, maxSyllable * Double(max(spoken, 1)))
            let speechStart = word.e - span

            // A long silence before this word starts a new line.
            if let lastEnd, speechStart - lastEnd > 1.2, hanCount > 0 { flush() }

            var cursor = speechStart
            for char in pieces {
                // Chinese needs no spaces; keep one only between Latin words.
                if char.isWhitespace {
                    if let last = text.last, last.isASCII, last.isLetter || last.isNumber {
                        text.append(" ")
                        chars.append([cursor, cursor])
                    }
                    continue
                }
                let s = String(char)
                // Punctuation never opens a line: it belongs to the line before.
                if text.isEmpty, !ChineseText.containsHan(s), !(char.isLetter || char.isNumber) {
                    if !lines.isEmpty {
                        lines[lines.count - 1].text.append(char)
                        let end = lines[lines.count - 1].chars.last?[1] ?? cursor
                        lines[lines.count - 1].chars.append([end, end])
                    }
                    continue
                }
                let weight = ChineseText.containsHan(s) ? 1.0 : (char.isLetter || char.isNumber ? 0.5 : 0)
                let length = spoken > 0 ? span * weight / Double(max(spoken, 1)) : 0
                text.append(char)
                chars.append([cursor, cursor + length])
                cursor += length
            }
            hanCount += han
            if han > 0 { lastEnd = word.e }

            let isSentenceEnd = pieces.contains { "。！？!?".contains($0) }
            let isPause = pieces.contains { "，,、；;：:".contains($0) }
            if isSentenceEnd || (isPause && hanCount >= 12) || hanCount >= 22 {
                flush()
            }
        }
        flush()
        return lines
    }
}

/// Which stretches of the video already have subtitles.
struct Coverage: Codable {
    private(set) var ranges: [[Double]] = []

    mutating func add(_ start: Double, _ end: Double) {
        guard end > start else { return }
        ranges.append([start, end])
        ranges.sort { $0[0] < $1[0] }
        var merged: [[Double]] = []
        for r in ranges {
            if var last = merged.last, r[0] <= last[1] + 0.5 {
                last[1] = max(last[1], r[1])
                merged[merged.count - 1] = last
            } else {
                merged.append(r)
            }
        }
        ranges = merged
    }

    /// The covered stretch containing `t`, if any.
    func range(containing t: Double) -> (start: Double, end: Double)? {
        ranges.first { $0[0] - 0.5 <= t && t <= $0[1] }.map { ($0[0], $0[1]) }
    }

    /// The first covered stretch that starts after `t`.
    func next(after t: Double) -> (start: Double, end: Double)? {
        ranges.first { $0[0] > t }.map { ($0[0], $0[1]) }
    }
}

/// Transcripts saved per video, so a video is only transcribed once.
struct TranscriptCache: Codable {
    var version = 1
    var videoID: String
    var lines: [TimedLine] = []
    var coverage = Coverage()
    var complete = false

    private static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Tingli/Transcripts", isDirectory: true)
    }

    static func load(media: Media) -> TranscriptCache? {
        load(videoID: media.cacheName)
    }

    static func load(videoID: String) -> TranscriptCache? {
        let url = folder.appendingPathComponent("\(videoID).json")
        guard let data = try? Data(contentsOf: url),
              let cache = try? JSONDecoder().decode(TranscriptCache.self, from: data),
              cache.version == 1 else { return nil }
        return cache
    }

    func save() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) {
            try? data.write(to: Self.folder.appendingPathComponent("\(videoID).json"), options: .atomic)
        }
    }

    /// Adds lines, skipping any that repeat a stretch already transcribed.
    mutating func merge(_ new: [TimedLine]) -> Bool {
        var changed = false
        for line in new {
            let overlaps = lines.contains { other in
                let overlap = min(other.end, line.end) - max(other.start, line.start)
                return overlap > 0.5 * min(line.end - line.start, other.end - other.start)
            }
            if !overlaps {
                lines.append(line)
                changed = true
            }
        }
        if changed { lines.sort { $0.start < $1.start } }
        return changed
    }
}
