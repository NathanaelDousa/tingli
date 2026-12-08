import Foundation

/// Runs the hidden transcriber for one stretch of a video and reports what it hears.
@MainActor
final class TranscriptionService: ObservableObject {
    enum Phase: Equatable {
        case idle
        case downloadingModel(Double)
        case starting
        case listening
        case finished
        case failed(String)
    }

    /// How much faster than real time the hidden player runs.
    static let speed = 2.0

    @Published private(set) var phase: Phase = .idle
    /// Where this run started, in video seconds.
    @Published private(set) var runStart: Double = 0
    /// How far the run has heard, and how far its subtitles are final.
    @Published private(set) var heardUntil: Double = 0
    @Published private(set) var finalizedUntil: Double = 0

    var onLines: (([TimedLine]) -> Void)?

    private var helper: HelperProcess?
    private var generation = 0

    var isRunning: Bool {
        switch phase {
        case .downloadingModel, .starting, .listening: return true
        default: return false
        }
    }

    /// Subtitles are reliable up to here for the current run. Finalised results
    /// lag behind what has been heard, so without one this stays a few seconds back.
    var frontier: Double {
        if phase == .finished { return .infinity }
        return max(runStart, finalizedUntil, heardUntil - 4)
    }

    func start(media: Media, from: Double) {
        stop()
        generation += 1
        let current = generation
        runStart = from
        heardUntil = from
        finalizedUntil = from
        phase = .starting

        guard let executable = Bundle.main.executablePath else {
            phase = .failed("Can't find the app's own executable.")
            return
        }
        do {
            helper = try HelperProcess(
                executable: executable,
                arguments: media.helperArguments + ["--from", String(format: "%.2f", from),
                                                    "--rate", String(Self.speed)],
                onLine: { [weak self] line in
                    guard let message = try? JSONDecoder().decode(HelperMessage.self, from: line) else { return }
                    Task { @MainActor in
                        guard let self, self.generation == current else { return }
                        self.handle(message)
                    }
                },
                onExit: { [weak self] in
                    Task { @MainActor in
                        guard let self, self.generation == current else { return }
                        if self.isRunning {
                            self.phase = .failed("The transcriber stopped unexpectedly.")
                        }
                        self.helper = nil
                    }
                })
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func stop() {
        generation += 1
        helper?.terminate()
        helper = nil
        if isRunning { phase = .idle }
    }

    private func handle(_ message: HelperMessage) {
        switch message.type {
        case .model:
            phase = .downloadingModel(message.fraction ?? 0)
        case .status:
            if case .downloadingModel = phase { phase = .starting }
        case .progress:
            if phase != .listening { phase = .listening }
            if let heard = message.heard { heardUntil = max(heardUntil, heard) }
            if let finalized = message.finalized { finalizedUntil = max(finalizedUntil, finalized) }
        case .segment:
            if phase != .listening { phase = .listening }
            let lines = LineBuilder.lines(from: message.words ?? [])
            if let last = lines.last { finalizedUntil = max(finalizedUntil, last.end) }
            if !lines.isEmpty { onLines?(lines) }
        case .done:
            phase = .finished
            helper = nil
        case .error:
            phase = .failed(message.text ?? "Transcription failed.")
        }
    }
}
