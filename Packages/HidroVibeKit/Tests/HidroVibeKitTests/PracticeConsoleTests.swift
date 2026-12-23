import Darwin
import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Practice consoles", .serialized)
struct PracticeConsoleTests {
    func sandbox() throws -> PracticeSandbox { try PracticeSandbox.create(in: try makeTempDir()) }

    func spec(_ sandbox: PracticeSandbox, _ agent: AgentKind, arguments: [String] = [], id: UUID = UUID()) -> LaunchSpec {
        let executable: String
        switch agent {
        case .claude: executable = sandbox.binDirectory.appendingPathComponent("practice-claude").path
        case .codex: executable = sandbox.binDirectory.appendingPathComponent("practice-codex").path
        case .zsh: executable = "/bin/zsh"
        }
        return LaunchSpec(executable: executable, arguments: arguments,
                          environment: ["HIDROVIBE_CONSOLE_ID": id.uuidString], cwd: sandbox.projectPath)
    }

    func spawn(_ spawner: ScriptedPTYSpawner, _ spec: LaunchSpec) throws -> (ScriptedPTYHandle, OutputCollector, ExitWaiter) {
        let out = OutputCollector(), exit = ExitWaiter()
        let handle = try #require(try spawner.spawn(spec, size: PTYSize(cols: 80, rows: 24), onOutput: out.append,
                                                    onExit: exit.fire) as? ScriptedPTYHandle)
        return (handle, out, exit)
    }

    func osc(_ status: PracticeStatus) -> String { status.osc }

    // MARK: Sandbox

    @Test func everythingAConsoleCouldTouchIsInsideTheSandbox() throws {
        let box = try sandbox()
        let env = box.consoleEnvironment(base: ["HOME": "/Users/me"])
        let root = box.root.path
        #expect(env.socketPath.isEmpty)
        for path in [env.codexSessionsRoot.path, env.claudeSessionsDir.path, env.claudeProjectsDir.path,
                     env.searchPath, env.claudeBinary, env.codexBinary, box.dataRoot.path, box.projectPath] {
            #expect(path.hasPrefix(root), "\(path) is outside the sandbox")
        }
        #expect(!env.allowsAutoApprove(.claude))
    }

    @Test func consolesResolveWithNoAgentInstalled() throws {
        let box = try sandbox()
        let env = box.consoleEnvironment(base: [:])
        let context = LaunchContext(consoleId: UUID(), name: "practice-claude", cwd: box.projectPath, socketPath: env.socketPath,
                                    claudeSettingsPath: env.claudeSettingsPath, baseEnvironment: [:], searchPath: env.searchPath,
                                    claudeBinary: env.claudeBinary, codexBinary: env.codexBinary)
        let claude = try AgentLauncher.spec(agent: .claude, intent: .fresh(newSessionId: "s"), permissionMode: nil, context: context)
        #expect(claude.executable == env.claudeBinary)
        #expect(!claude.arguments.contains("--settings"))
        let codex = try AgentLauncher.spec(agent: .codex, intent: .fresh(newSessionId: nil), permissionMode: nil, context: context)
        #expect(codex.executable == env.codexBinary)
    }

    @Test func parentDirectoryHonoursTheOverride() {
        #expect(PracticeSandbox.parentDirectory(environment: ["HV_PRACTICE_DIR": "/tmp/x"]).path == "/tmp/x")
        #expect(PracticeSandbox.parentDirectory(environment: [:]) == FileManager.default.temporaryDirectory)
    }

    @Test func removeDeletesTheWholeSandbox() throws {
        let box = try sandbox()
        box.remove()
        #expect(!FileManager.default.fileExists(atPath: box.root.path))
    }

    @Test func sweepRemovesOnlyOldPracticeFolders() throws {
        let parent = try makeTempDir()
        let old = try PracticeSandbox.create(in: parent), fresh = try PracticeSandbox.create(in: parent)
        let other = parent.appendingPathComponent("not-practice", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let twoDaysAgo = Date().addingTimeInterval(-2 * 86_400)
        try FileManager.default.setAttributes([.modificationDate: twoDaysAgo], ofItemAtPath: old.root.path)
        try FileManager.default.setAttributes([.modificationDate: twoDaysAgo], ofItemAtPath: other.path)
        let removed = PracticeSandbox.sweep(in: parent)
        #expect(removed.map(\.lastPathComponent) == [old.root.lastPathComponent])
        #expect(FileManager.default.fileExists(atPath: fresh.root.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    // MARK: Scripted handle

    @Test func pauseBuffersInputUntilResumeAndDuplicateSignalsAreSafe() async throws {
        let (handle, out, _) = try spawn(ScriptedPTYSpawner(timing: .instant), spec(try sandbox(), .zsh))
        defer { handle.terminate() }
        try await eventually { out.string.contains("practice $ ") }
        let before = out.count
        handle.sendSignal(SIGSTOP)
        handle.sendSignal(SIGSTOP)
        handle.write(Array("held-input".utf8))
        try await Task.sleep(for: .milliseconds(100))
        #expect(out.count == before)
        #expect(handle.isRunning)
        handle.sendSignal(SIGCONT)
        handle.sendSignal(SIGCONT)
        try await eventually { out.string.hasSuffix("held-input") }
    }

    @Test func killingAPausedPracticeConsoleAlwaysDeliversExit() async throws {
        let (handle, out, exit) = try spawn(ScriptedPTYSpawner(timing: .instant), spec(try sandbox(), .zsh))
        defer { handle.kill9() }
        try await eventually { out.string.contains("practice $ ") }
        handle.sendSignal(SIGSTOP)
        handle.write(Array("never-printed".utf8))
        handle.kill9()
        #expect(try await exit.wait(timeout: 2) == 137)
        #expect(!handle.isRunning)
        handle.sendSignal(SIGCONT)
        handle.sendSignal(SIGSTOP)
        #expect(!out.string.contains("never-printed"))
    }

    @Test func sentinelPidIsNoProcessAndNeverASpecialOne() throws {
        #expect(ScriptedPTYHandle.sentinelPid == pid_t.max)
        let (handle, _, _) = try spawn(ScriptedPTYSpawner(timing: .instant), spec(try sandbox(), .claude))
        #expect(handle.pid > 1)
        #expect(kill(handle.pid, 0) == -1 && errno == ESRCH)
        handle.terminate()
    }

    @Test func nothingInTheSpecIsEverExecuted() async throws {
        let marker = try makeTempDir().appendingPathComponent("ran")
        let touch = LaunchSpec(executable: "/usr/bin/touch", arguments: [marker.path], environment: [:], cwd: "/tmp")
        let (handle, out, _) = try spawn(ScriptedPTYSpawner(timing: .instant), touch)
        try await eventually { out.string.contains("practice $ ") }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        handle.terminate()
    }

    @Test func claudeEchoesAndReplies() async throws {
        let (handle, out, _) = try spawn(ScriptedPTYSpawner(timing: .instant), spec(try sandbox(), .claude))
        try await eventually { out.string.contains("pretend Claude Code console") }
        handle.write(Array("hi".utf8))
        handle.write([0x0D])
        try await eventually { out.string.contains("In a real one, Claude Code answers here.") }
        let text = out.string
        #expect(text.contains("hi\r\n"))
        let working = try #require(text.range(of: osc(.working())))
        let done = try #require(text.range(of: osc(.done())))
        #expect(working.lowerBound < done.lowerBound)
        handle.terminate()
    }

    @Test func arrowKeysPrintNothing() async throws {
        let (handle, out, _) = try spawn(ScriptedPTYSpawner(timing: .instant), spec(try sandbox(), .zsh))
        try await eventually { out.string.contains("practice $ ") }
        handle.write([0x1B, 0x5B, 0x41, 0x1B, 0x4F, 0x44]) // ↑ (CSI A), ← (SS3 D)
        handle.write(Array("x".utf8))
        try await eventually { out.string.hasSuffix("x") }
        #expect(!out.string.contains("[A"))
        #expect(!out.string.contains("OD"))
        handle.terminate()
    }

    @Test func aLoneEscapeDoesNotSwallowTheNextKey() async throws {
        let (handle, out, _) = try spawn(ScriptedPTYSpawner(timing: .instant), spec(try sandbox(), .codex))
        try await eventually { out.string.contains("pretend Codex console") }
        handle.requestApproval()
        try await eventually { out.string.contains(osc(PracticeScript.requestStatus)) }
        handle.write([0x1B])
        handle.write(Array("1".utf8))
        try await eventually { out.string.contains(osc(.done("README.md updated"))) }
        handle.terminate()
    }

    @Test func aLoneEscapeBeforeTextKeepsTheText() async throws {
        let (handle, out, _) = try spawn(ScriptedPTYSpawner(timing: .instant), spec(try sandbox(), .zsh))
        try await eventually { out.string.contains("practice $ ") }
        handle.write([0x1B])
        handle.write(Array("hi".utf8))
        handle.write([0x0D])
        try await eventually { out.string.contains("This is a pretend terminal.") }
        #expect(out.string.contains("hi\r\n"))
        handle.terminate()
    }

    @Test func backspaceRemovesAWholeEmoji() async throws {
        let (handle, out, _) = try spawn(ScriptedPTYSpawner(timing: .instant), spec(try sandbox(), .zsh))
        try await eventually { out.string.contains("practice $ ") }
        handle.write(Array("a👍".utf8))
        handle.write([0x7F])
        handle.write([0x0D])
        try await eventually { out.string.contains("This is a pretend terminal.") }
        #expect(out.string.contains("\u{8} \u{8}"))
        handle.terminate()
    }

    @Test func multiLinePasteDuringAReplyDoesNotCrash() async throws {
        let (handle, out, _) = try spawn(ScriptedPTYSpawner(timing: PracticeTiming(think: 0.2, work: 0.2)), spec(try sandbox(), .claude))
        try await eventually { out.string.contains("pretend Claude Code console") }
        handle.write(Array("one\rtwo\rthree\r".utf8))
        try await eventually { out.string.components(separatedBy: "Claude Code answers here.").count == 2 }
        try await Task.sleep(for: .milliseconds(400))
        // "two" and "three" arrived while the first reply played and were dropped, as with an agent mid-turn.
        #expect(out.string.components(separatedBy: "Claude Code answers here.").count == 2)
        #expect(out.string.hasSuffix(PracticeScript.prompt(for: .claude)))
        handle.terminate()
    }

    @Test func codexAsksAndAnApprovalCompletes() async throws {
        let (handle, out, _) = try spawn(ScriptedPTYSpawner(timing: .instant), spec(try sandbox(), .codex))
        try await eventually { out.string.contains("pretend Codex console") }
        handle.requestApproval()
        try await eventually { out.string.contains(osc(PracticeScript.requestStatus)) }
        handle.write(Array("1".utf8))
        try await eventually { out.string.contains(osc(.done("README.md updated"))) }
        handle.terminate()
    }

    @Test func denyingAsksAgain() async throws {
        let (handle, out, _) = try spawn(ScriptedPTYSpawner(timing: .instant), spec(try sandbox(), .codex))
        try await eventually { out.string.contains("pretend Codex console") }
        handle.requestApproval()
        try await eventually { out.string.contains(osc(PracticeScript.requestStatus)) }
        handle.write(Array("2".utf8))
        try await eventually { out.string.components(separatedBy: osc(PracticeScript.requestStatus)).count == 3 }
        handle.terminate()
    }

    @Test func aRequestDuringAReplyWaitsForIt() async throws {
        let (handle, out, _) = try spawn(ScriptedPTYSpawner(timing: PracticeTiming(think: 0.2, work: 0.2)), spec(try sandbox(), .codex))
        try await eventually { out.string.contains("pretend Codex console") }
        handle.write(Array("go\r".utf8))
        handle.requestApproval()
        try await eventually { out.string.contains(osc(PracticeScript.requestStatus)) }
        let text = out.string
        #expect(try #require(text.range(of: "Codex would work on that here.")).lowerBound
                < (try #require(text.range(of: osc(PracticeScript.requestStatus)))).lowerBound)
        handle.terminate()
    }

    @Test func resumeIsReadFromTheLaunchArguments() async throws {
        let box = try sandbox()
        let (claude, out, _) = try spawn(ScriptedPTYSpawner(timing: .instant), spec(box, .claude, arguments: ["--resume", "abc", "-n", "x"]))
        try await eventually { out.string.contains("Resumed your last conversation.") }
        claude.terminate()
        let (codex, codexOut, _) = try spawn(ScriptedPTYSpawner(timing: .instant), spec(box, .codex, arguments: ["resume", "abc"]))
        try await eventually { codexOut.string.contains("Resumed your last conversation.") }
        codex.terminate()
    }

    @Test func terminateEndsItOnceAndSilencesIt() async throws {
        let (handle, out, exit) = try spawn(ScriptedPTYSpawner(timing: .instant), spec(try sandbox(), .zsh))
        try await eventually { out.string.contains("practice $ ") }
        handle.terminate()
        handle.terminate()
        #expect(try await exit.wait(timeout: 2) == 129)
        #expect(!handle.isRunning)
        let before = out.count
        handle.write(Array("late\r".utf8))
        try await Task.sleep(for: .milliseconds(100))
        #expect(out.count == before)
    }

    @Test func spawnerFindsTheLiveHandleOfAConsole() throws {
        let spawner = ScriptedPTYSpawner(timing: .instant)
        let id = UUID()
        let (handle, _, _) = try spawn(spawner, spec(try sandbox(), .codex, id: id))
        #expect(spawner.handle(for: id) === handle)
        handle.terminate()
        #expect(spawner.handle(for: id) == nil)
    }

    // MARK: Through the real controller and terminal

    @MainActor
    @Test func statusFlowsThroughTerminalHostLikeAnAgents() async throws {
        let box = try sandbox()
        let spawner = ScriptedPTYSpawner(timing: PracticeTiming(think: 0.2, work: 0.2))
        let host = TerminalHost()
        let record = ConsoleRecord(id: UUID(), agent: .codex, name: "practice-codex", colorDot: "#e8a33c",
                                   frame: BoardRect(x: 0, y: 0, w: 640, h: 420), cwd: box.projectPath, sessionId: nil,
                                   permissionMode: nil, createdAt: Date(), lastState: .ready)
        let controller = ConsoleController(record: record, environment: box.consoleEnvironment(base: [:]), spawner: spawner,
                                           output: host, matcher: RolloutMatcher())
        host.onProgramStatus = { [weak controller] update in controller?.handle(.programStatus(update)) }
        let seen = Box<[ConsoleState]>([])
        controller.onChange = { seen.value.append($0.status.state) }
        controller.start(.fresh)
        #expect(spawner.spawnedSpecs.count == 1)
        try #require(spawner.handle(for: record.id)).requestApproval()
        try await eventuallyMain { controller.status.state == .needsYou }
        controller.userInput(Array("1".utf8))
        try await eventuallyMain(timeout: 5) { controller.status.state == .ready && seen.value.contains(.working) }
        #expect(controller.status.detail == "README.md updated")
        controller.stop()
    }
}
