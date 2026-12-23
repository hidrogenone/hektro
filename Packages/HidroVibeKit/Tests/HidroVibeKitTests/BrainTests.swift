import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Brain", .serialized)
struct BrainTests {
    let ws = UUID()

    func context() -> BoardContext {
        let ada = FleetMember(id: UUID(), name: "Ada", agent: .claude, workspaceId: ws, teamId: nil, state: .ready,
                              stateSince: Date(), isRunning: true, isPaused: false, resumePending: false)
        return BoardContext(workspaceId: ws, members: [ada], teams: [], presets: ["Dev HQ"], selectedConsole: nil)
    }

    func snapshot() -> BoardSnapshot {
        var workspace = Workspace.new(name: "Workspace 1", projectPath: "/Users/me/secret/myproject")
        workspace.consoles = [ConsoleRecord(id: UUID(), agent: .claude, name: "Ada", colorDot: "#fff", frame: BoardRect(x: 0, y: 0, w: 1, h: 1),
                                            cwd: "/Users/me/secret/myproject", sessionId: "SECRET-SESSION", permissionMode: nil,
                                            createdAt: Date(), lastState: .ready)]
        return BoardSnapshot.make(workspace: workspace, members: context().members, selected: nil, presets: ["Dev HQ"])
    }

    @Test func snapshotCarriesNamesAndStatesButNoPathsOrSessions() {
        let json = snapshot().json()
        #expect(json.contains("\"Ada\"") && json.contains("\"myproject\""))
        #expect(!json.contains("/Users/me") && !json.contains("SECRET-SESSION"))
    }

    @Test func aiJSONBecomesActions() throws {
        let json = #"""
        {"kind":"actions","actions":[
          {"type":"createTeam","agent":"codex","count":2,"team":null,"name":"Docs crew","role":"docs","targets":null,"text":null,"from":null,"to":null},
          {"type":"pause","agent":null,"count":null,"team":null,"name":null,"role":null,"targets":["Ada"],"text":null,"from":null,"to":null},
          {"type":"handoff","agent":null,"count":null,"team":null,"name":null,"role":null,"targets":null,"text":null,"from":"Ada","to":"codex"},
          {"type":"teleport","agent":null,"count":null,"team":null,"name":null,"role":null,"targets":null,"text":null,"from":null,"to":null}]}
        """#
        let parsed = try #require(Brain.actions(fromAIJSON: Data(json.utf8)))
        #expect(parsed.actions == [.createTeam(name: "Docs crew", role: .docs, agent: .codex, count: 2),
                                   .pause(targets: ["Ada"]), .handoff(from: "Ada", to: .newConsole(.codex))])
        #expect(parsed.unknown == 1)
        #expect(!parsed.isMessage)
        #expect(Brain.actions(fromAIJSON: Data(#"{"kind":"message","actions":[]}"#.utf8))?.isMessage == true)
        #expect(Brain.actions(fromAIJSON: Data("nope".utf8)) == nil)
    }

    @Test func localCommandsNeverCallTheAI() async throws {
        // A runner whose binaries do not exist: any AI call would fail with binaryMissing.
        let brain = Brain(runner: AgentRunner(searchPath: try makeTempDir().path, baseEnvironment: [:]), agent: .claude)
        let outcome = await brain.interpret("pause Ada", context: context(), snapshot: snapshot())
        guard case .actions(let accepted, let rejected, let fromAI) = outcome else { Issue.record("\(outcome)"); return }
        #expect(!fromAI && rejected.isEmpty && accepted.count == 1)
    }

    @Test func aiFailureIsReportedAndRunsNothing() async throws {
        let brain = Brain(runner: AgentRunner(searchPath: try makeTempDir().path, baseEnvironment: [:]), agent: .claude)
        let outcome = await brain.interpret("spawn 2 reviewers and have them check auth", context: context(), snapshot: snapshot())
        #expect(outcome == .failed("Brain unavailable: claude is not installed (not found on PATH)"))
    }

    @Test func aiAnswerIsValidatedLikeLocalOnes() async throws {
        let runner = try AgentRunnerTests().runner("claude-ok") // answers {"met":true,"reason":"ok"}: not the brain's shape
        let outcome = await Brain(runner: runner, agent: .claude).interpret("spawn 2 reviewers and have them check auth",
                                                                          context: context(), snapshot: snapshot())
        #expect(outcome == .failed("Brain unavailable: the answer was not in the expected format"))
    }

    @Test func wellFormedAIAnswerIsValidated() async throws {
        let runner = try AgentRunnerTests().runner("brain-actions")
        let ctx = context()
        let outcome = await Brain(runner: runner, agent: .claude).interpret("spawn 2 reviewers and have them check auth",
                                                                          context: ctx, snapshot: snapshot())
        guard case .actions(let accepted, let rejected, let fromAI) = outcome else { Issue.record("\(outcome)"); return }
        #expect(fromAI)
        #expect(accepted.map(\.action) == [.pause([ctx.members[0].id])])
        #expect(rejected == ["No console or team called Zed"])
    }
}
