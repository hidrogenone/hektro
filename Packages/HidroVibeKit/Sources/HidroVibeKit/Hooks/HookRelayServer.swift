import Darwin
import Dispatch
import Foundation

/// Unix-socket server that receives hv-hook frames (4-byte big-endian length + JSON).
///
/// - Every client is read on its own short-lived thread under one absolute deadline for the whole frame, so a
///   silent or trickling client can never delay a real hook (the accept loop never reads from anyone).
/// - Decoded messages reach `onMessage` on one private serial queue, in the order their frames completed.
///   `onMessage` is never called once `stop()` has returned.
/// - `start()` refuses a path another live server answers on; `stop()` removes only the socket file it created.
public final class HookRelayServer: @unchecked Sendable {
    public enum ServerError: Error, Equatable {
        case socket(Int32), pathTooLong, bind(Int32), listen(Int32), alreadyRunning
    }

    /// Time a client gets to deliver its whole frame, measured from accept.
    private static let frameDeadlineNanoseconds: UInt64 = 250_000_000
    private static let maxFrameBytes = 8 << 20
    /// Connections being read at the same time; further ones are dropped (hooks are best-effort).
    private static let maxConnections = 128

    /// One start()..stop() run. The accept thread owns the listening socket and closes it on exit, so the
    /// descriptor number can never be reused while the thread might still accept on it.
    private final class Session: @unchecked Sendable {
        let listenFd: Int32
        let wakeRead: Int32
        let wakeWrite: Int32
        let device: dev_t
        let inode: ino_t
        let finished = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var stopped = false

        init(listenFd: Int32, wakeRead: Int32, wakeWrite: Int32, device: dev_t, inode: ino_t) {
            self.listenFd = listenFd; self.wakeRead = wakeRead; self.wakeWrite = wakeWrite
            self.device = device; self.inode = inode
        }

        var isStopped: Bool { lock.withLock { stopped } }
        func markStopped() { lock.withLock { stopped = true } }
    }

    private let socketPath: String
    private let onMessage: @Sendable (HookMessage) -> Void
    private let onStatus: @Sendable (StatusLineMessage) -> Void
    private let deliveryQueue = DispatchQueue(label: "com.hidrogenone.Hektro.hook-delivery")
    private let deliveryKey = DispatchSpecificKey<Void>()
    private let lock = NSLock()
    private var session: Session?
    private var activeConnections = 0

    public init(socketPath: String, onMessage: @escaping @Sendable (HookMessage) -> Void,
                onStatus: @escaping @Sendable (StatusLineMessage) -> Void = { _ in }) {
        self.socketPath = socketPath
        self.onMessage = onMessage
        self.onStatus = onStatus
        deliveryQueue.setSpecific(key: deliveryKey, value: ())
    }

    public func start() throws {
        if lock.withLock({ session != nil }) { throw ServerError.alreadyRunning }
        guard var address = Self.address(for: socketPath) else { throw ServerError.pathTooLong }
        let directory = (socketPath as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)

        // Liveness probe: a server that answers owns the path. Only a refused connection means a stale file
        // from a crashed run, which is safe to replace.
        switch Self.probe(&address) {
        case .answers: throw ServerError.alreadyRunning
        case .refused: unlink(socketPath)
        case .absent, .other: break
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ServerError.socket(errno) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0 else { let e = errno; close(fd); throw ServerError.bind(e) }
        chmod(socketPath, 0o600)
        var info = stat()
        guard stat(socketPath, &info) == 0 else { let e = errno; close(fd); unlink(socketPath); throw ServerError.bind(e) }
        guard listen(fd, SOMAXCONN) == 0 else { let e = errno; close(fd); unlink(socketPath); throw ServerError.listen(e) }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        var wake: [Int32] = [-1, -1]
        guard pipe(&wake) == 0 else { let e = errno; close(fd); unlink(socketPath); throw ServerError.socket(e) }
        let session = Session(listenFd: fd, wakeRead: wake[0], wakeWrite: wake[1], device: info.st_dev, inode: info.st_ino)
        lock.withLock { self.session = session }
        Thread { [self] in acceptLoop(session) }.start()
    }

    public func stop() {
        let session = lock.withLock { () -> Session? in let current = self.session; self.session = nil; return current }
        guard let session else { return }
        session.markStopped()
        var byte: UInt8 = 1
        _ = write(session.wakeWrite, &byte, 1) // wakes the accept thread, which closes the listening socket
        if session.finished.wait(timeout: .now() + 2) == .success { close(session.wakeWrite) }

        // Let a delivery that is already running finish; queued ones see the stopped flag and are skipped.
        // Skipped when stop() is called from inside onMessage, and bounded in case onMessage waits on us.
        if DispatchQueue.getSpecific(key: deliveryKey) == nil {
            let drained = DispatchSemaphore(value: 0)
            deliveryQueue.async { drained.signal() }
            _ = drained.wait(timeout: .now() + 1)
        }

        // Remove the socket file only if it is still the one we bound (a replacement must survive).
        var info = stat()
        if lstat(socketPath, &info) == 0, info.st_dev == session.device, info.st_ino == session.inode {
            unlink(socketPath)
        }
    }

    // MARK: accept

    private func acceptLoop(_ session: Session) {
        defer {
            close(session.listenFd)
            close(session.wakeRead)
            session.finished.signal()
        }
        while !session.isStopped {
            var fds = [pollfd(fd: session.listenFd, events: Int16(POLLIN), revents: 0),
                       pollfd(fd: session.wakeRead, events: Int16(POLLIN), revents: 0)]
            let ready = poll(&fds, nfds_t(fds.count), -1)
            if session.isStopped || fds[1].revents != 0 { return }
            if ready < 0 {
                if errno == EINTR { continue }
                if backOff(session) { return }
                continue
            }
            guard fds[0].revents & Int16(POLLIN) != 0 else { // POLLERR / POLLNVAL on the listener
                if backOff(session) { return }
                continue
            }
            let client = accept(session.listenFd, nil, nil)
            if client < 0 {
                let code = errno
                if session.isStopped { return }
                if code == EINTR || code == EAGAIN || code == ECONNABORTED { continue }
                // EMFILE, ENFILE, ENOBUFS...: keep serving once descriptors come back instead of giving up.
                if backOff(session) { return }
                continue
            }
            if session.isStopped { close(client); return }
            serve(client, session)
        }
    }

    /// Waits ~50 ms so a persistent accept error cannot spin; true when stop() was requested meanwhile.
    private func backOff(_ session: Session) -> Bool {
        var wake = pollfd(fd: session.wakeRead, events: Int16(POLLIN), revents: 0)
        return poll(&wake, 1, 50) > 0 || session.isStopped
    }

    private func serve(_ client: Int32, _ session: Session) {
        let admitted = lock.withLock { () -> Bool in
            guard activeConnections < Self.maxConnections else { return false }
            activeConnections += 1
            return true
        }
        guard admitted else { close(client); return }
        Thread { [self] in
            handle(client, session)
            lock.withLock { activeConnections -= 1 }
        }.start()
    }

    private func handle(_ client: Int32, _ session: Session) {
        defer { close(client) }
        _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) | O_NONBLOCK)
        let deadline = Self.now() + Self.frameDeadlineNanoseconds
        guard let data = Self.readFrame(client, deadline: deadline), !session.isStopped else { return }
        // A status-line frame carries "kind"; the hook decoder refuses those.
        if let status = StatusLineMessageDecoder.decode(data) {
            deliveryQueue.async { [self] in
                if !session.isStopped { onStatus(status) }
            }
        } else if let message = HookMessageDecoder.decode(data) {
            deliveryQueue.async { [self] in
                if !session.isStopped { onMessage(message) }
            }
        }
    }

    // MARK: framing

    private static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

    private static func readFrame(_ fd: Int32, deadline: UInt64) -> Data? {
        guard let header = readExactly(fd, 4, deadline: deadline) else { return nil }
        let length = header.withUnsafeBytes { UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self)) }
        guard length > 0, length <= maxFrameBytes else { return nil }
        return readExactly(fd, Int(length), deadline: deadline)
    }

    /// Reads exactly `count` bytes or gives up when `deadline` (absolute, uptime nanoseconds) passes,
    /// however slowly the peer trickles them in.
    private static func readExactly(_ fd: Int32, _ count: Int, deadline: UInt64) -> Data? {
        var data = Data()
        data.reserveCapacity(min(count, 1 << 16))
        var chunk = [UInt8](repeating: 0, count: min(count, 1 << 16))
        while data.count < count {
            let current = now()
            if current >= deadline { return nil }
            let milliseconds = Int32(min((deadline - current + 999_999) / 1_000_000, 1_000))
            var ready = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let result = poll(&ready, 1, milliseconds)
            if result == 0 { return nil }
            if result < 0 { if errno == EINTR { continue }; return nil }
            let n = read(fd, &chunk, min(chunk.count, count - data.count))
            if n > 0 {
                data.append(contentsOf: chunk[0..<n])
            } else if n == 0 {
                return nil // peer closed before the frame was complete
            } else if errno != EINTR && errno != EAGAIN {
                return nil
            }
        }
        return data
    }

    // MARK: socket address and liveness

    private static func address(for path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in raw.copyBytes(from: bytes); raw[bytes.count] = 0 }
        return address
    }

    /// The pid of the process serving `socketPath` (LOCAL_PEERPID of a short connection), or nil when
    /// nothing answers. Used to hand a second launch over to the instance that owns the data folder.
    public static func ownerPid(socketPath: String) -> pid_t? {
        guard var address = address(for: socketPath) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { return nil }
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0, pid > 0 else { return nil }
        return pid
    }

    private enum Probe { case answers, refused, absent, other }

    private static func probe(_ address: inout sockaddr_un) -> Probe {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .other }
        defer { close(fd) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if result == 0 { return .answers }
        switch errno {
        case ECONNREFUSED: return .refused
        case ENOENT: return .absent
        default: return .other // e.g. a regular file or no permission: bind() reports it
        }
    }
}
