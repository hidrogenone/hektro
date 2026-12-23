import Foundation

/// A resume failed only when BOTH hold inside the window after a resume/fork launch: the process
/// exits with an ordinary error code (1...126: not Ctrl+C 130, not a missing binary 127, not a signal
/// 128+n) and, for Claude, its output said "No conversation found with session ID: <the resumed id>".
/// Text alone never counts: a resumed transcript can quote the phrase, about this or another session.
public final class ResumeFailureDetector: @unchecked Sendable {
    /// The conversation this launch resumes (for a fork, the one it copies); nil when nothing is resumed.
    public let sessionId: String?
    private let lock = NSLock()
    private var active: Bool
    /// The last raw bytes seen. Normalised as a whole on every chunk, so an escape sequence or a UTF-8
    /// character split across two reads still parses.
    private var tail: [UInt8] = []
    private var sawPhrase = false
    private let deadline: Date
    /// The phrase followed by this launch's own id.
    private let needle: String?
    static let phrase = "No conversation found with session ID:"

    public init(active: Bool, sessionId: String?, window: TimeInterval = 8, now: Date = Date()) {
        self.active = active
        self.sessionId = sessionId
        needle = sessionId.map { "\(Self.phrase) \($0)" }
        deadline = now.addingTimeInterval(window)
    }

    public func observe(_ bytes: ArraySlice<UInt8>, now: Date = Date()) {
        lock.withLock {
            guard active, !sawPhrase, let needle, now < deadline else { return }
            tail.append(contentsOf: bytes)
            if tail.count > 4096 { tail.removeFirst(tail.count - 4096) }
            if Self.normalised(String(decoding: tail, as: UTF8.self)).contains(needle) { sawPhrase = true }
        }
    }

    /// True at most once.
    public func isResumeFailure(agent: AgentKind, exitCode: Int32, now: Date = Date()) -> Bool {
        lock.withLock {
            guard active, now < deadline, (1...126).contains(exitCode) else { return false }
            let failed: Bool
            switch agent {
            case .claude: failed = sawPhrase
            case .codex: failed = true
            case .zsh: failed = false
            }
            if failed { active = false }
            return failed
        }
    }

    public func disarm() {
        lock.withLock { active = false }
    }

    /// The output as plain words: CHA (ESC [ <n> G) becomes a space, because Claude places the words of a
    /// narrow line with it instead of spaces; every other CSI, OSC (ESC ] … BEL/ST), charset designation
    /// (ESC ( B …) and two-byte ESC sequence is removed; then each run of spaces, CR and LF becomes one
    /// space, because a card under ~76 columns breaks the line (CR CR LF) before the session id.
    static func normalised(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        func appendSpace() { if out.last != " " { out.append(" ") } }
        var iterator = text.unicodeScalars.makeIterator()
        while let scalar = iterator.next() {
            switch scalar {
            case " ", "\r", "\n":
                appendSpace()
            case "\u{1b}":
                guard let kind = iterator.next() else { return String(out) }
                switch kind {
                case "[":
                    var final: Unicode.Scalar?
                    while let next = iterator.next() {
                        if (0x40...0x7E).contains(next.value) { final = next; break }
                    }
                    if final == "G" { appendSpace() }
                case "]":
                    var previous: Unicode.Scalar = " "
                    while let next = iterator.next() {
                        if next == "\u{7}" || (previous == "\u{1b}" && next == "\\") { break }
                        previous = next
                    }
                case "(", ")", "*", "+":
                    _ = iterator.next()
                default:
                    break
                }
            default:
                out.append(scalar)
            }
        }
        return String(out)
    }
}
