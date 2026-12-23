import Darwin
import Foundation
import Testing
@testable import HidroVibeKit

final class FakePTY: PTYHandle, @unchecked Sendable {
    let pid: pid_t
    let onOutput: @Sendable (ArraySlice<UInt8>) -> Void
    let onExit: @Sendable (Int32) -> Void
    private let lock = NSLock()
    private var _written: [[UInt8]] = []
    private var _sizes: [PTYSize] = []
    private var _terminated = false
    private var _killed = false
    private var _exited = false
    private var _signals: [Int32] = []
    /// Like `trap '' HUP`: terminate() (SIGHUP) does not end it.
    let ignoresHangup: Bool

    init(pid: pid_t, ignoresHangup: Bool = false, onOutput: @escaping @Sendable (ArraySlice<UInt8>) -> Void,
         onExit: @escaping @Sendable (Int32) -> Void) {
        self.pid = pid; self.ignoresHangup = ignoresHangup; self.onOutput = onOutput; self.onExit = onExit
    }
    var written: [[UInt8]] { lock.withLock { _written } }
    var sizes: [PTYSize] { lock.withLock { _sizes } }
    var terminated: Bool { lock.withLock { _terminated } }
    var signals: [Int32] { lock.withLock { _signals } }
    var killed: Bool { lock.withLock { _killed } }
    var isRunning: Bool { lock.withLock { !(_terminated && !ignoresHangup) && !_killed && !_exited } }
    /// The process ends: no longer running, then the exit callback (PTYProcess's order).
    func finish(_ code: Int32) { lock.withLock { _exited = true }; onExit(code) }
    func write(_ bytes: [UInt8]) { lock.withLock { _written.append(bytes) } }
    func resize(_ size: PTYSize) { lock.withLock { _sizes.append(size) } }
    func terminate() { lock.withLock { _terminated = true } }
    func kill9() { lock.withLock { _killed = true } }
    func sendSignal(_ signal: Int32) { lock.withLock { _signals.append(signal) } }
    func emit(_ text: String) { onOutput(Array(text.utf8)[...]) }
}

final class FakeSpawner: PTYSpawning, @unchecked Sendable {
    private let lock = NSLock()
    private var _specs: [LaunchSpec] = []
    private var _ptys: [FakePTY] = []
    private var _fixedPid: pid_t?
    private var _ignoresHangup = false
    /// When set, every spawned FakePTY ignores SIGHUP.
    var ignoresHangup: Bool {
        get { lock.withLock { _ignoresHangup } }
        set { lock.withLock { _ignoresHangup = newValue } }
    }
    var specs: [LaunchSpec] { lock.withLock { _specs } }
    var ptys: [FakePTY] { lock.withLock { _ptys } }
    /// When set, every spawned FakePTY reports this pid (e.g. a live one, for the registry check).
    var fixedPid: pid_t? {
        get { lock.withLock { _fixedPid } }
        set { lock.withLock { _fixedPid = newValue } }
    }

    func spawn(_ spec: LaunchSpec, size: PTYSize, onOutput: @escaping @Sendable (ArraySlice<UInt8>) -> Void,
               onExit: @escaping @Sendable (Int32) -> Void) throws -> any PTYHandle {
        lock.withLock {
            let pty = FakePTY(pid: _fixedPid ?? pid_t(1000 + _ptys.count), ignoresHangup: _ignoresHangup,
                              onOutput: onOutput, onExit: onExit)
            _specs.append(spec)
            _ptys.append(pty)
            return pty
        }
    }
}

final class FakeOutput: ConsoleOutput, @unchecked Sendable {
    private let lock = NSLock()
    private var _notices: [String] = []
    var notices: [String] { lock.withLock { _notices } }
    func feed(_ bytes: ArraySlice<UInt8>) {}
    func printNotice(_ text: String) { lock.withLock { _notices.append(text) } }
}

@MainActor
@Suite("ConsoleController", .serialized)
struct ConsoleControllerTests {
    func record(_ agent: AgentKind, sessionId: String? = nil, cwd: String = "/Users/me/myproject") -> ConsoleRecord {
        ConsoleRecord(id: UUID(), agent: agent, name: "Mila", colorDot: "#e8a33c", frame: BoardRect(x: 0, y: 0, w: 640, h: 420),
                      cwd: cwd, sessionId: sessionId, permissionMode: nil, createdAt: Date(), lastState: .ready)
    }

    /// Executable stand-ins so AgentLauncher can resolve `claude` and `codex`.
    func fakeBin() throws -> URL {
        let bin = try makeTempDir()
        for name in ["claude", "codex"] {
            let file = bin.appendingPathComponent(name)
            try "#!/bin/sh\nexit 0\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        return bin
    }

    func environment(sessionsDir: URL? = nil, codexRoot: URL? = nil, searchPath: String? = nil) throws -> ConsoleEnvironment {
        ConsoleEnvironment(socketPath: "/tmp/hv.sock", claudeSettingsPath: "/tmp/hv-claude-settings.json",
                           baseEnvironment: ["PATH": "/usr/bin:/bin"],
                           searchPath: try searchPath ?? fakeBin().path,
                           codexSessionsRoot: try codexRoot ?? makeTempDir(),
                           claudeSessionsDir: try sessionsDir ?? makeTempDir(),
                           claudeProjectsDir: try makeTempDir(), resumeFailureWindow: 8)
    }

    func make(_ record: ConsoleRecord, env: ConsoleEnvironment? = nil) throws -> (ConsoleController, FakeSpawner, FakeOutput) {
        let spawner = FakeSpawner(), output = FakeOutput()
        let controller = ConsoleController(record: record, environment: try env ?? environment(), spawner: spawner,
                                           output: output, matcher: RolloutMatcher())
        return (controller, spawner, output)
    }

    // The user's command for this console's folder, asked at every Claude start.
    @Test func claudeStartsWithTheOwnersStatusLineForItsFolder() throws {
        var env = try environment()
        let asked = Box<[String]>([])
        env.ownerStatusLine = { cwd in asked.value.append(cwd); return OwnerStatusLine(command: "hud for \(cwd)") }
        let claude = record(.claude)
        let (controller, spawner, _) = try make(claude, env: env)
        controller.start(.fresh)
        #expect(spawner.specs[0].environment["HIDROVIBE_STATUSLINE_COMMAND"] == "hud for \(claude.cwd)")
        #expect(asked.value == [claude.cwd])
        let (shell, shellSpawner, _) = try make(record(.zsh), env: env)
        shell.start(.fresh)
        #expect(shellSpawner.specs[0].environment["HIDROVIBE_STATUSLINE_COMMAND"] == nil)
        #expect(asked.value.count == 1) // never asked for a non-Claude console
    }

    @Test func freshClaudeGetsItsOwnSessionIdAndSettings() throws {
        let (controller, spawner, _) = try make(record(.claude))
        controller.start(.fresh)
        let id = try #require(controller.record.sessionId)
        #expect(UUID(uuidString: id) != nil)
        #expect(spawner.specs[0].executable.hasSuffix("/claude"))
        #expect(spawner.specs[0].arguments.starts(with: ["--session-id", id, "-n", "Mila", "--settings", "/tmp/hv-claude-settings.json"]))
        #expect(spawner.specs[0].environment["HIDROVIBE_CONSOLE_ID"] == controller.record.id.uuidString)
        #expect(controller.isRunning)
        #expect(controller.status.state == .ready)
        controller.stop()
    }

    @Test func twoClaudeConsolesGetDistinctSessions() throws {
        let (a, _, _) = try make(record(.claude))
        let (b, _, _) = try make(record(.claude))
        a.start(.fresh); b.start(.fresh)
        #expect(a.record.sessionId != nil)
        #expect(a.record.sessionId != b.record.sessionId)
        a.stop(); b.stop()
    }

    // P1: the stored auto-approve mode is launched only while the Settings opt-in is on.
    func autoApproveEnvironment(_ allowed: Box<Bool>) throws -> ConsoleEnvironment {
        var env = try environment()
        env.allowsAutoApprove = { _ in allowed.value }
        return env
    }

    @Test func autoApproveOffLaunchesClaudeWithoutBypassAndSaysSo() throws {
        var rec = record(.claude)
        rec.permissionMode = .bypassPermissions
        let (controller, spawner, output) = try make(rec, env: try autoApproveEnvironment(Box(false)))
        controller.start(.fresh)
        // Residual (d): an explicit default, so the user's own defaultMode cannot reinstate bypass.
        #expect(Array(spawner.specs[0].arguments.suffix(2)) == ["--permission-mode", "default"])
        #expect(output.notices.contains(AutoApprove.offNotice))
        #expect(controller.record.permissionMode == .bypassPermissions) // stored value kept
        controller.resume(sessionId: "11111111-2222-3333-4444-555555555555")
        #expect(spawner.specs[1].arguments.contains("--resume"))
        #expect(!spawner.specs[1].arguments.contains("bypassPermissions"))
        #expect(Array(spawner.specs[1].arguments.suffix(2)) == ["--permission-mode", "default"])
        controller.stop()
    }

    @Test func autoApproveOffLaunchesCodexWithoutYolo() throws {
        var rec = record(.codex)
        rec.permissionMode = .bypassPermissions
        let (controller, spawner, output) = try make(rec, env: try autoApproveEnvironment(Box(false)))
        controller.start(.fresh)
        #expect(!spawner.specs[0].arguments.contains("--dangerously-bypass-approvals-and-sandbox"))
        #expect(!spawner.specs[0].arguments.contains("--permission-mode"))
        #expect(output.notices == [AutoApprove.offNotice])
        controller.stop()
    }

    @Test func turningTheOptInBackOnRestoresTheStoredMode() throws {
        var rec = record(.claude)
        rec.permissionMode = .bypassPermissions
        let allowed = Box(false)
        let (controller, spawner, output) = try make(rec, env: try autoApproveEnvironment(allowed))
        controller.start(.fresh)
        allowed.value = true
        controller.start(.fresh) // Restart
        #expect(Array(spawner.specs[1].arguments.suffix(2)) == ["--permission-mode", "bypassPermissions"])
        #expect(output.notices == [AutoApprove.offNotice]) // only the first launch
        controller.stop()
    }

    @Test func resumeUsesTheGivenSessionAndClearsTheOffer() throws {
        var r = record(.claude)
        r.resumeSessionId = "S1"
        let (controller, spawner, _) = try make(r)
        controller.resume(sessionId: "S1")
        #expect(spawner.specs[0].arguments.starts(with: ["--resume", "S1"]))
        #expect(controller.record.sessionId == "S1")
        #expect(controller.record.resumeSessionId == nil)
        controller.stop()
    }

    @Test func resumeForksWhenTheSessionIsLiveElsewhere() throws {
        let sessions = try makeTempDir()
        try #"{"pid":\#(getpid()),"sessionId":"S1","cwd":"/x"}"#.write(to: sessions.appendingPathComponent("\(getpid()).json"),
                                                                        atomically: true, encoding: .utf8)
        let (controller, spawner, output) = try make(record(.claude), env: try environment(sessionsDir: sessions))
        var notices: [String] = []
        controller.onNotice = { notices.append($0) }
        controller.resume(sessionId: "S1")
        #expect(spawner.specs[0].arguments.starts(with: ["--resume", "S1", "--fork-session", "--session-id"]))
        #expect(controller.record.sessionId != "S1")
        let copy = "This conversation is open in another terminal — continuing in a copy."
        #expect(notices == [copy])
        #expect(output.notices == [copy])
        controller.stop()
    }

    @Test func failedClaudeResumeRestartsFresh() async throws {
        let (controller, spawner, output) = try make(record(.claude))
        var notices: [String] = []
        controller.onNotice = { notices.append($0) }
        controller.resume(sessionId: "GONE")
        spawner.ptys[0].emit("No conversation found with session ID: GONE\r\n")
        spawner.ptys[0].onExit(1)
        try await eventuallyMain { spawner.specs.count == 2 }
        #expect(spawner.specs[1].arguments.first == "--session-id")
        #expect(!spawner.specs[1].arguments.contains("--resume"))
        #expect(notices == ["Couldn't resume — started fresh"])
        #expect(output.notices.contains("Couldn't resume — started fresh"))
        // The failed id stays the resume target; the app re-offers it only if its transcript exists.
        #expect(controller.record.resumeSessionId == "GONE")
        #expect(controller.record.sessionId != "GONE")
        controller.stop()
    }

    @Test func resumedTranscriptContainingThePhraseIsNotAFailure() async throws {
        let (controller, spawner, _) = try make(record(.claude))
        controller.resume(sessionId: "S1")
        spawner.ptys[0].emit("\u{1b}[?1049h> grep output: No conversation found with session ID: X\r\n")
        try await Task.sleep(for: .milliseconds(150))
        #expect(spawner.specs.count == 1)
        #expect(!spawner.ptys[0].terminated)
        #expect(controller.record.sessionId == "S1")
        #expect(controller.isRunning)
        controller.stop()
    }

    @Test func claudeResumeExit127KeepsTheSessionId() async throws {
        let (controller, spawner, _) = try make(record(.claude))
        controller.resume(sessionId: "S1")
        spawner.ptys[0].onExit(127)
        try await eventuallyMain { controller.status.state == .exited }
        #expect(controller.record.sessionId == "S1")
        #expect(spawner.specs.count == 1)
    }

    @Test func quickNonZeroExitAfterCodexResumeRestartsFresh() async throws {
        let (controller, spawner, output) = try make(record(.codex))
        controller.resume(sessionId: "T1")
        #expect(spawner.specs[0].arguments.starts(with: ["resume", "T1"]))
        spawner.ptys[0].onExit(1)
        try await eventuallyMain { spawner.specs.count == 2 }
        #expect(!spawner.specs[1].arguments.contains("resume"))
        #expect(output.notices.contains("Couldn't resume — started fresh"))
        #expect(controller.record.resumeSessionId == "T1")
        controller.stop()
    }

    @Test func normalExitIsReportedAndNotRestarted() async throws {
        let (controller, spawner, _) = try make(record(.claude))
        controller.start(.fresh)
        spawner.ptys[0].onExit(0)
        try await eventuallyMain { controller.status.state == .exited }
        #expect(!controller.isRunning)
        #expect(spawner.specs.count == 1)
    }

    @Test func missingBinaryIsReportedWithoutSpawning() throws {
        let (controller, spawner, _) = try make(record(.claude), env: try environment(searchPath: "/nonexistent"))
        controller.start(.fresh)
        #expect(spawner.specs.isEmpty)
        #expect(controller.status.state == .exited)
        #expect(controller.status.detail == "claude not found on PATH")
        #expect(!controller.isRunning)
    }

    @Test func sessionStartHookUpdatesTheRecordOnce() throws {
        let (controller, _, _) = try make(record(.claude))
        controller.start(.fresh)
        var seen: [String?] = []
        controller.onChange = { seen.append($0.record.sessionId) }
        controller.receiveHook(HookEvent(name: "SessionStart", sessionId: "AFTER-CLEAR", source: "clear"))
        #expect(seen == ["AFTER-CLEAR"])
        controller.receiveHook(HookEvent(name: "SessionStart", sessionId: "AFTER-CLEAR", source: "clear"))
        #expect(seen == ["AFTER-CLEAR"]) // an identical repeat changes nothing
        controller.stop()
    }

    @Test func restartIgnoresTheOldProcessExit() async throws {
        let (controller, spawner, _) = try make(record(.claude))
        controller.start(.fresh)
        controller.start(.fresh)
        #expect(spawner.ptys[0].terminated)
        spawner.ptys[0].onExit(129)
        try await Task.sleep(for: .milliseconds(100))
        #expect(controller.status.state == .ready)
        #expect(controller.isRunning)
        controller.stop()
    }

    @Test func needsYouFiresOncePerEntry() throws {
        let (controller, _, _) = try make(record(.claude))
        var fired = 0
        controller.onNeedsYou = { _ in fired += 1 }
        controller.start(.fresh)
        let blocked = StatusEvent.programStatus(ProgramStatusUpdate(state: "blocked", kind: "permission", message: "a"))
        controller.handle(blocked)
        controller.handle(.programStatus(ProgramStatusUpdate(state: "blocked", kind: "permission", message: "b")))
        controller.handle(.programStatus(ProgramStatusUpdate(state: "working", kind: nil, message: nil)))
        controller.handle(blocked)
        #expect(fired == 2)
        controller.stop()
    }

    @Test func inputAndResizeReachThePTY() throws {
        let (controller, spawner, _) = try make(record(.zsh))
        controller.start(.fresh)
        controller.userInput(Array("ls\r".utf8))
        controller.resize(PTYSize(cols: 120, rows: 40))
        #expect(spawner.ptys[0].written == [Array("ls\r".utf8)])
        #expect(spawner.ptys[0].sizes == [PTYSize(cols: 120, rows: 40)])
        controller.stop()
    }

    @Test func codexBindsItsRolloutAfterTheFirstEnter() async throws {
        let codexRoot = try makeTempDir()
        let cwd = try makeTempDir()
        let (controller, _, _) = try make(record(.codex, cwd: cwd.path), env: try environment(codexRoot: codexRoot))
        controller.start(.fresh)
        controller.userInput(Array("fix the tests\r".utf8))
        let day = codexRoot.appendingPathComponent("2026/10/12", isDirectory: true)
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        // task_started right after the Enter: a lone console binds only a turn its Enter started.
        let started = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        try (#"{"type":"session_meta","payload":{"id":"T9","session_id":"T9","cwd":"\#(cwd.path)","source":"cli"}}"#
            + "\n" + #"{"timestamp":"\#(started)","type":"event_msg","payload":{"type":"task_started"}}"#)
            .appending("\n").write(to: day.appendingPathComponent("rollout-2026-10-12T18-00-00-T9.jsonl"), atomically: true, encoding: .utf8)
        try await eventuallyMain(timeout: 5) { controller.record.sessionId == "T9" }
        controller.stop()
    }

    @Test func codexThatNeverWroteARolloutHasResumeOff() async throws {
        let (controller, spawner, _) = try make(record(.codex))
        controller.start(.fresh)
        spawner.ptys[0].onExit(0)
        try await eventuallyMain { controller.status.state == .exited }
        #expect(controller.resumeUnavailableReason != nil)
    }

    /// A restored Codex card whose toast still offers T1: its fresh process exiting before any rollout
    /// must not claim "can't be resumed" while the offer stands.
    @Test func codexWithAPendingResumeTargetDoesNotClaimResumeOff() async throws {
        var restored = record(.codex)
        restored.resumeSessionId = "T1"
        let (controller, spawner, _) = try make(restored)
        controller.start(.fresh)
        spawner.ptys[0].onExit(0)
        try await eventuallyMain { controller.status.state == .exited }
        #expect(controller.resumeUnavailableReason == nil)
        #expect(controller.record.resumeSessionId == "T1")
    }

    @Test func resumeTargetIsPersistedThroughOnChange() throws {
        let (controller, _, _) = try make(record(.claude, sessionId: "OLD"))
        var seen: [String?] = []
        controller.onChange = { seen.append($0.record.resumeSessionId) }
        controller.setResumeTarget("OLD")
        #expect(seen == ["OLD"])
        controller.setResumeTarget(nil)
        #expect(seen == ["OLD", nil])
    }

    @Test func stopForQuitHandsBackTheLiveHandle() throws {
        let (controller, spawner, _) = try make(record(.zsh))
        controller.start(.fresh)
        let handle = controller.stopForQuit()
        #expect(handle === spawner.ptys[0])
        #expect(spawner.ptys[0].terminated)
        #expect(!controller.isRunning)
    }

    @Test func liveSessionCheckIgnoresDeadPidsAndKeyFiles() throws {
        let dir = try makeTempDir()
        try #"{"pid":999999,"sessionId":"S1"}"#.write(to: dir.appendingPathComponent("999999.json"), atomically: true, encoding: .utf8)
        try "secret".write(to: dir.appendingPathComponent("123.abc.key"), atomically: true, encoding: .utf8)
        #expect(!ClaudeLiveSessions.isLive(sessionId: "S1", directory: dir, isAlive: { _ in false }))
        #expect(ClaudeLiveSessions.isLive(sessionId: "S1", directory: dir, isAlive: { _ in true }))
        #expect(!ClaudeLiveSessions.isLive(sessionId: "S2", directory: dir, isAlive: { _ in true }))
    }

    @Test func transcriptLocatorFindsClaudeAndCodexSessions() throws {
        let projects = try makeTempDir(), codexRoot = try makeTempDir()
        let project = projects.appendingPathComponent("-Users-me-myproject", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try "{}\n".write(to: project.appendingPathComponent("S1.jsonl"), atomically: true, encoding: .utf8)
        let day = codexRoot.appendingPathComponent("2026/10/12", isDirectory: true)
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        try "{}\n".write(to: day.appendingPathComponent("rollout-2026-10-12T18-00-00-T1.jsonl"), atomically: true, encoding: .utf8)
        #expect(TranscriptLocator.hasTranscript(agent: .claude, sessionId: "S1", claudeProjectsDir: projects, codexSessionsRoot: codexRoot))
        #expect(!TranscriptLocator.hasTranscript(agent: .claude, sessionId: "S2", claudeProjectsDir: projects, codexSessionsRoot: codexRoot))
        #expect(TranscriptLocator.hasTranscript(agent: .codex, sessionId: "T1", claudeProjectsDir: projects, codexSessionsRoot: codexRoot))
        #expect(!TranscriptLocator.hasTranscript(agent: .zsh, sessionId: "S1", claudeProjectsDir: projects, codexSessionsRoot: codexRoot))
    }

    // The card reports a move as a plain BoardRect; fields a newer Hektro wrote into the frame must survive it.
    @Test func moveKeepsUnknownFrameFields() throws {
        var r = record(.zsh)
        r.frame.extra = ["snap": .string("grid"), "z": .number(3)]
        let (controller, _, _) = try make(r)
        var saved: [BoardRect] = []
        controller.onChange = { saved.append($0.record.frame) }
        controller.move(to: BoardRect(x: 10, y: 20, w: 700, h: 500))
        var expected = BoardRect(x: 10, y: 20, w: 700, h: 500)
        expected.extra = ["snap": .string("grid"), "z": .number(3)]
        #expect(controller.record.frame == expected)
        #expect(saved == [expected])
        let json = try #require(String(data: JSONEncoder().encode(controller.record.frame), encoding: .utf8))
        #expect(json.contains(#""snap":"grid""#))
    }

    // A restart must not leave the record on the old state: a fresh StatusModel is already .ready, so
    // .processStarted alone reports no change.
    @Test func restartAfterExitRecordsTheReadyState() async throws {
        let (controller, spawner, _) = try make(record(.claude))
        controller.start(.fresh)
        spawner.ptys[0].onExit(0)
        try await eventuallyMain { controller.record.lastState == .exited }
        var saved: [ConsoleState] = []
        controller.onChange = { saved.append($0.record.lastState) }
        controller.start(.fresh)
        #expect(controller.status.state == .ready)
        #expect(controller.record.lastState == .ready)
        #expect(saved.last == .ready)
        controller.stop()
    }

    // Final review F4: only a status event that ends a turn is a finish; a restart or an exit is not.
    @Test func aHookDrivenTurnEndFiresOnFinishedOnce() throws {
        let (controller, _, _) = try make(record(.claude))
        var finished = 0
        controller.onFinished = { _ in finished += 1 }
        controller.start(.fresh)
        controller.receiveHook(HookEvent(name: "UserPromptSubmit", sessionId: nil))
        controller.receiveHook(HookEvent(name: "Stop", sessionId: nil))
        controller.receiveHook(HookEvent(name: "Stop", sessionId: nil))
        #expect(finished == 1)
        controller.handle(.programStatus(ProgramStatusUpdate(state: "working", kind: nil, message: nil)))
        controller.handle(.programStatus(ProgramStatusUpdate(state: "done", kind: nil, message: "ok")))
        #expect(finished == 2)
        controller.stop()
    }

    @Test func codexLogTurnEndFiresOnFinished() throws {
        let (controller, _, _) = try make(record(.codex))
        var finished = 0
        controller.onFinished = { _ in finished += 1 }
        controller.start(.fresh)
        controller.handle(.codexLog(.taskStarted))
        controller.handle(.codexLog(.taskComplete(lastMessage: "done")))
        #expect(finished == 1)
        controller.stop()
    }

    @Test func restartingOrExitingAWorkingConsoleIsNotAFinish() async throws {
        let (controller, spawner, _) = try make(record(.claude))
        var finished = 0
        var states: [ConsoleState] = []
        controller.onFinished = { _ in finished += 1 }
        controller.onChange = { states.append($0.record.lastState) }
        controller.start(.fresh)
        controller.receiveHook(HookEvent(name: "UserPromptSubmit", sessionId: nil))
        controller.start(.fresh)                                // Restart mid-turn
        #expect(controller.record.lastState == .ready)
        #expect(states.contains(.working) && states.last == .ready)
        controller.receiveHook(HookEvent(name: "UserPromptSubmit", sessionId: nil))
        spawner.ptys[1].finish(0)                               // exits mid-turn
        try await eventuallyMain { controller.record.lastState == .exited }
        #expect(finished == 0)
    }

    // A repainted transcript can show the phrase; a signal death is not a failed resume.
    @Test func resumedPhraseThenSignalExitKeepsTheConversation() async throws {
        let (controller, spawner, output) = try make(record(.claude))
        controller.resume(sessionId: "S1")
        spawner.ptys[0].emit("No conversation found with session ID: S1\r\n")
        spawner.ptys[0].onExit(143)
        try await eventuallyMain { controller.status.state == .exited }
        #expect(spawner.specs.count == 1)
        #expect(controller.record.sessionId == "S1")
        #expect(controller.record.resumeSessionId == nil)
        #expect(output.notices.isEmpty)
        #expect(controller.status.detail == "exited with code 143")
    }

    @Test func forkThatCannotLaunchKeepsTheOriginalSession() throws {
        let sessions = try makeTempDir()
        try #"{"pid":\#(getpid()),"sessionId":"S1"}"#.write(to: sessions.appendingPathComponent("\(getpid()).json"),
                                                         atomically: true, encoding: .utf8)
        let (controller, spawner, output) = try make(record(.claude),
                                                     env: try environment(sessionsDir: sessions, searchPath: "/nonexistent"))
        var notices: [String] = []
        controller.onNotice = { notices.append($0) }
        controller.resume(sessionId: "S1")
        #expect(spawner.specs.isEmpty)
        #expect(notices.isEmpty)
        #expect(output.notices.isEmpty)
        #expect(controller.record.sessionId == "S1")
        #expect(controller.status.state == .exited)
        #expect(controller.status.detail == "claude not found on PATH")
    }

    // Resuming a card onto the conversation its own (still dying) process holds must not fork it.
    @Test func resumingOntoItsOwnDyingProcessesSessionDoesNotFork() throws {
        let sessions = try makeTempDir()
        let (controller, spawner, output) = try make(record(.claude), env: try environment(sessionsDir: sessions))
        spawner.fixedPid = getpid() // a live pid, as a real running claude would have
        controller.resume(sessionId: "S1")
        #expect(spawner.specs[0].arguments.starts(with: ["--resume", "S1", "-n"]))
        // The running claude registers itself under its own pid.
        try #"{"pid":\#(getpid()),"sessionId":"S1"}"#.write(to: sessions.appendingPathComponent("\(getpid()).json"),
                                                         atomically: true, encoding: .utf8)
        #expect(ClaudeLiveSessions.isLive(sessionId: "S1", directory: sessions))
        #expect(!ClaudeLiveSessions.isLive(sessionId: "S1", directory: sessions, excludingPid: getpid()))
        controller.resume(sessionId: "S1")
        #expect(spawner.ptys[0].terminated)
        #expect(spawner.specs.count == 2)
        #expect(spawner.specs[1].arguments.starts(with: ["--resume", "S1", "-n"]))
        #expect(!spawner.specs[1].arguments.contains("--fork-session"))
        #expect(controller.record.sessionId == "S1")
        #expect(output.notices.isEmpty)
        controller.stop()
    }

    @Test func lateHooksAndTerminalEventsAfterStopOrExitChangeNothing() async throws {
        let (controller, spawner, _) = try make(record(.claude))
        var changes = 0, needsYou = 0
        controller.onNeedsYou = { _ in needsYou += 1 }

        controller.start(.fresh)
        let first = controller.record.sessionId
        controller.stop()
        let stoppedState = controller.status.state
        controller.onChange = { _ in changes += 1 }
        controller.receiveHook(HookEvent(name: "SessionStart", sessionId: "LATE", source: "clear"))
        controller.handle(.programStatus(ProgramStatusUpdate(state: "blocked", kind: "permission", message: "late")))
        #expect(controller.record.sessionId == first)
        #expect(controller.status.state == stoppedState)
        #expect(changes == 0)
        #expect(needsYou == 0)

        controller.onChange = nil
        controller.start(.fresh)
        let second = controller.record.sessionId
        spawner.ptys[1].onExit(0)
        try await eventuallyMain { controller.status.state == .exited }
        controller.onChange = { _ in changes += 1 }
        controller.receiveHook(HookEvent(name: "SessionStart", sessionId: "LATE-2", source: "clear"))
        controller.handle(.programStatus(ProgramStatusUpdate(state: "blocked", kind: "permission", message: "late")))
        #expect(controller.record.sessionId == second)
        #expect(controller.status.state == .exited)
        #expect(changes == 0)
        #expect(needsYou == 0)
    }

    @Test func resumeKeepsTheSettingsFileAndThePermissionMode() throws {
        var r = record(.claude)
        r.permissionMode = .acceptEdits
        let (controller, spawner, _) = try make(r)
        controller.resume(sessionId: "S1")
        #expect(spawner.specs[0].arguments == ["--resume", "S1", "-n", "Mila", "--settings", "/tmp/hv-claude-settings.json",
                                               "--permission-mode", "acceptEdits"])
        controller.stop()
    }
}

@Suite("EnterTracker")
struct EnterTrackerTests {
    @Test func keepsTheNewestSixteenPressesNewestLast() {
        let tracker = EnterTracker()
        #expect(tracker.last == nil)
        #expect(tracker.reader().isEmpty)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        for second in 0..<20 { tracker.press(t0.addingTimeInterval(Double(second))) }
        let history = tracker.reader()
        #expect(history == (4..<20).map { t0.addingTimeInterval(Double($0)) })
        #expect(tracker.last == t0.addingTimeInterval(19))
    }
}
