import Foundation
import NaturalLanguage

struct Syllable: Hashable {
    var hanzi: String
    var pinyin: String
    /// 1–4 for the four tones, 5 for the neutral tone, 0 for non-Chinese text.
    var tone: Int
}

/// A word (or punctuation run) inside a subtitle line, with its estimated timing.
struct Token: Identifiable, Hashable {
    let id: Int
    var text: String
    var isWord: Bool
    var syllables: [Syllable]
    var start: Double
    var end: Double

    var pinyin: String { syllables.map(\.pinyin).filter { !$0.isEmpty }.joined(separator: " ") }
}

enum ChineseText {
    static func isHan(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x20000...0x2A6DF, 0xF900...0xFAFF: return true
        default: return false
        }
    }

    static func containsHan(_ s: String) -> Bool { s.unicodeScalars.contains(where: isHan) }

    static func hanCount(_ s: String) -> Int { s.unicodeScalars.filter(isHan).count }

    /// Splits a Chinese line into words (Apple's on-device segmenter), keeping
    /// punctuation and spaces as non-word tokens so the line can be rebuilt.
    static func segment(_ text: String) -> [(text: String, isWord: Bool)] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(.simplifiedChinese)
        tokenizer.string = text

        var result: [(String, Bool)] = []
        var cursor = text.startIndex
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            if cursor < range.lowerBound {
                result.append((String(text[cursor..<range.lowerBound]), false))
            }
            result.append((String(text[range]), true))
            cursor = range.upperBound
            return true
        }
        if cursor < text.endIndex {
            result.append((String(text[cursor...]), false))
        }
        return result
    }

    /// Mandarin → pinyin with tone marks, using the transform built into macOS.
    static func pinyin(_ s: String) -> String {
        let mutable = NSMutableString(string: s)
        CFStringTransform(mutable, nil, kCFStringTransformMandarinLatin, false)
        return mutable as String
    }

    static func tone(of syllable: String) -> Int {
        let decomposed = syllable.decomposedStringWithCanonicalMapping.unicodeScalars
        if decomposed.contains("\u{0304}") { return 1 }
        if decomposed.contains("\u{0301}") { return 2 }
        if decomposed.contains("\u{030C}") { return 3 }
        if decomposed.contains("\u{0300}") { return 4 }
        return 5
    }

    /// Per-character pinyin for a word. Transforming the whole word first gives
    /// better readings for characters with several pronunciations (了, 的, 行…).
    static func syllables(for word: String) -> [Syllable] {
        let chars = word.map(String.init)
        let hanChars = chars.filter(containsHan)
        guard !hanChars.isEmpty else {
            return [Syllable(hanzi: word, pinyin: "", tone: 0)]
        }

        let wordReading = pinyin(word).split(separator: " ").map(String.init)
        var readings = wordReading
        if wordReading.count != chars.count {
            readings = chars.map { containsHan($0) ? pinyin($0) : "" }
        }

        return zip(chars, readings).map { char, reading in
            containsHan(char)
                ? Syllable(hanzi: char, pinyin: reading, tone: tone(of: reading))
                : Syllable(hanzi: char, pinyin: "", tone: 0)
        }
    }

    /// Builds tokens for a subtitle file line. Files only give a line's start
    /// and end, so the duration is spread over the characters: Mandarin is close
    /// to one syllable per beat, which makes this a good estimate.
    static func tokens(for cue: Cue) -> [Token] {
        let chars = Array(cue.text)
        let weights: [Double] = chars.map { char in
            let s = String(char)
            if containsHan(s) { return 1 }
            if s.rangeOfCharacter(from: .alphanumerics) != nil { return 0.35 }
            return 0
        }
        let total = max(weights.reduce(0, +), 1)
        // Speech usually ends a little before the cue does.
        let duration = max(cue.end - cue.start, 0.1) * 0.92
        var cursor = cue.start
        let times: [(Double, Double)] = weights.map { w in
            let length = duration * w / total
            defer { cursor += length }
            return (cursor, cursor + length)
        }
        return tokens(text: cue.text, charTimes: times)
    }

    /// Splits a line into words and gives each word the time span of its
    /// characters. `charTimes` has one (start, end) per Character of `text`.
    static func tokens(text: String, charTimes: [(Double, Double)]) -> [Token] {
        var offset = 0
        var tokens: [Token] = []
        for (index, piece) in segment(text).enumerated() {
            let count = piece.text.count
            let range = offset..<min(offset + count, charTimes.count)
            offset += count
            let start = range.isEmpty ? (tokens.last?.end ?? 0) : charTimes[range.lowerBound].0
            let end = range.isEmpty ? start : charTimes[range.upperBound - 1].1
            tokens.append(Token(
                id: index,
                text: piece.text,
                isWord: piece.isWord,
                syllables: piece.isWord ? syllables(for: piece.text) : [Syllable(hanzi: piece.text, pinyin: "", tone: 0)],
                start: start,
                end: max(end, start)
            ))
        }
        return tokens
    }
}
