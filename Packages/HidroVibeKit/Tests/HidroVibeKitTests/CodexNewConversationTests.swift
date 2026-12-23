import Foundation
import Testing
@testable import HidroVibeKit

@MainActor
@Suite("Codex /new", .serialized)
struct CodexNewConversationTests {
    let helpers = ConsoleControllerTests()

    func writeRollout(id: String, cwd: URL, root: URL) throws {
        let day = root.appendingPathComponent("2026/10/13", isDirectory: true)
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        let started = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        try (#"{"type":"session_meta","payload":{"id":"\#(id)","session_id":"\#(id)","cwd":"\#(cwd.path)","source":"cli"}}"#
            + "\n" + #"{"timestamp":"\#(started)","type":"event_msg","payload":{"type":"task_started"}}"# + "\n")
            .write(to: day.appendingPathComponent("rollout-2026-10-13T10-00-00-\(id).jsonl"), atomically: true, encoding: .utf8)
    }

    @Test func slashNewBindsTheNextConversation() async throws {
        let root = try makeTempDir(), cwd = try makeTempDir()
        let (controller, _, _) = try helpers.make(helpers.record(.codex, cwd: cwd.path), env: try helpers.environment(codexRoot: root))
        controller.start(.fresh)
        controller.userInput(Array("first task\r".utf8))
        try writeRollout(id: "A1", cwd: cwd, root: root)
        try await eventuallyMain(timeout: 5) { controller.record.sessionId == "A1" }

        controller.userInput(Array("/new".utf8))
        controller.userInput([0x0D])
        #expect(controller.record.sessionId == nil)

        try await Task.sleep(for: .milliseconds(1100)) // a creation time clearly after the /new
        controller.userInput(Array("second task\r".utf8))
        try writeRollout(id: "B2", cwd: cwd, root: root)
        try await eventuallyMain(timeout: 5) { controller.record.sessionId == "B2" }
        controller.stop()
    }

    @Test func editedLineStillCountsAndOtherLinesDoNot() async throws {
        let root = try makeTempDir(), cwd = try makeTempDir()
        let (controller, _, _) = try helpers.make(helpers.record(.codex, cwd: cwd.path), env: try helpers.environment(codexRoot: root))
        controller.start(.fresh)
        controller.userInput(Array("task\r".utf8))
        try writeRollout(id: "A1", cwd: cwd, root: root)
        try await eventuallyMain(timeout: 5) { controller.record.sessionId == "A1" }

        controller.userInput(Array("say /new\r".utf8))
        #expect(controller.record.sessionId == "A1")
        controller.userInput(Array("/news\r".utf8))
        #expect(controller.record.sessionId == "A1")
        controller.userInput(Array("/nex".utf8) + [0x7F] + Array("w\r".utf8))
        #expect(controller.record.sessionId == nil)
        controller.stop()
    }

    @Test func lateEventsFromTheOldTailDoNotRestoreTheOldId() async throws {
        let root = try makeTempDir(), cwd = try makeTempDir()
        let (controller, _, _) = try helpers.make(helpers.record(.codex, cwd: cwd.path), env: try helpers.environment(codexRoot: root))
        controller.start(.fresh)
        controller.userInput(Array("task\r".utf8))
        try writeRollout(id: "A1", cwd: cwd, root: root)
        try await eventuallyMain(timeout: 5) { controller.record.sessionId == "A1" }

        controller.userInput(Array("/new\r".utf8))
        let file = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.first { $0.lastPathComponent.hasSuffix("A1.jsonl") })
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        let now = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        try handle.write(contentsOf: Data((#"{"timestamp":"\#(now)","type":"event_msg","payload":{"type":"task_started"}}"# + "\n").utf8))
        try handle.close()
        try await Task.sleep(for: .milliseconds(1000))
        #expect(controller.record.sessionId == nil)
        controller.stop()
    }

    @Test func exitAfterSlashNewKeepsTheCardUnbound() async throws {
        let root = try makeTempDir(), cwd = try makeTempDir()
        let (controller, spawner, _) = try helpers.make(helpers.record(.codex, cwd: cwd.path), env: try helpers.environment(codexRoot: root))
        controller.start(.fresh)
        controller.userInput(Array("task\r".utf8))
        try writeRollout(id: "A1", cwd: cwd, root: root)
        try await eventuallyMain(timeout: 5) { controller.record.sessionId == "A1" }

        controller.userInput(Array("/new\r".utf8))
        spawner.ptys[0].finish(0)
        try await eventuallyMain(timeout: 5) { !controller.isRunning }
        try await Task.sleep(for: .milliseconds(200))
        #expect(controller.record.sessionId == nil)
    }

    // Final review F4: `/new` mid-turn resets the card to ready, but no turn finished.
    @Test func slashNewMidTurnIsNotAFinish() throws {
        let root = try makeTempDir(), cwd = try makeTempDir()
        let (controller, _, _) = try helpers.make(helpers.record(.codex, cwd: cwd.path), env: try helpers.environment(codexRoot: root))
        var finished = 0
        controller.onFinished = { _ in finished += 1 }
        controller.start(.fresh)
        controller.handle(.codexLog(.taskStarted))
        #expect(controller.status.state == .working)
        controller.userInput(Array("/new\r".utf8))
        #expect(controller.status.state == .ready)
        #expect(finished == 0)
        controller.stop()
    }

    @Test func claudeConsolesIgnoreSlashNew() throws {
        let (controller, _, _) = try helpers.make(helpers.record(.claude))
        controller.start(.fresh)
        let id = controller.record.sessionId
        controller.userInput(Array("/new\r".utf8))
        #expect(controller.record.sessionId == id)
        controller.stop()
    }
}
