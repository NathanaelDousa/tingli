import Foundation
import AVFoundation

/// Development tool: `Tingli --transcribe-test <link or file> [from] [rate]`
/// launches the hidden transcriber and prints what it reports.
enum TranscribeTest {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--transcribe-test"), i + 1 < args.count else { return }
        let rest = Array(args[(i + 1)...])
        let from = rest.count > 1 ? rest[1] : "0"
        let rate = rest.count > 2 ? rest[2] : "2"
        let done = DispatchSemaphore(value: 0)
        do {
            let helper = try HelperProcess(
                executable: Bundle.main.executablePath ?? args[0],
                arguments: (Media.parse(rest[0])?.helperArguments ?? ["--transcribe", rest[0]])
                    + ["--from", from, "--rate", rate],
                onLine: { print(String(decoding: $0, as: UTF8.self)); fflush(stdout) },
                onExit: { done.signal() })
            print("helper pid \(helper.pid)")
            done.wait()
        } catch {
            print("error: \(error.localizedDescription)")
        }
        exit(0)
    }
}

/// Development tool: `Tingli --tone-test <audio file> <chinese line>` scores
/// a recording of the line the way the shadowing screen does.
enum ToneTest {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--tone-test"), i + 2 < args.count else { return }
        let url = URL(fileURLWithPath: args[i + 1])
        guard let file = try? AVAudioFile(forReading: url),
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: VoiceRecorder.sampleRate, channels: 1, interleaved: false),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: input)) != nil,
              let converter = AVAudioConverter(from: file.processingFormat, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(file.length) * VoiceRecorder.sampleRate / file.processingFormat.sampleRate) + 100)
        else { print("can't read audio"); exit(1) }
        var fed = false
        converter.convert(to: output, error: nil) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true; status.pointee = .haveData; return input
        }
        let samples = Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
        let duration = Double(samples.count) / VoiceRecorder.sampleRate
        let cue = Cue(start: 0, end: duration, text: args[i + 2], providedTranslation: nil)
        let line = StudyLine(id: 0, start: 0, end: duration, text: cue.text, tokens: ChineseText.tokens(for: cue))
        let result = ToneCoach.assess(samples: samples, line: line)
        for s in result {
            print("\(s.hanzi) \(s.pinyin) tone \(s.tone): \(s.contour.map { String(format: "%.1f", $0) }.joined(separator: " "))")
        }
        exit(0)
    }
}
