import Foundation

/// The PATH a Terminal window would have. GUI apps start with launchd's minimal PATH, and
/// `zsh -l -c` skips ~/.zshrc, where the user adds ~/.local/bin (claude). So an interactive
/// login shell is asked once, with markers around the value so rc-file noise is ignored.
public enum ShellEnvironment {
    public static let fallbackDirectories = ["~/.local/bin", "/opt/homebrew/bin", "/usr/local/bin",
                                             "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    static let startMarker = "__HV_PATH__"
    static let endMarker = "__HV_END__"

    public static func parseMarkedPath(_ output: String) -> String? {
        guard let start = output.range(of: startMarker, options: .backwards),
              let end = output.range(of: endMarker, range: start.upperBound..<output.endIndex) else { return nil }
        let value = String(output[start.upperBound..<end.lowerBound])
        return value.isEmpty ? nil : value
    }

    /// Runs `shell -l -i -c 'printf …$PATH…'` and returns the PATH, or nil on failure/timeout.
    ///
    /// The output is read incrementally and reading stops at the end marker. Waiting for EOF would
    /// be wrong: a `.zshrc` that starts a background job (`sleep 30 &`, an update check) hands that
    /// job the shell's stdout, so EOF only comes when the job ends. The shell is always terminated
    /// afterwards and the read end is closed, so nothing stays blocked on the pipe.
    public static func loginPath(shell: String = "/bin/zsh", environment: [String: String],
                                 timeout: TimeInterval = 5) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-l", "-i", "-c", "printf '\(startMarker)%s\(endMarker)' \"$PATH\""]
        process.environment = AgentLauncher.scrubbed(environment)
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        do { try process.run() } catch { return nil }

        let reader = output.fileHandleForReading
        let descriptor = reader.fileDescriptor
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 { break }
            var pollDescriptor = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pollDescriptor, 1, Int32(min(remaining * 1000, 1000).rounded(.up)))
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 { continue }
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                break
            }
            if count == 0 { break } // EOF: every writer is gone
            data.append(contentsOf: buffer[0..<count])
            // Lossy decoding on purpose: rc-file noise may be invalid UTF-8, the marker is ASCII.
            if String(decoding: data, as: UTF8.self).contains(endMarker) { break }
        }
        if process.isRunning { process.terminate() }
        try? reader.close()
        return parseMarkedPath(String(decoding: data, as: UTF8.self))
    }

    /// The user's zsh (`$SHELL`), else /bin/zsh: the shell `searchPath` and the wizard's check both ask.
    public static func loginShell(environment: [String: String]) -> String {
        environment["SHELL"].flatMap { $0.hasSuffix("zsh") ? $0 : nil } ?? "/bin/zsh"
    }

    /// Login-shell PATH, else the app's PATH plus the usual install folders.
    public static func searchPath(environment: [String: String] = ProcessInfo.processInfo.environment,
                                  shell: String? = nil) -> String {
        let shell = shell ?? loginShell(environment: environment)
        if let path = loginPath(shell: shell, environment: environment) { return path }
        return fallbackPath(environment: environment)
    }

    /// The app's PATH plus the usual install folders: what `searchPath` falls back to when the login
    /// shell does not answer. Does not start a shell.
    public static func fallbackPath(environment: [String: String]) -> String {
        let home = environment["HOME"] ?? NSHomeDirectory()
        let extra = fallbackDirectories.map { $0.replacingOccurrences(of: "~", with: home) }
        let base = environment["PATH"].map { [$0] } ?? []
        return (base + extra).joined(separator: ":")
    }
}
