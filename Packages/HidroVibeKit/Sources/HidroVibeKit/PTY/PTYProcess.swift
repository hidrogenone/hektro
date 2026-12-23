import Darwin
import Foundation

public enum PTYError: Error, Equatable {
    case forkFailed(Int32)
}

/// NULL-terminated C string array that stays valid until deinit.
private final class CStringArray {
    let pointer: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>
    private let count: Int

    init(_ strings: [String]) {
        count = strings.count
        pointer = .allocate(capacity: strings.count + 1)
        for (index, value) in strings.enumerated() { pointer[index] = strdup(value) }
        pointer[strings.count] = nil
    }

    deinit {
        for index in 0..<count { free(pointer[index]) }
        pointer.deallocate()
    }
}

/// Owns one child process attached to a pseudo-terminal.
///
/// SwiftTerm's LocalProcess is not used: it leaks descriptors into children and can hang on
/// exit. This class keeps the child's lifetime explicit.
///
/// Threading: `lock` guards `masterFd` and `reaped`. Every syscall on the master descriptor and
/// every signal to the child happens while holding it, so neither a recycled descriptor number
/// nor a recycled pid can be hit after the process is gone. The lock is only ever held across
/// non-blocking calls: a blocking wait under it would freeze every caller (the main thread
/// included). The master is closed only by the read source's cancel handler (libdispatch: never
/// close a source's fd before it ran).
public final class PTYProcess: PTYHandle, @unchecked Sendable {
    /// Chunks read per read-source event. The source is level-triggered and fires again, so a
    /// flooding child cannot keep the read queue busy forever.
    private static let readsPerEvent = 16
    private static let chunkSize = 65_536

    public let pid: pid_t
    private let readQueue = DispatchQueue(label: "hidrovibe.pty.read")
    private let writeQueue = DispatchQueue(label: "hidrovibe.pty.write")
    /// Own queue for the SIGTERM/SIGKILL stages: they must not wait behind a busy readQueue.
    private let escalationQueue = DispatchQueue(label: "hidrovibe.pty.escalation")
    private let lock = NSLock()
    private var masterFd: Int32?      // guarded by lock; nil once the process finished
    private var reaped = false        // guarded by lock; true once waitpid collected the child
    private var readSource: DispatchSourceRead?  // readQueue only (and startIO before resume)
    private var readBuffer = [UInt8](repeating: 0, count: PTYProcess.chunkSize)  // readQueue only
    private var reachedEOF = false    // readQueue only
    private var sourceSuspended = false  // readQueue only
    private let onOutput: @Sendable (ArraySlice<UInt8>) -> Void
    private let onExit: @Sendable (Int32) -> Void

    private init(pid: pid_t, masterFd: Int32,
                 onOutput: @escaping @Sendable (ArraySlice<UInt8>) -> Void,
                 onExit: @escaping @Sendable (Int32) -> Void) {
        self.pid = pid
        self.masterFd = masterFd
        self.onOutput = onOutput
        self.onExit = onExit
    }

    public var isRunning: Bool { lock.withLock { masterFd != nil } }

    public static func spawn(_ spec: LaunchSpec, size: PTYSize,
                             onOutput: @escaping @Sendable (ArraySlice<UInt8>) -> Void,
                             onExit: @escaping @Sendable (Int32) -> Void) throws -> PTYProcess {
        // Everything the child needs is prepared before fork: after fork the child may only
        // make async-signal-safe calls until execve.
        let argv = CStringArray([spec.executable] + spec.arguments)
        let envp = CStringArray(spec.environment.map { "\($0.key)=\($0.value)" }.sorted())
        let argvPointer = argv.pointer
        let envpPointer = envp.pointer
        let path = strdup(spec.executable)
        let cwd = strdup(spec.cwd)
        defer { free(path); free(cwd) }

        var window = winsize(ws_row: size.rows, ws_col: size.cols, ws_xpixel: 0, ws_ypixel: 0)
        var defaultAction = sigaction()
        defaultAction.__sigaction_u.__sa_handler = SIG_DFL
        sigemptyset(&defaultAction.sa_mask)
        defaultAction.sa_flags = 0
        var emptyMask = sigset_t()
        sigemptyset(&emptyMask)
        let maxFd = getdtablesize()

        var master: Int32 = -1
        let pid = forkpty(&master, nil, nil, &window)
        if pid < 0 { throw PTYError.forkFailed(errno) }
        if pid == 0 {
            var signal: Int32 = 1
            while signal < NSIG {
                if signal != SIGKILL && signal != SIGSTOP { _ = sigaction(signal, &defaultAction, nil) }
                signal += 1
            }
            _ = sigprocmask(SIG_SETMASK, &emptyMask, nil)
            // 126 = could not start (bad working directory); 127 = executable not found.
            // Running the agent in the app's own cwd instead would be worse than not running it.
            if chdir(cwd) != 0 { _exit(126) }
            var fd: Int32 = 3
            while fd < maxFd { _ = close(fd); fd += 1 }
            _ = execve(path, argvPointer, envpPointer)
            _exit(127)
        }

        // Other subprocesses of the app must never inherit the master; reads must never block.
        _ = fcntl(master, F_SETFD, fcntl(master, F_GETFD) | FD_CLOEXEC)
        _ = fcntl(master, F_SETFL, fcntl(master, F_GETFL) | O_NONBLOCK)

        let process = PTYProcess(pid: pid, masterFd: master, onOutput: onOutput, onExit: onExit)
        process.startIO(master: master)
        withExtendedLifetime(argv) {}
        withExtendedLifetime(envp) {}
        return process
    }

    private func startIO(master: Int32) {
        let source = DispatchSource.makeReadSource(fileDescriptor: master, queue: readQueue)
        source.setEventHandler { [self] in drain(maxReads: Self.readsPerEvent) }
        // The one and only place the master is closed.
        source.setCancelHandler { close(master) }
        readSource = source
        source.resume()

        // A blocking wait on its own thread: no race with an already-exited child. The child is
        // first waited for WITHOUT reaping it, then reaped while holding the lock, so a signal
        // sent under the lock can never reach a recycled pid.
        let pid = self.pid
        Thread { [self] in
            let status: Int32
            if waitUntilExited() {
                status = reapExitedChild()
            } else {
                // waitid unavailable or the child is not ours: plain blocking waitpid. Without
                // WUNTRACED it does not return for a stopped child (checked on macOS 27).
                var plain: Int32 = 0
                while waitpid(pid, &plain, 0) < 0 && errno == EINTR {}
                lock.withLock { reaped = true }
                status = plain
            }
            readQueue.async { self.finish(status: status) }
        }.start()
    }

    /// Blocks until the child has really exited or was killed, WITHOUT reaping it (it stays a
    /// zombie, so its pid cannot be recycled yet). Returns false if waitid cannot be used.
    /// Waiter thread only; never holds the lock.
    ///
    /// macOS quirk (seen on macOS 27): `waitid(WEXITED | WNOWAIT)` also returns for a child that
    /// was only SIGSTOPped (`si_code == CLD_STOPPED`), and keeps returning it on every call until
    /// the stop is consumed. A stop is not an exit: the report is consumed with a non-blocking
    /// WSTOPPED wait (which never reaps an exited child) and the wait starts over. Taking the stop
    /// for an exit used to block this thread in waitpid under the lock, which deadlocked the
    /// SIGCONT of Resume.
    private func waitUntilExited() -> Bool {
        while true {
            var info = siginfo_t()
            if waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) != 0 {
                if errno == EINTR { continue }
                return false
            }
            switch info.si_code {
            case CLD_EXITED, CLD_KILLED, CLD_DUMPED:
                return true
            default:
                var consumed = siginfo_t()
                let result = waitid(P_PID, id_t(pid), &consumed, WSTOPPED | WCONTINUED | WNOHANG)
                // Nothing was consumed (the child was continued meanwhile, or the report is of a
                // kind this call cannot consume): pause briefly so this loop can never spin.
                if result != 0 || consumed.si_pid == 0 { usleep(20_000) }
            }
        }
    }

    /// Reaps the child that waitUntilExited saw exit, while holding the lock, so a signal sent
    /// under the lock can never reach a recycled pid. WNOHANG: the lock is never held across a
    /// blocking call, so signalChild/resize/read/write can always get it.
    private func reapExitedChild() -> Int32 {
        var status: Int32 = 0
        while true {
            let collected = lock.withLock { () -> Bool in
                var result: pid_t
                repeat { result = waitpid(pid, &status, WNOHANG) } while result < 0 && errno == EINTR
                if result == 0 { return false }  // not collectable yet
                reaped = true                    // collected (or ECHILD): the pid is no longer ours
                return true
            }
            if collected { return status }
            usleep(1_000)
        }
    }

    /// One read(2) on the master, under the lock so the descriptor cannot be closed meanwhile.
    /// Runs on readQueue only. `count < 0` with `EBADF` means the master is already gone.
    private func readChunk() -> (count: Int, error: Int32) {
        lock.withLock {
            guard let fd = masterFd else { return (-1, EBADF) }
            let count = readBuffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            return (count, count < 0 ? errno : 0)
        }
    }

    /// Reads available output. With `maxReads` it returns after that many chunks (the source
    /// fires again if more is pending); with nil it reads until nothing is left. readQueue only.
    private func drain(maxReads: Int?) {
        var reads = 0
        while !reachedEOF, maxReads.map({ reads < $0 }) ?? true {
            let (count, error) = readChunk()
            if count > 0 {
                reads += 1
                onOutput(Array(readBuffer.prefix(count))[...])
                continue
            }
            if count < 0 && error == EINTR { continue }
            if count < 0 && error == EAGAIN { return }
            // 0 or EIO: the slave side is closed (child gone). Stop watching, but keep the master
            // open until the child is reaped: closing it earlier would hang up a child that has
            // merely closed its terminal. A suspended source cannot spin on the EOF.
            reachedEOF = true
            if !sourceSuspended { readSource?.suspend(); sourceSuspended = true }
            return
        }
    }

    /// Runs on readQueue after waitpid returned.
    private func finish(status: Int32) {
        drain(maxReads: nil)
        let source = readSource
        readSource = nil
        lock.withLock { masterFd = nil }  // from here no syscall can touch the descriptor
        source?.cancel()                  // its cancel handler closes the master
        if sourceSuspended { source?.resume(); sourceSuspended = false }  // a cancelled source must not stay suspended
        let signal = status & 0x7f
        let code: Int32 = signal == 0 ? (status >> 8) & 0xff : 128 + signal
        onExit(code)
    }

    public func write(_ bytes: [UInt8]) {
        writeQueue.async { [self] in
            var offset = 0
            var retries = 0
            while offset < bytes.count {
                // The lock is held for one non-blocking write(2) only, never across the sleep.
                let (written, error) = lock.withLock { () -> (Int, Int32) in
                    guard let fd = masterFd else { return (-1, EBADF) }
                    let count = bytes[offset...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
                    return (count, count < 0 ? errno : 0)
                }
                if written > 0 { offset += written; retries = 0; continue }
                if written < 0 && (error == EAGAIN || error == EINTR) && retries < 2_000 {
                    retries += 1
                    usleep(1_000)
                    continue
                }
                return
            }
        }
    }

    public func resize(_ size: PTYSize) {
        var window = winsize(ws_row: size.rows, ws_col: size.cols, ws_xpixel: 0, ws_ypixel: 0)
        lock.withLock {
            if let fd = masterFd { _ = ioctl(fd, TIOCSWINSZ, &window) }
        }
    }

    /// Sends `signal` to the child's process group and to the child itself, unless the child
    /// was already reaped (its pid could belong to someone else by now).
    private func signalChild(_ signal: Int32) {
        lock.withLock {
            guard !reaped else { return }
            _ = kill(-pid, signal)
            _ = kill(pid, signal)
        }
    }

    /// Immediate SIGKILL to the process group (used on app quit for survivors of terminate()).
    public func kill9() {
        signalChild(SIGKILL)
    }

    public func sendSignal(_ signal: Int32) {
        signalChild(signal)
    }

    /// SIGHUP now, SIGTERM after 2 s, SIGKILL after 5 s — to the whole process group.
    public func terminate() {
        guard isRunning else { return }
        signalChild(SIGHUP)
        escalationQueue.asyncAfter(deadline: .now() + 2) { [self] in signalChild(SIGTERM) }
        escalationQueue.asyncAfter(deadline: .now() + 5) { [self] in signalChild(SIGKILL) }
    }
}
