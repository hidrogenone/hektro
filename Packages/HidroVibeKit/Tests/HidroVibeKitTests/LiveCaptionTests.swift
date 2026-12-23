import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Live caption")
struct LiveCaptionTests {
    private func claudeLine(_ role: String, _ text: String) -> String {
        let object: [String: Any] = ["type": role, "message": ["role": role, "content": text]]
        return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private func projects(sessionId: String, lines: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-live-caption-\(UUID())")
        let folder = root.appendingPathComponent("-Users-someone-project")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: folder.appendingPathComponent("\(sessionId).jsonl"))
        return root
    }

    @Test func theNewestUserTurnIsTheCaption() {
        let turns = [DigestTurn(role: .user, text: "fix the login"), DigestTurn(role: .assistant, text: "done"),
                     DigestTurn(role: .user, text: "now add\n  the   tests"), DigestTurn(role: .assistant, text: "on it")]
        #expect(LiveCaption.line(from: turns) == "now add the tests")
    }

    @Test func aLongPromptIsCutWithAnEllipsis() throws {
        let line = try #require(LiveCaption.line(from: [DigestTurn(role: .user, text: String(repeating: "word ", count: 80))], limit: 40))
        #expect(line.count <= 40)
        #expect(line.hasSuffix("…"))
        #expect(!line.contains(" …"))
    }

    @Test func aShortGoAheadKeepsTheTaskBeforeIt() {
        let turns = [DigestTurn(role: .user, text: "make the live pill open a list of terminals"),
                     DigestTurn(role: .assistant, text: "Shall I?"), DigestTurn(role: .user, text: "go ahead")]
        #expect(LiveCaption.line(from: turns) == "make the live pill open a list of terminals → go ahead")
        // Nothing longer before it: the go-ahead is all there is.
        #expect(LiveCaption.line(from: [DigestTurn(role: .user, text: "yes")]) == "yes")
        let long = [DigestTurn(role: .user, text: String(repeating: "task ", count: 60)), DigestTurn(role: .user, text: "ok")]
        let line = LiveCaption.line(from: long, limit: 60)
        #expect(line?.count ?? 0 <= 60)
        #expect(line?.hasSuffix("… → ok") == true)
    }

    @Test func anInterruptOrACompactSummaryIsNotTheTask() {
        let turns = [DigestTurn(role: .user, text: "This session is being continued from a previous conversation…"),
                     DigestTurn(role: .user, text: "rebuild the importer for the new format"),
                     DigestTurn(role: .assistant, text: "working"), DigestTurn(role: .user, text: "[Request interrupted by user]")]
        #expect(LiveCaption.line(from: turns) == "rebuild the importer for the new format")
        #expect(LiveCaption.line(from: [DigestTurn(role: .user, text: "[Request interrupted by user for tool use]")]) == nil)
    }

    @Test func theCacheParsesAFileOnlyWhenItChanged() throws {
        let root = try projects(sessionId: "abc", lines: [claudeLine("user", "the first task of the day")])
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = LiveCaptionCache()
        #expect(cache.caption(agent: .claude, sessionId: "abc", claudeProjectsDir: root) == "the first task of the day")
        #expect(cache.caption(agent: .claude, sessionId: "abc", claudeProjectsDir: root) == "the first task of the day")
        #expect(cache.parses == 1)
        let file = root.appendingPathComponent("-Users-someone-project/abc.jsonl")
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((claudeLine("user", "and now the second task") + "\n").utf8))
        try handle.close()
        #expect(cache.caption(agent: .claude, sessionId: "abc", claudeProjectsDir: root) == "and now the second task")
        #expect(cache.parses == 2)
        #expect(cache.caption(agent: .zsh, sessionId: "abc", claudeProjectsDir: root) == nil)
        #expect(cache.caption(agent: .claude, sessionId: "missing", claudeProjectsDir: root) == nil)
    }

    @Test func noUserTurnMeansNoCaption() {
        #expect(LiveCaption.line(from: []) == nil)
        #expect(LiveCaption.line(from: [DigestTurn(role: .assistant, text: "hello")]) == nil)
    }

    @Test func readsAClaudeConversationFromDisk() throws {
        let root = try projects(sessionId: "abc", lines: [claudeLine("user", "first task"), claudeLine("assistant", "ok"),
                                                         claudeLine("user", "<command-name>/clear</command-name>"),
                                                         claudeLine("user", "second task"), claudeLine("assistant", "working")])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(LiveCaption.read(agent: .claude, sessionId: "abc", claudeProjectsDir: root) == "second task")
        #expect(LiveCaption.read(agent: .claude, sessionId: "missing", claudeProjectsDir: root) == nil)
        #expect(LiveCaption.read(agent: .claude, sessionId: nil, claudeProjectsDir: root) == nil)
        #expect(LiveCaption.read(agent: .zsh, sessionId: "abc", claudeProjectsDir: root) == nil)
    }

    @Test func aPromptBuriedUnderToolOutputIsStillFound() throws {
        // More assistant output after the prompt than the first tail holds.
        let filler = claudeLine("assistant", String(repeating: "x", count: 4000))
        let lines = [claudeLine("user", "the buried task")] + Array(repeating: filler, count: 200)
        let root = try projects(sessionId: "big", lines: lines)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(LiveCaption.read(agent: .claude, sessionId: "big", claudeProjectsDir: root) == "the buried task")
    }
}
