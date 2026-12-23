// Packages/HidroVibeKit/Tests/HidroVibeKitTests/AgentRunnerTests.swift
import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Agent runner", .serialized)
struct AgentRunnerTests {
    /// A stand-in for both CLIs; FAKE_AGENT_MODE picks the behaviour.
    static let script = #"""
    #!/bin/sh
    out=""
    prev=""
    for a in "$@"; do
      if [ "$prev" = "-o" ]; then out="$a"; fi
      prev="$a"
    done
    if [ "$FAKE_AGENT_MODE" != noread ]; then stdin="$(cat)"; fi
    if [ -n "$FAKE_ARGS_FILE" ]; then printf '%s\n' "$@" > "$FAKE_ARGS_FILE"; printf '%s' "$stdin" > "$FAKE_ARGS_FILE.stdin"; fi
    case "$FAKE_AGENT_MODE" in
      brain-actions) printf '%s' '{"type":"result","is_error":false,"result":"","structured_output":{"kind":"actions","actions":[{"type":"stop","agent":null,"count":null,"team":null,"name":null,"role":null,"targets":["Zed"],"text":null,"from":null,"to":null},{"type":"pause","agent":null,"count":null,"team":null,"name":null,"role":null,"targets":["Ada"],"text":null,"from":null,"to":null}]}}' ;;
      claude-ok) printf '%s' '{"type":"result","is_error":false,"result":"","structured_output":{"met":true,"reason":"ok"}}' ;;
      claude-text) printf '%s' '{"type":"result","is_error":false,"result":"{\"met\":false,\"reason\":\"no\"}"}' ;;
      claude-error) printf '%s' '{"type":"result","is_error":true,"result":"API Error: overloaded"}' ;;
      codex-ok) printf '%s' '{"met":true,"reason":"tests pass"}' > "$out" ;;
      garbage) printf 'hello' ;;
      exit) echo "boom" >&2; exit 3 ;;
      nologin) echo "Not logged in · Please run /login"; exit 1 ;;
      hang) sleep 30 ;;
      noread) sleep 30 ;;
      lingering) printf '%s' '{"type":"result","is_error":false,"result":"","structured_output":{"met":true,"reason":"ok"}}'; sleep 30 & ;;
      claude-login-word) printf '%s' '{"type":"result","is_error":false,"result":"","structured_output":{"met":false,"reason":"codex login flow is not implemented"}}' ;;
    esac
    """#

    func fakeBin() throws -> URL {
        let bin = try makeTempDir()
        for name in ["claude", "codex"] {
            let url = bin.appendingPathComponent(name)
            try Self.script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return bin
    }

    func runner(_ mode: String, extra: [String: String] = [:]) throws -> AgentRunner {
        AgentRunner(searchPath: try fakeBin().path + ":/usr/bin:/bin", baseEnvironment: ["FAKE_AGENT_MODE": mode].merging(extra) { $1 })
    }

    func request(_ agent: BrainAgent, readsRepository: Bool = false, timeout: Duration = .seconds(10)) throws -> AgentRunRequest {
        AgentRunRequest(agent: agent, systemPrompt: "You judge.", prompt: "Is it done?",
                        schema: #"{"type":"object","properties":{"met":{"type":"boolean"},"reason":{"type":"string"}},"required":["met","reason"]}"#,
                        cwd: try makeTempDir(), readsRepository: readsRepository, timeout: timeout)
    }

    func object(_ result: Result<Data, AgentRunError>) throws -> [String: Any] {
        let data = try result.get()
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func claudeStructuredOutputIsReturned() async throws {
        let result = try await runner("claude-ok").run(request(.claude))
        #expect(try object(result)["met"] as? Bool == true)
    }

    @Test func practiceCannotExecuteEitherInstalledAgent() async throws {
        let args = try makeTempDir().appendingPathComponent("executed")
        let r = AgentRunner(searchPath: try fakeBin().path + ":/usr/bin:/bin",
                            baseEnvironment: ["FAKE_AGENT_MODE": "claude-ok", "FAKE_ARGS_FILE": args.path],
                            allowsProcessExecution: false)
        for agent in BrainAgent.allCases {
            let result = try await r.run(request(agent))
            #expect(result == .failure(.failed(code: 126, message: "Automation is unavailable on the practice board.")))
            #expect(!FileManager.default.fileExists(atPath: args.path))
        }
    }

    @Test func claudeResultTextIsParsedWhenNoStructuredOutput() async throws {
        let result = try await runner("claude-text").run(request(.claude))
        #expect(try object(result)["reason"] as? String == "no")
    }

    @Test func claudeErrorResultIsAFailure() async throws {
        let result = try await runner("claude-error").run(request(.claude))
        #expect(result == .failure(.failed(code: 0, message: "API Error: overloaded")))
    }

    @Test func codexAnswerComesFromTheOutputFile() async throws {
        let result = try await runner("codex-ok").run(request(.codex))
        #expect(try object(result)["reason"] as? String == "tests pass")
    }

    @Test func garbageExitNoLoginAndMissingBinary() async throws {
        #expect(try await runner("garbage").run(request(.claude)) == .failure(.invalidOutput("hello")))
        #expect(try await runner("exit").run(request(.claude)) == .failure(.failed(code: 3, message: "boom")))
        if case .failure(.notLoggedIn) = try await runner("nologin").run(request(.claude)) {} else { Issue.record("expected notLoggedIn") }
        let empty = AgentRunner(searchPath: try makeTempDir().path, baseEnvironment: [:])
        #expect(try await empty.run(request(.codex)) == .failure(.binaryMissing("codex")))
    }

    @Test func aHungAgentIsKilledAtTheTimeout() async throws {
        let start = Date()
        let result = try await runner("hang").run(request(.claude, timeout: .seconds(1)))
        #expect(result == .failure(.timedOut))
        #expect(Date().timeIntervalSince(start) < 6)
    }

    @Test func promptGoesOnStdinAndToolsAreClosedOrReadOnly() async throws {
        let argsFile = try makeTempDir().appendingPathComponent("args").path
        _ = try await runner("claude-ok", extra: ["FAKE_ARGS_FILE": argsFile]).run(request(.claude))
        let args = try String(contentsOfFile: argsFile, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(args.starts(with: ["-p", "--safe-mode", "--no-session-persistence", "--model", "haiku"]))
        #expect(args.contains("--json-schema") && args.contains("--system-prompt"))
        #expect(Array(args.suffix(3)) == ["--tools", "", ""] || Array(args.suffix(2)) == ["--tools", ""])
        #expect(try String(contentsOfFile: argsFile + ".stdin", encoding: .utf8) == "Is it done?")

        _ = try await runner("claude-ok", extra: ["FAKE_ARGS_FILE": argsFile]).run(request(.claude, readsRepository: true))
        let readOnly = try String(contentsOfFile: argsFile, encoding: .utf8)
        #expect(readOnly.contains("--tools\nRead\nGlob\nGrep"))

        _ = try await runner("codex-ok", extra: ["FAKE_ARGS_FILE": argsFile]).run(request(.codex))
        let codex = try String(contentsOfFile: argsFile, encoding: .utf8)
        // `notify=[]`: the user's own notify program must not run (or hold our pipes) for a brain call.
        #expect(codex.hasPrefix("exec\n-c\nnotify=[]\n--ephemeral\n--skip-git-repo-check\n--sandbox\nread-only\n--output-schema\n"))
        #expect(codex.hasSuffix("-\n"))
        #expect(try String(contentsOfFile: argsFile + ".stdin", encoding: .utf8) == "You judge.\n\nIs it done?")
    }

    @Test func aValidAnswerMentioningLoginIsNotALoginError() async throws {
        let result = try await runner("claude-login-word").run(request(.claude))
        #expect(try object(result)["reason"] as? String == "codex login flow is not implemented")
    }

    @Test func anAgentThatNeverReadsStdinStillTimesOut() async throws {
        let big = String(repeating: "x", count: 200_000)
        var req = try request(.claude, timeout: .seconds(1))
        req.prompt = big
        let start = Date()
        let result = await (try runner("noread")).run(req)
        #expect(result == .failure(.timedOut))
        #expect(Date().timeIntervalSince(start) < 6)
    }

    // Final review F6: a helper the agent started (e.g. a notify program) keeps stdout open after it exits.
    @Test func aHelperHoldingThePipesDoesNotHoldTheAnswer() async throws {
        let start = Date()
        let result = try await runner("lingering").run(request(.claude, timeout: .seconds(20)))
        #expect(try object(result)["reason"] as? String == "ok")
        #expect(Date().timeIntervalSince(start) < 6)
    }

    @Test func cancellingTheCallerKillsTheChildAndReturns() async throws {
        let r = try runner("hang"), req = try request(.claude, timeout: .seconds(30))
        let start = Date()
        let task = Task { await r.run(req) }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        let result = await task.value
        #expect(result == .failure(.timedOut))
        #expect(Date().timeIntervalSince(start) < 3)
    }
}
