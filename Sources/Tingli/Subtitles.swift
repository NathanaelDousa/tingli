import Foundation

/// One timed subtitle line, as read from an .srt or .vtt file.
struct Cue {
    var start: Double
    var end: Double
    /// The Chinese text of the line.
    var text: String
    /// A translation that came with the file (bilingual subtitles), if any.
    var providedTranslation: String?
}

enum SubtitleParser {
    /// Parses SRT or WebVTT content. Lines without Chinese characters inside a
    /// cue that also has Chinese are kept as the line's translation.
    static func parse(_ content: String) -> [Cue] {
        let normalized = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var cues: [Cue] = []

        for block in blocks {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timeIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[timeIndex].components(separatedBy: "-->")
            guard parts.count == 2,
                  let start = parseTime(parts[0]),
                  let end = parseTime(parts[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? "")
            else { continue }

            let textLines = lines[(timeIndex + 1)...]
                .map(stripTags)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !textLines.isEmpty else { continue }

            let chinese = textLines.filter(ChineseText.containsHan)
            let other = textLines.filter { !ChineseText.containsHan($0) }
            if chinese.isEmpty {
                cues.append(Cue(start: start, end: end, text: textLines.joined(separator: " ")))
            } else {
                cues.append(Cue(
                    start: start,
                    end: end,
                    text: chinese.joined(separator: " "),
                    providedTranslation: other.isEmpty ? nil : other.joined(separator: " ")
                ))
            }
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// Accepts "01:02:03,456", "01:02:03.456", "02:03.456".
    static func parseTime(_ raw: String) -> Double? {
        let s = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let pieces = s.split(separator: ":").map(String.init)
        guard (2...3).contains(pieces.count) else { return nil }
        var total = 0.0
        for piece in pieces {
            guard let value = Double(piece) else { return nil }
            total = total * 60 + value
        }
        return total
    }

    private static func stripTags(_ line: String) -> String {
        line.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\{[^}]+\\}", with: "", options: .regularExpression)
    }
}
