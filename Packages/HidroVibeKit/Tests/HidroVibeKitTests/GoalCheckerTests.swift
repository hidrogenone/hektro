import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Goal checks", .serialized)
struct GoalCheckerTests {
    func checker(mode: String = "claude-ok", timeout: Duration = .seconds(600)) throws -> GoalChecker {
        let runner = try AgentRunnerTests().runner(mode)
        return GoalChecker(runner: runner, commandTimeout: timeout)
    }

    @Test func commandExitZeroMeetsTheGoal() async throws {
        let project = try makeTempDir()
        try "x".write(to: project.appendingPathComponent("done"), atomically: true, encoding: .utf8)
        let verdict = try await checker().check(.commandPasses("test -f done"), projectPath: project.path, brain: .claude)
        #expect(verdict == .met("`test -f done` succeeded"))
    }

    @Test func practiceCannotExecuteShellGoalsOrAgentJudges() async throws {
        let dir = try makeTempDir()
        let args = dir.appendingPathComponent("agent-executed")
        let runner = AgentRunner(searchPath: try AgentRunnerTests().fakeBin().path + ":/usr/bin:/bin",
                                 baseEnvironment: ["FAKE_AGENT_MODE": "claude-ok", "FAKE_ARGS_FILE": args.path],
                                 allowsProcessExecution: false)
        let checker = GoalChecker(runner: runner)
        for goal in [LoopGoal.commandPasses("touch shell-executed"), .agentJudges("Done?")] {
            let verdict = await checker.check(goal, projectPath: dir.path, brain: .claude)
            #expect(verdict == .failed("Automation is unavailable on the practice board."))
        }
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("shell-executed").path))
        #expect(!FileManager.default.fileExists(atPath: args.path))
    }

    @Test func commandFailureIsNotMetWithTheLastLine() async throws {
        let verdict = try await checker().check(.commandPasses("echo first; echo 'last line'; exit 2"),
                                                projectPath: try makeTempDir().path, brain: .claude)
        #expect(verdict == .notMet("`echo first; echo 'last line'; exit 2` exited with 2: last line"))
    }

    @Test func aSlowCommandTimesOutAsAFailedCheck() async throws {
        let verdict = try await checker(timeout: .seconds(1)).check(.commandPasses("sleep 20"), projectPath: try makeTempDir().path, brain: .claude)
        #expect(verdict == .failed("`sleep 20` took longer than the time limit"))
    }

    @Test func aGrandchildHoldingThePipeDoesNotBlockTheTimeout() async throws {
        let start = ContinuousClock.now
        let verdict = try await checker(timeout: .seconds(1)).check(.commandPasses("sleep 8 & sleep 20"), projectPath: try makeTempDir().path, brain: .claude)
        #expect(verdict == .failed("`sleep 8 & sleep 20` took longer than the time limit"))
        #expect(ContinuousClock.now - start < .seconds(6))
    }

    @Test func cancellingTheCallerStopsTheCommand() async throws {
        let c = try checker()
        let dir = try makeTempDir().path
        let task = Task { await c.check(.commandPasses("sleep 20"), projectPath: dir, brain: .claude) }
        try await Task.sleep(for: .milliseconds(200))
        let start = ContinuousClock.now
        task.cancel()
        let verdict = await task.value
        #expect(verdict == .failed("the goal check was cancelled"))
        #expect(ContinuousClock.now - start < .seconds(4))
    }

    @Test func hugeOutputKeepsOnlyTheTailAndStillReportsTheLastLine() async throws {
        let cmd = "head -c 5000000 /dev/zero | tr '\\0' 'x'; echo; echo done; exit 1"
        let verdict = try await checker().check(.commandPasses(cmd), projectPath: try makeTempDir().path, brain: .claude)
        guard case .notMet(let text) = verdict else { Issue.record("expected notMet, got \(verdict)"); return }
        #expect(text.hasSuffix(": done"))
    }

    @Test func collectorNeverStoresMoreThanItsCap() async throws {
        let pipe = Pipe()
        let collector = GoalChecker.OutputCollector(pipe.fileHandleForReading)
        let writer = pipe.fileHandleForWriting
        let block = Data(repeating: 0x78, count: 100_000)
        for _ in 0..<30 { writer.write(block) }
        writer.write(Data("tail\n".utf8))
        try writer.close()
        while !collector.isFinished { try await Task.sleep(for: .milliseconds(10)) }
        #expect(collector.peakStoredBytes <= GoalChecker.OutputCollector.cap)
        #expect(collector.snapshot.count <= GoalChecker.OutputCollector.cap)
        #expect(String(decoding: collector.snapshot, as: UTF8.self).hasSuffix("tail\n"))
    }

    @Test func judgeVerdictsAndFailures() async throws {
        #expect(try await checker(mode: "claude-ok").check(.agentJudges("Done?"), projectPath: try makeTempDir().path, brain: .claude) == .met("ok"))
        #expect(try await checker(mode: "claude-text").check(.agentJudges("Done?"), projectPath: try makeTempDir().path, brain: .claude) == .notMet("no"))
        #expect(try await checker(mode: "nologin").check(.agentJudges("Done?"), projectPath: try makeTempDir().path, brain: .claude)
                == .failed("claude is not logged in"))
    }

    @Test func emptyCommandIsAFailedCheck() async throws {
        #expect(try await checker().check(.commandPasses("   "), projectPath: "/tmp", brain: .claude) == .failed("the goal command is empty"))
    }
}
