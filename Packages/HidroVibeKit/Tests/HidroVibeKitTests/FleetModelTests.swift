import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Fleet model on disk")
struct FleetModelTests {
    let t0 = Date(timeIntervalSince1970: 1_760_000_000)

    func sample() -> Workspace {
        var ws = Workspace.new(name: "Workspace 1", projectPath: "/p")
        let team = TeamRecord(id: UUID(), name: "Backend", role: .backend,
                              frame: BoardRect(x: 0, y: 0, w: 1400, h: 950), createdAt: t0)
        var console = ConsoleRecord(id: UUID(), agent: .claude, name: "Mila", colorDot: "#e8a33c",
                                    frame: BoardRect(x: 20, y: 54, w: 640, h: 420), cwd: "/p", sessionId: nil,
                                    permissionMode: nil, createdAt: t0, lastState: .ready)
        console.teamId = team.id
        var orchestrator = OrchestratorRecord(id: UUID(), name: "Orchestrator", frame: BoardRect(x: -400, y: 0, w: 320, h: 420),
                                              linkedTeamIds: [team.id], linkedConsoleIds: [], log: [])
        orchestrator.appendLog(OrchestratorLogLine(at: t0, kind: .you, text: "say hi"))
        let loop = LoopRecord(id: UUID(), name: "Test guard", instruction: "Run the tests and fix failures.",
                              trigger: .schedule(minutes: 30), target: .team(team.id),
                              stop: LoopStop(afterRuns: 10, afterMinutes: nil, goal: .commandPasses("swift test")),
                              keepRunningInOtherTabs: false, enabled: true, runs: 2, startedAt: t0,
                              lastRunAt: t0, lastResult: "Run 2 · sent 1", consecutiveCheckFailures: 0, createdAt: t0)
        ws.consoles = [console]
        ws.teams = [team]
        ws.orchestrators = [orchestrator]
        ws.loops = [loop]
        // ISO-8601 on disk drops sub-second precision; a whole-second stamp keeps the round trip exact.
        ws.savedAt = t0
        return ws
    }

    @Test func roundTripsTeamsOrchestratorsAndLoops() throws {
        let ws = sample()
        let data = try WorkspaceStore.encoder.encode(ws)
        let back = try WorkspaceStore.decoder.decode(Workspace.self, from: data)
        #expect(back == ws)
        #expect(back.consoles[0].teamId == ws.teams[0].id)
    }

    @Test func everyTriggerTargetAndGoalRoundTrips() throws {
        let cases: [(LoopTrigger, LoopTarget, LoopGoal?)] = [
            (.schedule(minutes: 15), .allConsoles, nil),
            (.agentFinished, .consoles([UUID(), UUID()]), .agentJudges("Is the build green?")),
            (.outputContains(text: "FAILED", isRegex: false), .team(UUID()), .commandPasses("make test")),
            (.outputContains(text: "error: .*", isRegex: true), .allConsoles, nil),
        ]
        for (trigger, target, goal) in cases {
            var ws = sample()
            ws.loops[0].trigger = trigger
            ws.loops[0].target = target
            ws.loops[0].stop.goal = goal
            let back = try WorkspaceStore.decoder.decode(Workspace.self, from: WorkspaceStore.encoder.encode(ws))
            #expect(back.loops[0] == ws.loops[0])
        }
    }

    @Test func subProjectOneFileLoadsWithEmptyLists() throws {
        let json = """
        {"schemaVersion":1,"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"W","projectPath":"/p",
         "camera":{"x":0,"y":0,"zoom":1},"savedAt":"2026-10-12T10:00:00Z",
         "consoles":[{"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","agent":"claude","name":"Ren","colorDot":"#fff",
           "frame":{"x":1,"y":2,"w":3,"h":4},"cwd":"/p","sessionId":null,"permissionMode":null,
           "createdAt":"2026-10-12T10:00:00Z","lastState":"ready"}]}
        """
        let ws = try WorkspaceStore.decoder.decode(Workspace.self, from: Data(json.utf8))
        #expect(ws.teams.isEmpty && ws.orchestrators.isEmpty && ws.loops.isEmpty)
        #expect(ws.consoles[0].teamId == nil)
        #expect(ws.droppedOnLoad == 0)
    }

    @Test func aLoopFromANewerBuildIsDroppedAndCounted() throws {
        var object = try JSONSerialization.jsonObject(with: WorkspaceStore.encoder.encode(sample())) as! [String: Any]
        var loops = object["loops"] as! [[String: Any]]
        var future = loops[0]
        future["id"] = UUID().uuidString
        future["trigger"] = ["kind": "onGitPush"]
        loops.append(future)
        object["loops"] = loops
        let data = try JSONSerialization.data(withJSONObject: object)
        let ws = try WorkspaceStore.decoder.decode(Workspace.self, from: data)
        #expect(ws.loops.count == 1)
        #expect(ws.droppedOnLoad == 1)
    }

    @Test func recordsThisBuildCannotReadSurviveTheNextSave() throws {
        var object = try JSONSerialization.jsonObject(with: WorkspaceStore.encoder.encode(sample())) as! [String: Any]
        var loops = object["loops"] as! [[String: Any]]
        var future = loops[0]
        future["id"] = UUID().uuidString
        future["trigger"] = ["kind": "onGitPush"]
        loops.append(future)
        object["loops"] = loops
        let loaded = try WorkspaceStore.decoder.decode(Workspace.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(loaded.droppedOnLoad == 1)

        // The autosave path: encode what was loaded, then read the file back as raw JSON.
        let saved = try WorkspaceStore.encoder.encode(loaded)
        let onDisk = try JSONSerialization.jsonObject(with: saved) as! [String: Any]
        let savedLoops = onDisk["loops"] as! [[String: Any]]
        #expect(savedLoops.count == 2)
        #expect(savedLoops.contains { ($0["trigger"] as? [String: Any])?["kind"] as? String == "onGitPush" })

        // And the next load still counts the newer record as unreadable, not as lost.
        let again = try WorkspaceStore.decoder.decode(Workspace.self, from: saved)
        #expect(again.loops.count == 1)
        #expect(again.droppedOnLoad == 1)
    }

    @Test func unknownFieldsOnTeamsSurviveAndUnknownRoleIsGeneral() throws {
        let json = """
        {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"T","role":"quantum","createdAt":"2026-10-12T10:00:00Z",
         "frame":{"x":0,"y":0,"w":10,"h":10},"futureTeam":"keep"}
        """
        let team = try WorkspaceStore.decoder.decode(TeamRecord.self, from: Data(json.utf8))
        #expect(team.role == .general)
        #expect(team.extra["futureTeam"] == .string("keep"))
        let again = try JSONSerialization.jsonObject(with: WorkspaceStore.encoder.encode(team)) as! [String: Any]
        #expect(again["futureTeam"] as? String == "keep")
    }

    @Test func orchestratorLogKeepsTheNewestFifty() {
        var o = OrchestratorRecord(id: UUID(), name: "O", frame: BoardRect(x: 0, y: 0, w: 1, h: 1),
                                   linkedTeamIds: [], linkedConsoleIds: [], log: [])
        for i in 0..<60 { o.appendLog(OrchestratorLogLine(at: t0, kind: .info, text: "\(i)")) }
        #expect(o.log.count == OrchestratorRecord.logLimit)
        #expect(o.log.first?.text == "10")
        #expect(o.log.last?.text == "59")
    }
}
