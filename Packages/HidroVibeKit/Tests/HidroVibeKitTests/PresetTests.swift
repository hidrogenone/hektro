// Packages/HidroVibeKit/Tests/HidroVibeKitTests/PresetTests.swift
import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Presets")
struct PresetTests {
    @Test func devHQIsAnOrchestratorAndThreeTeamsOfFour() {
        let p = PresetLibrary.devHQ
        #expect(p.name == "Dev HQ" && p.builtIn)
        #expect(p.teams.map(\.role) == [.frontend, .backend, .review])
        #expect(p.teams.allSatisfy { $0.seats.count == 4 && $0.seats.allSatisfy { $0.agent == .claude } })
        #expect(p.orchestrators == [PresetOrchestrator(name: "Orchestrator", teamIndexes: [0, 1, 2])])
    }

    @Test func captureKeepsTeamsSeatsAndOrchestratorLinks() {
        var ws = Workspace.new(name: "W", projectPath: "/p")
        let t1 = TeamRecord(id: UUID(), name: "Backend", role: .backend, frame: BoardRect(x: 0, y: 0, w: 1, h: 1), createdAt: Date())
        let t2 = TeamRecord(id: UUID(), name: "Docs", role: .docs, frame: BoardRect(x: 0, y: 0, w: 1, h: 1), createdAt: Date())
        func console(_ agent: AgentKind, _ team: UUID?, _ mode: PermissionMode? = nil) -> ConsoleRecord {
            var r = ConsoleRecord(id: UUID(), agent: agent, name: "x", colorDot: "#fff", frame: BoardRect(x: 0, y: 0, w: 1, h: 1),
                                  cwd: "/p", sessionId: "s", permissionMode: mode, createdAt: Date(), lastState: .ready)
            r.teamId = team
            return r
        }
        ws.teams = [t1, t2]
        ws.consoles = [console(.claude, t1.id, .acceptEdits), console(.codex, t1.id), console(.claude, t2.id), console(.zsh, nil)]
        ws.orchestrators = [OrchestratorRecord(id: UUID(), name: "Boss", frame: BoardRect(x: 0, y: 0, w: 1, h: 1),
                                               linkedTeamIds: [t2.id], linkedConsoleIds: [], log: [])]
        let p = PresetLibrary.capture(name: "Mine", workspace: ws)
        #expect(p.teams == [PresetTeam(name: "Backend", role: .backend, seats: [TeamSeat(agent: .claude, permissionMode: .acceptEdits),
                                                                                TeamSeat(agent: .codex, permissionMode: nil)]),
                            PresetTeam(name: "Docs", role: .docs, seats: [TeamSeat(agent: .claude, permissionMode: nil)])])
        #expect(p.orchestrators == [PresetOrchestrator(name: "Boss", teamIndexes: [1])])
        #expect(!p.builtIn)
    }

    @Test func storeSavesLoadsAndDeletesButKeepsBuiltIns() throws {
        let store = PresetStore(root: try makeTempDir())
        #expect(store.load().map(\.name) == ["Dev HQ"])
        let mine = PresetRecord(id: UUID(), name: "Mine", teams: [], orchestrators: [], builtIn: false)
        try store.save(mine)
        #expect(store.load().map(\.name) == ["Dev HQ", "Mine"])
        try store.delete(mine.id)
        try store.delete(PresetLibrary.devHQ.id) // built-ins cannot be deleted: no-op
        #expect(store.load().map(\.name) == ["Dev HQ"])
    }

    @Test func aCorruptFileStillGivesTheBuiltIns() throws {
        let root = try makeTempDir()
        try "{not json".write(to: root.appendingPathComponent("presets.json"), atomically: true, encoding: .utf8)
        #expect(PresetStore(root: root).load().map(\.name) == ["Dev HQ"])
    }

    @Test func savingKeepsEntriesFromANewerBuild() throws {
        let root = try makeTempDir()
        let a = PresetRecord(id: UUID(), name: "A", teams: [], orchestrators: [], builtIn: false)
        let b = PresetRecord(id: UUID(), name: "B", teams: [], orchestrators: [], builtIn: false)
        let store = PresetStore(root: root)
        try store.save(a); try store.save(b)
        let file = root.appendingPathComponent("presets.json")
        var list = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [Any])
        let future: [String: Any] = ["id": UUID().uuidString, "name": "Future", "builtIn": false, "orchestrators": [],
                                     "teams": [["name": "Q", "role": "quantum-team", "seats": []]]]
        list.append(future)
        try JSONSerialization.data(withJSONObject: list).write(to: file)
        #expect(store.load().map(\.name) == ["Dev HQ", "A", "B"])
        try store.save(PresetRecord(id: UUID(), name: "New", teams: [], orchestrators: [], builtIn: false))
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.contains("quantum-team") && text.contains("Future"))
        #expect(store.load().map(\.name) == ["Dev HQ", "A", "B", "New"])
        try store.delete(a.id)
        #expect(try String(contentsOf: file, encoding: .utf8).contains("quantum-team"))
    }

    @Test func savingOverACorruptFileBacksItUpFirst() throws {
        let root = try makeTempDir()
        let file = root.appendingPathComponent("presets.json")
        try "{not json".write(to: file, atomically: true, encoding: .utf8)
        let store = PresetStore(root: root)
        try store.save(PresetRecord(id: UUID(), name: "New", teams: [], orchestrators: [], builtIn: false))
        let backups = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("presets.json.bak-") }
        #expect(backups.count == 1)
        #expect(try String(contentsOf: root.appendingPathComponent(backups[0]), encoding: .utf8) == "{not json")
        #expect(store.load().map(\.name) == ["Dev HQ", "New"])
    }
}
