import Darwin

// hv-hook <agent>             Hook mode. Reads a hook payload on stdin and forwards it to Hektro over a Unix socket.
// hv-hook claude statusline   Status-line mode. Forwards Claude's status-line JSON the same
//                             way, then runs the user's own status line (HIDROVIBE_STATUSLINE_COMMAND) on the same
//                             input; its output is the status line.
// Hook mode contract: prints nothing, always exits 0, and never lives longer than 250 ms.
// A SIGALRM backstop ends the process even if stdin is never closed or the app stops reading;
// the poll() deadlines below are the first line of defence, the alarm is the last.
// Status-line mode keeps those limits for reading and forwarding, then disarms the alarm and execs the user's
// command, so Claude's own status-line timeout applies to it exactly as before.

let budgetNanoseconds: UInt64 = 250_000_000

func exitOnAlarm(_ signal: Int32) { _exit(0) }
signal(SIGALRM, exitOnAlarm)
var backstop = itimerval(it_interval: timeval(tv_sec: 0, tv_usec: 0), it_value: timeval(tv_sec: 0, tv_usec: 250_000))
_ = setitimer(ITIMER_REAL, &backstop, nil)
let deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + budgetNanoseconds

func environment(_ name: String) -> String? {
    guard let value = getenv(name) else { return nil }
    return String(cString: value)
}

func isSafe(_ value: String, _ allowed: (UInt8) -> Bool) -> Bool {
    !value.isEmpty && value.utf8.count <= 64 && value.utf8.allSatisfy(allowed)
}

func isWhitespace(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 }

func millisecondsLeft(until deadline: UInt64) -> Int32 {
    let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    return now >= deadline ? 0 : Int32(truncatingIfNeeded: (deadline - now + 999_999) / 1_000_000)
}

/// Writes every byte or gives up when the deadline passes (a single write() can be cut short).
func sendAll(_ fd: Int32, _ bytes: [UInt8], deadline: UInt64) -> Bool {
    var offset = 0
    while offset < bytes.count {
        let written = bytes[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        if written > 0 {
            offset += written
        } else if written < 0 && errno == EINTR {
            continue
        } else if written < 0 && errno == EAGAIN && millisecondsLeft(until: deadline) > 0 {
            continue // send timeout: the reader is slow, not gone
        } else {
            return false
        }
    }
    return true
}

/// One frame to the relay: 4-byte big-endian length + `{"v":1,"consoleId":…,"agent":…[,"kind":…],"payload":…}`.
/// Any failure is silent: the hook (or the status line) must never depend on Hektro.
func forward(_ input: [UInt8], consoleId: String, socketPath: String, agent: String, kind: String?, sendDeadline: UInt64) {
    var payload = input
    while let last = payload.last, isWhitespace(last) { payload.removeLast() }
    let start = payload.firstIndex { !isWhitespace($0) }
    let body: [UInt8]
    if let start, payload[start] == UInt8(ascii: "{") {
        body = Array(payload[start...])
    } else {
        body = Array("null".utf8)
    }
    let kindField = kind.map { "\"kind\":\"\($0)\"," } ?? ""
    let envelope = Array("{\"v\":1,\"consoleId\":\"\(consoleId)\",\"agent\":\"\(agent)\",\(kindField)\"payload\":".utf8)
        + body + [UInt8(ascii: "}")]

    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return }
    defer { close(fd) }
    var timeout = timeval(tv_sec: 0, tv_usec: 50_000)
    _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var noSigpipe: Int32 = 1
    _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigpipe, socklen_t(MemoryLayout<Int32>.size))

    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = Array(socketPath.utf8)
    guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return }
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
        raw.copyBytes(from: pathBytes)
        raw[pathBytes.count] = 0
    }
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard connected == 0 else { return }
    let length = UInt32(envelope.count).bigEndian
    let frame = withUnsafeBytes(of: length) { Array($0) } + envelope
    _ = sendAll(fd, frame, deadline: sendDeadline)
}

/// Status-line mode, last step: the user's command on the same stdin bytes, via an unlinked temp file (a pipe could
/// fill up). No command, or anything failing on the way: exit 0 with no output — an empty status line.
func runOwnerStatusLine(_ input: [UInt8]) -> Never {
    guard let command = environment("HIDROVIBE_STATUSLINE_COMMAND"), !command.isEmpty else { exit(0) }
    // The command inherits this environment: if it calls hv-hook again (directly or through a wrapper script), the
    // nested run must find no command, or it would re-run the user's line forever.
    unsetenv("HIDROVIBE_STATUSLINE_COMMAND")
    // An armed ITIMER_REAL survives execve, and the default SIGALRM action would kill the user's command.
    var off = itimerval()
    _ = setitimer(ITIMER_REAL, &off, nil)
    signal(SIGALRM, SIG_DFL)
    var template = Array("/tmp/hv-status-XXXXXX".utf8CString)
    let fd = template.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
    guard fd >= 0 else { exit(0) }
    _ = template.withUnsafeBufferPointer { unlink($0.baseAddress!) }
    var offset = 0
    while offset < input.count {
        let written = input[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        if written > 0 {
            offset += written
        } else if written < 0 && errno == EINTR {
            continue
        } else {
            exit(0)
        }
    }
    guard lseek(fd, 0, SEEK_SET) == 0, dup2(fd, 0) == 0 else { exit(0) }
    close(fd)
    let argv: [UnsafeMutablePointer<CChar>?] = ["sh", "-c", command].map { strdup($0) } + [nil]
    execv("/bin/sh", argv)
    exit(0)
}

let agent = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ""
let statusLineMode = CommandLine.arguments.count > 2 && CommandLine.arguments[2] == "statusline"
let consoleId = environment("HIDROVIBE_CONSOLE_ID")
let socketPath = environment("HIDROVIBE_SOCKET")
let canForward = consoleId.map { id in isSafe(id) { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 70) || ($0 >= 97 && $0 <= 102) || $0 == 45 } } == true
    && socketPath != nil
    && isSafe(agent, { $0 >= 97 && $0 <= 122 })
// Hook mode without a relay: nothing to do. Status-line mode still has to show the user's line.
if !canForward && !statusLineMode { exit(0) }

// Read stdin until EOF or the deadline (4 MiB cap; larger payloads are dropped, not truncated).
var payload: [UInt8] = []
var chunk = [UInt8](repeating: 0, count: 65_536)
let cap = 4 << 20
var stdinStayedOpen = false
while payload.count <= cap {
    var ready = pollfd(fd: 0, events: Int16(POLLIN), revents: 0)
    let result = poll(&ready, 1, millisecondsLeft(until: deadline))
    if result == 0 { stdinStayedOpen = true; break } // stdin stayed open and silent
    if result < 0 && errno == EINTR { continue }
    let count = read(0, &chunk, chunk.count)
    if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
    if count <= 0 { break }
    payload.append(contentsOf: chunk[0..<count])
}
if payload.count > cap { exit(0) }
// Stdin open and silent at the deadline: dropped in both modes; in status-line mode that is an empty line.
if stdinStayedOpen { exit(0) }

if canForward, let consoleId, let socketPath {
    // Status-line mode bounds forwarding to its own 50 ms so it cannot eat the budget before the exec.
    let sendDeadline = statusLineMode ? min(deadline, clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 50_000_000) : deadline
    forward(payload, consoleId: consoleId, socketPath: socketPath, agent: agent, kind: statusLineMode ? "status" : nil,
            sendDeadline: sendDeadline)
}
if statusLineMode { runOwnerStatusLine(payload) }
exit(0)
