// Packages/HidroVibeKit/Tests/HidroVibeKitTests/HandoffTests.swift
import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Handoff", .serialized)
struct HandoffTests {
    static let claudeLines = [
        #"{"type":"user","message":{"role":"user","content":"Fix the login bug"}}"#,
        #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"thinking","thinking":"hmm"},{"type":"text","text":"Looking at auth.ts"}]}}"#,
        #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","name":"Read","input":{}}]}}"#,
        #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"file text"}]}}"#,
        #"{"type":"user","isMeta":true,"message":{"role":"user","content":[{"type":"text","text":"Caveat: meta"}]}}"#,
        #"{"type":"user","message":{"role":"user","content":"<command-name>/clear</command-name>"}}"#,
        #"{"type":"user","isSidechain":true,"message":{"role":"user","content":"subagent prompt"}}"#,
        #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Fixed: token expiry used < not <="}]}}"#,
        "not json at all",
    ].joined(separator: "\n")

    static let codexLines = [
        #"{"type":"session_meta","payload":{"id":"T1"}}"#,
        #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"<environment_context>cwd</environment_context>"}]}}"#,
        #"{"type":"response_item","payload":{"type":"message","role":"developer","content":[{"type":"input_text","text":"skills"}]}}"#,
        ##"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"# AGENTS.md instructions for /x\n\n<INSTRUCTIONS>"}]}}"##,
        #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"Add a cache"}]}}"#,
        #"{"type":"response_item","payload":{"type":"function_call","name":"shell"}}"#,
        #"{"type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"Cache added in store.ts"}]}}"#,
    ].joined(separator: "\n")

    @Test func claudeDigestKeepsOnlyRealTurns() {
        let turns = TranscriptDigest.claudeTurns(jsonl: Data(Self.claudeLines.utf8))
        #expect(turns == [DigestTurn(role: .user, text: "Fix the login bug"),
                          DigestTurn(role: .assistant, text: "Looking at auth.ts"),
                          DigestTurn(role: .assistant, text: "Fixed: token expiry used < not <=")])
    }

    @Test func codexDigestSkipsInjectedContext() {
        let turns = TranscriptDigest.codexTurns(jsonl: Data(Self.codexLines.utf8))
        #expect(turns == [DigestTurn(role: .user, text: "Add a cache"), DigestTurn(role: .assistant, text: "Cache added in store.ts")])
    }

    @Test func trimmingKeepsTheNewestTurnsUnderTheLimits() {
        let many = (0..<30).map { DigestTurn(role: .user, text: "turn \($0)") }
        let kept = TranscriptDigest.trimmed(many)
        #expect(kept.count == 20)
        #expect(kept.first?.text == "turn 10")
        let huge = [DigestTurn(role: .user, text: "old"), DigestTurn(role: .assistant, text: String(repeating: "x", count: 40_000))]
        let cut = TranscriptDigest.trimmed(huge)
        #expect(cut.map(\.text).joined().count <= TranscriptDigest.maxCharacters)
        #expect(cut.last?.text.hasSuffix("x") == true)
    }

    @Test func mechanicalBriefListsTheLastRequestsAndFiles() {
        let turns = [DigestTurn(role: .user, text: "one"), DigestTurn(role: .assistant, text: "ok"),
                     DigestTurn(role: .user, text: "two"), DigestTurn(role: .user, text: "three"), DigestTurn(role: .user, text: "four")]
        let brief = HandoffBrief.mechanical(turns: turns, diffStat: " a.swift | 2 +-", sourceName: "Ada", sourceAgent: .claude,
                                            reason: "claude is not logged in")
        #expect(brief.hasPrefix("Handoff from Ada (Claude Code) — no summary (claude is not logged in)."))
        #expect(brief.contains("1. two\n2. three\n3. four"))
        #expect(brief.contains("a.swift | 2 +-"))
    }

    @Test func aiBriefIsUsedAndFailureFallsBack() async throws {
        let ok = try AgentRunnerTests().runner("claude-ok")
        // The fake answers {"met":true,"reason":"ok"} — not a brief: the fallback must kick in with a reason.
        let fallback = await HandoffBrief.make(runner: ok, brain: .claude, turns: [DigestTurn(role: .user, text: "do x")],
                                               gitStatus: "", diffStat: "", sourceName: "Ada", sourceAgent: .claude)
        #expect(fallback.hasPrefix("Handoff from Ada (Claude Code) — no summary (the answer was not in the expected format)."))
    }

    @Test func gitSummaryOfANonRepoIsEmpty() async throws {
        let summary = await HandoffBrief.gitSummary(projectPath: try makeTempDir().path)
        #expect(summary.status.isEmpty && summary.diffStat.isEmpty)
    }

    @Test func findsTheClaudeTranscriptInAnyProjectFolder() throws {
        let projects = try makeTempDir()
        let folder = projects.appendingPathComponent("-Users-me-myproject")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "{}".write(to: folder.appendingPathComponent("S1.jsonl"), atomically: true, encoding: .utf8)
        #expect(TranscriptDigest.claudeTranscript(sessionId: "S1", projectsDir: projects)?.lastPathComponent == "S1.jsonl")
        #expect(TranscriptDigest.claudeTranscript(sessionId: "S2", projectsDir: projects) == nil)
    }

    @Test func tailDataStartsAtALineBoundaryAndRespectsTheLimit() throws {
        let file = try makeTempDir().appendingPathComponent("t.jsonl")
        let lines = (0..<200).map { "{\"n\":\($0)}" }
        try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        let data = TranscriptDigest.tailData(of: file, maxBytes: 100)
        #expect(data.count <= 100)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.hasPrefix("{"))
        #expect(text.hasSuffix("{\"n\":199}\n"))
        #expect(text.split(separator: "\n").allSatisfy { $0.hasPrefix("{") && $0.hasSuffix("}") })
        #expect(TranscriptDigest.tailData(of: file, maxBytes: 1_000_000).count == (lines.joined(separator: "\n") + "\n").utf8.count)
        #expect(TranscriptDigest.tailData(of: file.appendingPathExtension("x"), maxBytes: 10).isEmpty)
    }
}
