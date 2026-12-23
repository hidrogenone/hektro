// Packages/HidroVibeKit/Tests/HidroVibeKitTests/OrchestratorRouterTests.swift
import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Orchestrator routing")
struct OrchestratorRouterTests {
    let wsA = UUID(), wsB = UUID(), backend = UUID()

    func member(_ name: String, _ agent: AgentKind = .claude, ws: UUID? = nil, team: UUID? = nil,
                state: ConsoleState = .ready, paused: Bool = false) -> FleetMember {
        FleetMember(id: UUID(), name: name, agent: agent, workspaceId: ws ?? wsA, teamId: team, state: state,
                    stateSince: Date(), isRunning: true, isPaused: paused, resumePending: false)
    }

    @Test func foldIgnoresCaseDiacriticsAndSpaces() {
        #expect(TextFold.key("  Pauză   CODEX ") == "pauza codex")
        #expect(TextFold.key("Ștefan") == TextFold.key("stefan"))
        #expect(TextFold.key("oprește") == "opreste")
    }

    @Test func classifyPrefixesAndCommands() {
        let names = ["Maya", "Maya 2", "Backend"]
        #expect(OrchestratorRouter.classify("   ", knownNames: names) { _ in true } == .empty)
        #expect(OrchestratorRouter.classify(">pause codex", knownNames: names) { _ in true } == .broadcast("pause codex"))
        #expect(OrchestratorRouter.classify("/spawn 2 codex", knownNames: names) { _ in false } == .command("spawn 2 codex"))
        #expect(OrchestratorRouter.classify("pause codex", knownNames: names) { _ in true } == .command("pause codex"))
        #expect(OrchestratorRouter.classify("fix the tests", knownNames: names) { _ in false } == .broadcast("fix the tests"))
    }

    @Test func atNamesPreferTheLongestKnownName() {
        let names = ["Maya", "Maya 2", "Backend"]
        #expect(OrchestratorRouter.classify("@Maya 2 fix it", knownNames: names) { _ in false }
                == .direct(names: ["Maya 2"], text: "fix it"))
        #expect(OrchestratorRouter.classify("@maya, @backend run tests", knownNames: names) { _ in false }
                == .direct(names: ["Maya", "Backend"], text: "run tests"))
        #expect(OrchestratorRouter.classify("@Zed hello", knownNames: names) { _ in false }
                == .direct(names: ["Zed"], text: "hello"))
    }

    // Final review F5: a doubled space or a closed "Maya 2" must never route "2 …" to Maya.
    @Test func atNamesIgnoreRunsOfSpacesAndNeverSplitANumberedName() {
        func classify(_ text: String, _ names: [String]) -> OrchestratorInput {
            OrchestratorRouter.classify(text, knownNames: names) { _ in false }
        }
        #expect(classify("@Maya  2 fix it", ["Maya", "Maya 2"]) == .direct(names: ["Maya 2"], text: "fix it"))
        #expect(classify("@maya\t2, @Backend run", ["Maya", "Maya 2", "Backend"]) == .direct(names: ["Maya 2", "Backend"], text: "run"))
        // "Maya 2" closed: the number is part of the name asked for, so nothing goes to Maya.
        #expect(classify("@Maya 2 fix it", ["Maya"]) == .direct(names: ["Maya 2"], text: "fix it"))
        #expect(classify("@Maya  2 fix it", ["Maya"]) == .direct(names: ["Maya 2"], text: "fix it"))
        // A word, a number glued to text, or a comma after the name leaves the message alone.
        #expect(classify("@Maya fix 2 tests", ["Maya"]) == .direct(names: ["Maya"], text: "fix 2 tests"))
        #expect(classify("@Maya 2nd pass", ["Maya"]) == .direct(names: ["Maya"], text: "2nd pass"))
        #expect(classify("@Maya, 2 tests fail", ["Maya"]) == .direct(names: ["Maya"], text: "2 tests fail"))
        // The message keeps its own line breaks.
        #expect(classify("@Maya fix:\n- a\n- b", ["Maya"]) == .direct(names: ["Maya"], text: "fix:\n- a\n- b"))
        #expect(classify("@Mayan hi", ["Maya"]) == .direct(names: ["Mayan"], text: "hi"))
    }

    // same names in two workspaces.
    @Test func linkedMembersStayInTheirWorkspaceAndSkipTerminals() {
        let milaA = member("Mila", team: backend), adaA = member("Ada"), shell = member("Ren", .zsh, team: backend)
        let milaB = member("Mila", ws: wsB, team: backend)
        let o = OrchestratorRecord(id: UUID(), name: "O", frame: BoardRect(x: 0, y: 0, w: 1, h: 1),
                                   linkedTeamIds: [backend], linkedConsoleIds: [adaA.id, milaB.id], log: [])
        let linked = OrchestratorRouter.linkedMembers(o, workspaceId: wsA, fleet: [milaA, adaA, shell, milaB])
        #expect(linked.map(\.id) == [milaA.id, adaA.id])
    }

    @Test func resolveMatchesConsolesThenTeams() {
        let mila = member("Mila", team: backend), ada = member("Ada", team: backend), stefan = member("Ștefan")
        let team = TeamRecord(id: backend, name: "Backend", role: .backend, frame: BoardRect(x: 0, y: 0, w: 1, h: 1), createdAt: Date())
        let result = OrchestratorRouter.resolve(names: ["stefan", "backend", "nobody"], in: [mila, ada, stefan], teams: [team])
        #expect(result.members.map(\.id) == [stefan.id, mila.id, ada.id])
        #expect(result.unknown == ["nobody"])
    }

    @Test func deliveryPlanSkipsTheBusyAndSaysWhy() {
        let a = member("Ada"), b = member("Maya", state: .working), c = member("Kai", paused: true)
        let plan = OrchestratorRouter.deliveryPlan(to: [a, b, c])
        #expect(plan.recipients.map(\.id) == [a.id])
        #expect(plan.skipped.map(\.reason) == [.busy(.working), .paused])
        #expect(plan.summary == "Sent to 1 of 3 — Maya is working; Kai is paused")
        #expect(OrchestratorRouter.deliveryPlan(to: [a]).summary == "Sent to Ada")
        #expect(OrchestratorRouter.deliveryPlan(to: [a, member("Bex")]).summary == "Sent to 2")
        #expect(OrchestratorRouter.deliveryPlan(to: []).summary == "Nothing linked yet")
        #expect(OrchestratorRouter.deliveryPlan(to: [b]).summary == "Sent to nobody — Maya is working")
    }
}
