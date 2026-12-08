import Foundation
import AVFoundation

// MARK: - Recording

/// Records the learner's voice from the microphone as 16 kHz mono samples.
@MainActor
final class VoiceRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var level: Float = 0
    @Published var error: String?
    private(set) var samples: [Float] = []
    nonisolated static let sampleRate = 16_000.0

    private let engine = AVAudioEngine()
    private let collected = LockedValue<[Float]>([])
    private var player: AVAudioPlayer?

    func start() async {
        error = nil
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        guard granted else {
            error = "Microphone access is off. Turn it on for Tingli in System Settings › Privacy & Security › Microphone."
            return
        }
        collected.value = []
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0,
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inputFormat, to: target) else {
            error = "No microphone found."
            return
        }
        let collected = self.collected
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] buffer, _ in
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Self.sampleRate / inputFormat.sampleRate) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
            var fed = false
            converter.convert(to: out, error: nil) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true
                status.pointee = .haveData
                return buffer
            }
            guard let data = out.floatChannelData?[0] else { return }
            let chunk = Array(UnsafeBufferPointer(start: data, count: Int(out.frameLength)))
            collected.value += chunk
            let rms = sqrt(chunk.reduce(0) { $0 + $1 * $1 } / Float(max(chunk.count, 1)))
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.level = rms } }
        }
        do {
            try engine.start()
            isRecording = true
        } catch {
            input.removeTap(onBus: 0)
            self.error = "Couldn't start the microphone: \(error.localizedDescription)"
        }
    }

    func stop() {
        guard isRecording else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRecording = false
        level = 0
        samples = collected.value
    }

    /// Plays back what was recorded.
    func playBack() {
        guard !samples.isEmpty,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tingli-shadowing.caf")
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
            player = try AVAudioPlayer(contentsOf: url)
            player?.play()
        } catch {
            self.error = "Couldn't play the recording."
        }
    }
}

// MARK: - Pitch

/// Fundamental-frequency tracking with the YIN algorithm.
enum PitchTracker {
    struct Frame { var time: Double; var hz: Double?; var energy: Float }

    static func track(_ samples: [Float], sampleRate: Double = VoiceRecorder.sampleRate) -> [Frame] {
        let window = 640                       // 40 ms
        let hop = 160                          // 10 ms
        let minLag = Int(sampleRate / 450)     // highest pitch
        let maxLag = Int(sampleRate / 65)      // lowest pitch
        guard samples.count > window + maxLag else { return [] }

        var frames: [Frame] = []
        var diff = [Float](repeating: 0, count: maxLag + 1)
        var start = 0
        while start + window + maxLag < samples.count {
            var energy: Float = 0
            for i in start..<(start + window) { energy += samples[i] * samples[i] }
            energy = sqrt(energy / Float(window))

            // Difference function.
            for lag in 1...maxLag {
                var sum: Float = 0
                for i in start..<(start + window) {
                    let d = samples[i] - samples[i + lag]
                    sum += d * d
                }
                diff[lag] = sum
            }
            // Cumulative mean normalised difference, then the first dip under threshold.
            var running: Float = 0
            var best: Int?
            var cmnd = [Float](repeating: 1, count: maxLag + 1)
            for lag in 1...maxLag {
                running += diff[lag]
                cmnd[lag] = running > 0 ? diff[lag] * Float(lag) / running : 1
            }
            var lag = minLag
            while lag <= maxLag {
                if cmnd[lag] < 0.15 {
                    while lag + 1 <= maxLag && cmnd[lag + 1] < cmnd[lag] { lag += 1 }
                    best = lag
                    break
                }
                lag += 1
            }
            var hz: Double?
            if let best, best > minLag, best < maxLag {
                // Parabolic interpolation for a finer estimate.
                let a = cmnd[best - 1], b = cmnd[best], c = cmnd[best + 1]
                let denom = a - 2 * b + c
                let shift = denom != 0 ? Double((a - c) / (2 * denom)) : 0
                hz = sampleRate / (Double(best) + shift)
            }
            frames.append(Frame(time: Double(start + window / 2) / sampleRate, hz: hz, energy: energy))
            start += hop
        }

        // Drop pitch in quiet frames and lone octave jumps.
        let loud = frames.map(\.energy).sorted()
        let floor = max(0.01, (loud.isEmpty ? 0 : loud[Int(Double(loud.count) * 0.9)]) * 0.12)
        for i in frames.indices where frames[i].energy < floor { frames[i].hz = nil }
        for i in 1..<max(frames.count - 1, 1) {
            guard let h = frames[i].hz, let p = frames[i - 1].hz, let n = frames[i + 1].hz else { continue }
            if abs(log2(h / p)) > 0.6 && abs(log2(h / n)) > 0.6 { frames[i].hz = (p + n) / 2 }
        }
        return frames
    }
}

// MARK: - Tone feedback

/// Measures the pitch of each recorded syllable so it can be shown against
/// the shape its tone should have.
enum ToneCoach {
    struct Syllable: Identifiable {
        let id: Int
        var hanzi: String
        var pinyin: String
        /// The tone to aim for, after tone sandhi (3+3, 不, 一).
        var tone: Int
        /// Pitch over the syllable, in semitones relative to the speaker's middle.
        var contour: [Double]
        /// What the tone should sound like.
        var hint: String { ToneCoach.hints[tone] ?? "" }
    }

    static let hints: [Int: String] = [
        1: "Tone 1: high and level.", 2: "Tone 2: rising, like asking \"what?\"",
        3: "Tone 3: low (dipping when said alone).", 4: "Tone 4: starts high, drops fast.",
        5: "Neutral tone: short and light.",
    ]

    struct Target { var hanzi: String; var pinyin: String; var tone: Int; var start: Double; var end: Double }

    /// Targets for a line, with the tone changes that happen in connected speech.
    static func targets(for line: StudyLine) -> [Target] {
        var list: [Target] = []
        for token in line.tokens where token.isWord {
            let han = token.syllables.filter { $0.tone > 0 }
            guard !han.isEmpty else { continue }
            let step = (token.end - token.start) / Double(han.count)
            for (i, s) in han.enumerated() {
                list.append(Target(hanzi: s.hanzi, pinyin: s.pinyin, tone: s.tone,
                                   start: token.start + Double(i) * step, end: token.start + Double(i + 1) * step))
            }
        }
        for i in list.indices.dropLast() {
            let next = list[i + 1].tone
            if list[i].tone == 3 && next == 3 { list[i].tone = 2 }
            if list[i].hanzi == "不" && next == 4 { list[i].tone = 2 }
            if list[i].hanzi == "一" && list[i].tone == 1 { list[i].tone = next == 4 ? 2 : (next >= 1 && next <= 3 ? 4 : 1) }
        }
        return list
    }

    static func assess(samples: [Float], line: StudyLine) -> [Syllable] {
        let targets = targets(for: line)
        let frames = PitchTracker.track(samples)
        let voiced = frames.filter { $0.hz != nil }
        guard let first = voiced.first?.time, let last = voiced.last?.time, last - first > 0.2, !targets.isEmpty else {
            return targets.enumerated().map { i, t in
                Syllable(id: i, hanzi: t.hanzi, pinyin: t.pinyin, tone: t.tone, contour: [])
            }
        }
        let pitches = voiced.compactMap(\.hz).sorted()
        let reference = pitches[pitches.count / 2]
        let spread = max(3.0, semitones(pitches[Int(Double(pitches.count) * 0.9)], reference)
                              - semitones(pitches[Int(Double(pitches.count) * 0.1)], reference))

        let segments = syllableSegments(frames: frames, count: targets.count)
        return targets.enumerated().map { i, t in
            let segment = segments[i]
            // Judge the core of the syllable: its edges blend into the neighbours.
            let trim = (segment.upperBound - segment.lowerBound) / 8
            let core = (segment.lowerBound + trim)..<max(segment.lowerBound + trim + 1, segment.upperBound - trim)
            let contour = frames[core.clamped(to: frames.indices)].compactMap { $0.hz.map { semitones($0, reference) } }
            // Pitch drifts down over a sentence: judge height against the
            // syllables around this one rather than the whole line.
            let mid = (segment.lowerBound + segment.upperBound) / 2
            let window = max(0, mid - 90)..<min(frames.count, mid + 90)
            let nearby = frames[window].compactMap { $0.hz.map { semitones($0, reference) } }.sorted()
            let local = nearby.isEmpty ? 0 : nearby[nearby.count / 2]
            return Syllable(id: i, hanzi: t.hanzi, pinyin: t.pinyin, tone: t.tone,
                            contour: contour.map { $0 - local })
        }
    }

    /// Splits the recording into one frame range per syllable. Syllables are
    /// voiced stretches, usually separated by a consonant or a dip in loudness:
    /// start from the voiced runs, merge the closest when there are too many and
    /// split the longest at their quietest point when there are too few.
    private static func syllableSegments(frames: [PitchTracker.Frame], count: Int) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var start: Int?
        for (i, f) in frames.enumerated() {
            if f.hz != nil { if start == nil { start = i } } else if let s = start {
                if i - s >= 3 { runs.append(s..<i) }
                start = nil
            }
        }
        if let s = start, frames.count - s >= 3 { runs.append(s..<frames.count) }
        guard !runs.isEmpty else { return Array(repeating: 0..<0, count: count) }

        // Consonants can break one syllable into fragments: fold the shortest
        // run into the neighbour it continues best (small gap, close pitch).
        func edgePitch(_ r: Range<Int>, last: Bool) -> Double? {
            let hz = frames[r].compactMap(\.hz)
            return last ? hz.last : hz.first
        }
        func cost(_ a: Range<Int>, _ b: Range<Int>) -> Double {
            let gap = Double(b.lowerBound - a.upperBound)
            guard let x = edgePitch(a, last: true), let y = edgePitch(b, last: false) else { return gap }
            return gap + 1.5 * abs(12 * log2(y / x))
        }
        while runs.count > count {
            let shortest = runs.indices.min { runs[$0].count < runs[$1].count }!
            let left = shortest > 0 ? cost(runs[shortest - 1], runs[shortest]) : .infinity
            let right = shortest < runs.count - 1 ? cost(runs[shortest], runs[shortest + 1]) : .infinity
            let i = left <= right ? shortest - 1 : shortest
            runs[i] = runs[i].lowerBound..<runs[i + 1].upperBound
            runs.remove(at: i + 1)
        }
        while runs.count < count {
            guard let longest = runs.indices.max(by: { runs[$0].count < runs[$1].count }),
                  runs[longest].count >= 6 else { break }
            let r = runs[longest]
            // Quietest frame in the middle part of the run.
            let lo = r.lowerBound + r.count / 4, hi = r.upperBound - r.count / 4
            let cut = (lo..<hi).min { frames[$0].energy < frames[$1].energy } ?? (r.lowerBound + r.count / 2)
            runs[longest] = r.lowerBound..<cut
            runs.insert(cut..<r.upperBound, at: longest + 1)
        }
        while runs.count < count { runs.append(runs.last!.upperBound..<runs.last!.upperBound) }
        return runs
    }

    private static func semitones(_ hz: Double, _ reference: Double) -> Double { 12 * log2(hz / reference) }

    /// The ideal shape of a tone, from 0 to 1 across the syllable, in the same
    /// relative semitone scale (for drawing).
    static func template(tone: Int, at x: Double) -> Double {
        switch tone {
        case 1: return 3
        case 2: return -1 + 5 * x
        case 3: return -2 - 3 * sin(x * .pi) * 0.8
        case 4: return 4 - 8 * x
        default: return 0
        }
    }
}
