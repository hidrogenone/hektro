import Darwin
import Foundation

/// Starts practice consoles: no process, no network, no token. The launch spec
/// is read only to tell the agent apart and to see a resume; nothing in it is ever executed.
public final class ScriptedPTYSpawner: PTYSpawning, @unchecked Sendable {
    private let lock = NSLock()
    private var handles: [UUID: ScriptedPTYHandle] = [:] // guarded by lock
    private var specs: [LaunchSpec] = []                 // guarded by lock
    private let timing: PracticeTiming

    public init(timing: PracticeTiming = .normal) { self.timing = timing }

    /// Every spec this spawner was asked to start (tests and the by-effect checks read it).
    public var spawnedSpecs: [LaunchSpec] { lock.withLock { specs } }

    public func spawn(_ spec: LaunchSpec, size: PTYSize, onOutput: @escaping @Sendable (ArraySlice<UInt8>) -> Void,
                      onExit: @escaping @Sendable (Int32) -> Void) throws -> any PTYHandle {
        let agent = Self.agent(of: spec)
        let handle = ScriptedPTYHandle(agent: agent, resumed: Self.isResume(spec, agent: agent), timing: timing,
                                       onOutput: onOutput, onExit: onExit)
        let id = spec.environment["HIDROVIBE_CONSOLE_ID"].flatMap(UUID.init(uuidString:))
        lock.withLock {
            specs.append(spec)
            if let id { handles[id] = handle }
        }
        handle.start()
        return handle
    }

    /// The running handle of a practice console, for the "answer a request" exercise.
    public func handle(for consoleId: UUID) -> ScriptedPTYHandle? {
        let handle = lock.withLock { handles[consoleId] }
        return handle?.isRunning == true ? handle : nil
    }

    static func agent(of spec: LaunchSpec) -> AgentKind {
        switch (spec.executable as NSString).lastPathComponent {
        case "practice-claude": .claude
        case "practice-codex": .codex
        default: .zsh
        }
    }

    static func isResume(_ spec: LaunchSpec, agent: AgentKind) -> Bool {
        switch agent {
        case .claude: spec.arguments.contains("--resume")
        case .codex: spec.arguments.first == "resume"
        case .zsh: false
        }
    }
}

/// One pretend console. Input is echoed like a terminal's line discipline; Return plays the reply.
/// All script state lives on `queue`; running/pause state is shared behind `lock`.
public final class ScriptedPTYHandle: PTYHandle, @unchecked Sendable {
    /// No process has this pid. Never 0, 1 or negative: `kill(0, …)` signals Hektro's own process
    /// group, `kill(-1, …)` every process of the user, `kill(1, …)` launchd. Only `PTYProcess` ever
    /// calls `kill`, on its own pid; `ConsoleController` only compares this one.
    public static let sentinelPid: pid_t = .max

    public let pid: pid_t = ScriptedPTYHandle.sentinelPid
    public let agent: AgentKind
    private let resumed: Bool
    private let timing: PracticeTiming
    private let onOutput: @Sendable (ArraySlice<UInt8>) -> Void
    private let onExit: @Sendable (Int32) -> Void
    private let queue = DispatchQueue(label: "com.hidrogenone.Hektro.practice-console")
    private let lock = NSLock()
    private var running = true // guarded by lock
    private var paused = false // guarded by lock; balances queue suspension exactly once

    private enum Escape { case none, start, parameters }
    private var line: [UInt8] = []      // queue only
    private var escape = Escape.none     // queue only
    private var busy = false             // queue only: a reply is playing; typing is dropped, as mid-turn
    private var awaitingApproval = false // queue only
    private var pendingRequest = false   // queue only: asked while busy; asked when the reply ends

    init(agent: AgentKind, resumed: Bool, timing: PracticeTiming, onOutput: @escaping @Sendable (ArraySlice<UInt8>) -> Void,
         onExit: @escaping @Sendable (Int32) -> Void) {
        self.agent = agent; self.resumed = resumed; self.timing = timing; self.onOutput = onOutput; self.onExit = onExit
    }

    public var isRunning: Bool { lock.withLock { running } }

    func start() {
        queue.async { self.emit(PracticeScript.opening(for: self.agent, resumed: self.resumed)) }
    }

    public func write(_ bytes: [UInt8]) {
        queue.async { for byte in bytes { self.receive(byte) } }
    }

    public func resize(_ size: PTYSize) {}

    public func sendSignal(_ signal: Int32) {
        switch signal {
        case SIGSTOP, SIGCONT:
            lock.withLock {
                guard running else { return }
                if signal == SIGSTOP, !paused {
                    queue.suspend()
                    paused = true
                } else if signal == SIGCONT, paused {
                    paused = false
                    queue.resume()
                }
            }
        case SIGHUP, SIGTERM, SIGKILL:
            stop(code: 128 + signal)
        default:
            break
        }
    }

    /// 128 + SIGHUP, the code a real console reports after a hang-up.
    public func terminate() { stop(code: 129) }

    /// 128 + SIGKILL.
    public func kill9() { stop(code: 137) }

    /// Codex asks to edit README.md (exercise 4). Only on a Codex console; waits for a playing reply.
    public func requestApproval() {
        queue.async {
            guard self.agent == .codex, !self.awaitingApproval else { return }
            if self.busy { self.pendingRequest = true; return }
            self.ask()
        }
    }

    private func ask() {
        awaitingApproval = true
        busy = true
        run(PracticeScript.approvalRequest[...])
    }

    private func stop(code: Int32) {
        let wasRunning = lock.withLock { () -> Bool in
            guard running else { return false }
            running = false
            // A stopped process must still deliver its exit callback. Queued input is discarded
            // by receive's running guard after resuming this simulated process.
            if paused {
                paused = false
                queue.resume()
            }
            return true
        }
        guard wasRunning else { return }
        queue.async { self.onExit(code) }
    }

    private func emit(_ text: String) {
        guard isRunning else { return }
        onOutput(Array(text.utf8)[...])
    }

    private func receive(_ byte: UInt8) {
        guard isRunning else { return }
        // Arrow and function keys (ESC [ … final, ESC O x) are dropped whole.
        switch escape {
        case .start:
            if byte == 0x5B || byte == 0x4F { escape = .parameters; return }
            escape = .none          // a lone ESC: this byte is an ordinary key, process it below
            if byte == 0x1B { escape = .start; return }
        case .parameters:
            if (0x40...0x7E).contains(byte) { escape = .none }
            return
        case .none:
            if byte == 0x1B { escape = .start; return }
        }
        if awaitingApproval {
            switch byte {
            case UInt8(ascii: "1"), UInt8(ascii: "y"), UInt8(ascii: "Y"):
                awaitingApproval = false
                play(PracticeScript.approved(timing))
            case UInt8(ascii: "2"), UInt8(ascii: "n"), UInt8(ascii: "N"):
                awaitingApproval = false
                play(PracticeScript.denied(timing))
            default:
                break
            }
            return
        }
        guard !busy else { return }
        switch byte {
        case 0x0D:
            emit("\r\n")
            let text = String(decoding: line, as: UTF8.self)
            line = []
            play(PracticeScript.reply(for: agent, line: text, timing: timing))
        case 0x7F, 0x08:
            guard !line.isEmpty else { return }
            while let last = line.last, last & 0xC0 == 0x80 { line.removeLast() } // UTF-8 continuation bytes
            if !line.isEmpty { line.removeLast() }
            emit("\u{8} \u{8}")
        case 0x03:
            line = []
            emit("^C\r\n" + PracticeScript.prompt(for: agent))
        case 0x20...0x7E, 0x80...0xFF:
            line.append(byte)
            onOutput([byte][...])
        default:
            break
        }
    }

    private func play(_ steps: [PracticeStep]) {
        busy = true
        run(steps[...])
    }

    private func run(_ steps: ArraySlice<PracticeStep>) {
        guard isRunning else { return }
        guard let step = steps.first else {
            busy = false
            if pendingRequest { pendingRequest = false; ask() }
            return
        }
        switch step {
        case .print(let text):
            emit(text)
            run(steps.dropFirst())
        case .status(let status):
            emit(status.osc)
            run(steps.dropFirst())
        case .wait(let seconds):
            queue.asyncAfter(deadline: .now() + seconds) { self.run(steps.dropFirst()) }
        case .requestApproval:
            awaitingApproval = true
            run(ArraySlice(PracticeScript.approvalRequest + Array(steps.dropFirst())))
        }
    }
}
