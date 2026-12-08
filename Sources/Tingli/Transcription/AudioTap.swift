import AVFAudio
import CoreAudio
import Foundation

/// Which process macOS holds responsible for another one. WebKit plays a page's
/// audio from its own helper processes, and those are attributed to the app
/// that owns the web view, so this is how we find "our" audio.
enum ProcessResponsibility {
    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private static let responsibleFn: ResponsibleFn? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(sym, to: ResponsibleFn.self)
    }()

    static func responsiblePID(for pid: pid_t) -> pid_t {
        responsibleFn?(pid) ?? -1
    }
}

/// Core Audio process objects (audio clients) that belong to this process.
enum AudioProcesses {
    static func owned(by owner: pid_t = getpid()) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }

        return ids.filter { id in
            var pidAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            guard AudioObjectGetPropertyData(id, &pidAddress, 0, nil, &pidSize, &pid) == noErr else { return false }
            return pid == owner || ProcessResponsibility.responsiblePID(for: pid) == owner
        }
    }
}

enum AudioTapError: LocalizedError {
    case failed(String, OSStatus)
    var errorDescription: String? {
        switch self {
        case let .failed(step, status): return "\(step) failed (\(status))"
        }
    }
}

/// Captures (and silences) the audio of a set of processes with a Core Audio
/// process tap. Buffers arrive on a real-time queue in the tap's own format.
final class ProcessAudioTap {
    let format: AVAudioFormat
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "tingli.audiotap", qos: .userInteractive)

    init(processes: [AudioObjectID], muted: Bool, onBuffer: @escaping (AVAudioPCMBuffer) -> Void) throws {
        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = muted ? .muted : .unmuted

        var tap = AudioObjectID(kAudioObjectUnknown)
        var status = AudioHardwareCreateProcessTap(description, &tap)
        guard status == noErr else { throw AudioTapError.failed("Creating the audio tap", status) }
        tapID = tap

        // The tap's stream format.
        var formatAddress = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var asbd = AudioStreamBasicDescription()
        var asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        status = AudioObjectGetPropertyData(tap, &formatAddress, 0, nil, &asbdSize, &asbd)
        guard status == noErr, let format = AVAudioFormat(streamDescription: &asbd) else {
            AudioHardwareDestroyProcessTap(tap)
            throw AudioTapError.failed("Reading the tap format", status)
        }
        self.format = format

        // A private aggregate device that contains only the tap.
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Tingli Listener",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        var aggregateDevice = AudioObjectID(kAudioObjectUnknown)
        status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateDevice)
        guard status == noErr else {
            AudioHardwareDestroyProcessTap(tap)
            throw AudioTapError.failed("Creating the listening device", status)
        }
        aggregateID = aggregateDevice

        let tapFormat = format
        status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateDevice, queue) { _, inputData, _, _, _ in
            guard let buffer = AVAudioPCMBuffer(pcmFormat: tapFormat, bufferListNoCopy: inputData, deallocator: nil),
                  buffer.frameLength > 0 else { return }
            onBuffer(buffer)
        }
        guard status == noErr else {
            stop()
            throw AudioTapError.failed("Opening the audio stream", status)
        }
        status = AudioDeviceStart(aggregateDevice, procID)
        guard status == noErr else {
            stop()
            throw AudioTapError.failed("Starting the audio stream", status)
        }
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        procID = nil
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    deinit { stop() }
}
