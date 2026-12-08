import Foundation

/// Starts the transcriber helper as its own "responsible" process. That makes
/// macOS attribute the helper's web audio to the helper rather than to the
/// main app, so tapping (and muting) it never touches the video you watch.
final class HelperProcess {
    private(set) var pid: pid_t = 0
    private var stdinWrite: FileHandle?
    private var stdoutRead: FileHandle?
    private var pending = Data()

    private typealias DisclaimFn = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
    private static let disclaim: DisclaimFn? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim") else { return nil }
        return unsafeBitCast(sym, to: DisclaimFn.self)
    }()

    /// Launches `executable` with `arguments`; `onLine` receives each stdout line
    /// (on a background queue), `onExit` runs once when the output closes.
    init(executable: String, arguments: [String], onLine: @escaping (Data) -> Void, onExit: @escaping () -> Void) throws {
        let input = Pipe(), output = Pipe()

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, input.fileHandleForReading.fileDescriptor, STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, output.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        _ = Self.disclaim?(&attributes, 1)

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }

        var child: pid_t = 0
        let status = posix_spawn(&child, executable, &actions, &attributes, argv, environ)
        guard status == 0 else {
            throw HelperError("Couldn't start the transcriber (\(String(cString: strerror(status)))).")
        }
        pid = child

        // Close the child's ends in this process.
        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()
        stdinWrite = input.fileHandleForWriting
        stdoutRead = output.fileHandleForReading

        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard let self else { return }
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                onExit()
                return
            }
            self.pending.append(chunk)
            while let newline = self.pending.firstIndex(of: 0x0A) {
                let line = self.pending.subdata(in: self.pending.startIndex..<newline)
                self.pending.removeSubrange(self.pending.startIndex...newline)
                if !line.isEmpty { onLine(line) }
            }
        }
    }

    func terminate() {
        guard pid > 0 else { return }
        try? stdinWrite?.close()
        kill(pid, SIGTERM)
        pid = 0
    }

    deinit { terminate() }
}
