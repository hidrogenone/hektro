// Packages/HidroVibeKit/Tests/HidroVibeKitTests/ActionValidatorTests.swift
import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Action validator")
struct ActionValidatorTests {
    let ws = UUID(), backendId = UUID()

    func context(extra: [FleetMember] = []) -> (BoardContext, [FleetMember]) {
        func m(_ name: String, _ agent: AgentKind, team: UUID? = nil) -> FleetMember {
            FleetMember(id: UUID(), name: name, agent: agent, workspaceId: ws, teamId: team, state: .ready,
                        stateSince: Date(), isRunning: true, isPaused: false, resumePending: false)
        }
        let members = [m("Ada", .claude, team: backendId), m("Kai", .codex, team: backendId), m("Ren", .zsh), m("Mila", .claude)] + extra
        let team = TeamRecord(id: backendId, name: "Backend", role: .backend, frame: BoardRect(x: 0, y: 0, w: 1, h: 1), createdAt: Date())
        return (BoardContext(workspaceId: ws, members: members, teams: [team], presets: ["Dev HQ"], selectedConsole: members[3].id), members)
    }

    @Test func targetsResolveByKindTeamNameAndAll() {
        let (ctx, m) = context()
        let r = ActionValidator.validate([.pause(targets: ["codex"]), .pause(targets: ["Backend"]), .pause(targets: ["all"])], context: ctx, fromAI: false)
        #expect(r.rejected.isEmpty)
        #expect(r.accepted.map(\.action) == [.pause([m[1].id]), .pause([m[0].id, m[1].id]), .pause(m.map(\.id))])
        #expect(r.accepted[0].summary == "Pause Kai")
    }

    @Test func unknownNamesAreRejectedWithAReason() {
        let (ctx, _) = context()
        let r = ActionValidator.validate([.stop(targets: ["Zed"]), .closeTeam(team: "Ops"), .deployPreset(name: "nope")], context: ctx, fromAI: true)
        #expect(r.accepted.isEmpty)
        #expect(r.rejected == ["No console or team called Zed", "No team called Ops", "No preset called nope"])
    }

    @Test func destructiveActionsNeedAConfirm() {
        let (ctx, _) = context()
        let r = ActionValidator.validate([.stop(targets: ["Mila"]), .closeTeam(team: "backend"), .ungroup(team: "Backend"),
                                          .pause(targets: ["Mila"])], context: ctx, fromAI: false)
        #expect(r.accepted.map(\.needsConfirm) == [true, true, true, false])
        #expect(r.accepted[1].summary == "Close the team Backend (2 consoles)")
    }

    @Test func aiSendsToManyConsolesNeedAConfirmAndNeverReachTerminals() {
        let extra = (0..<8).map { i in
            FleetMember(id: UUID(), name: "C\(i)", agent: .claude, workspaceId: ws, teamId: nil, state: .ready,
                        stateSince: Date(), isRunning: true, isPaused: false, resumePending: false)
        }
        let (ctx, m) = context(extra: extra)
        let r = ActionValidator.validate([.send(targets: ["all"], text: "hi")], context: ctx, fromAI: true)
        guard case .send(let ids, _) = r.accepted[0].action else { Issue.record("not a send"); return }
        #expect(!ids.contains(m[2].id)) // Ren is a Terminal
        #expect(ids.count == 11)
        #expect(r.accepted[0].needsConfirm)
        #expect(!ActionValidator.validate([.send(targets: ["all"], text: "hi")], context: ctx, fromAI: false).accepted[0].needsConfirm)
    }

    @Test func spawnCapsAndActionCap() {
        let (ctx, _) = context()
        let r = ActionValidator.validate([.spawn(agent: .claude, count: 8, team: nil), .spawn(agent: .codex, count: 8, team: nil)],
                                         context: ctx, fromAI: true)
        #expect(r.accepted.count == 1)
        #expect(r.rejected == ["At most 12 new consoles per command"])
        let many = Array(repeating: BoardAction.openMap, count: 12)
        let capped = ActionValidator.validate(many, context: ctx, fromAI: true)
        #expect(capped.accepted.count == 10)
        #expect(capped.rejected == ["Only the first 10 actions were kept"])
    }

    @Test func createTeamAndJoinTeam() {
        let (ctx, _) = context()
        let r = ActionValidator.validate([.createTeam(name: nil, role: .review, agent: .codex, count: 2),
                                          .spawn(agent: .claude, count: 1, team: "backend")], context: ctx, fromAI: false)
        #expect(r.accepted[0].action == .createTeam(TeamRequest(name: "Review", role: .review,
                                                                 seats: Array(repeating: TeamSeat(agent: .codex, permissionMode: nil), count: 2))))
        #expect(r.accepted[1].action == .spawn(agent: .claude, count: 1, teamId: backendId))
    }

    @Test func handoffUsesTheSelectedConsoleWhenNoSourceIsNamed() {
        let (ctx, m) = context()
        let r = ActionValidator.validate([.handoff(from: nil, to: .newConsole(.codex)), .handoff(from: "Ada", to: .console("Kai")),
                                          .handoff(from: "Ren", to: .newConsole(.claude))], context: ctx, fromAI: false)
        #expect(r.accepted.map(\.action) == [.handoff(from: m[3].id, to: .newConsole(.codex)), .handoff(from: m[0].id, to: .console(m[1].id))])
        #expect(r.rejected == ["Ren is a Terminal: only Claude Code and Codex conversations can be handed off"])
    }

    @Test func linkTakesConsolesAndTeamsButNotTerminals() {
        let (ctx, m) = context()
        let r = ActionValidator.validate([.link(targets: ["Backend", "Mila"]), .link(targets: ["Ren"])], context: ctx, fromAI: false)
        #expect(r.accepted.map(\.action) == [.link(consoleIds: [m[3].id], teamIds: [backendId])])
        #expect(r.rejected == ["Ren is a Terminal and can't be linked"])
    }

    @Test func onePresetPerCommandAndAIPresetsConfirm() {
        let (ctx, _) = context()
        let r = ActionValidator.validate([.deployPreset(name: "dev hq"), .deployPreset(name: "Dev HQ")], context: ctx, fromAI: true)
        #expect(r.accepted.count == 1)
        #expect(r.accepted[0].needsConfirm)
        #expect(r.rejected == ["One preset per command"])
        #expect(!ActionValidator.validate([.deployPreset(name: "dev hq")], context: ctx, fromAI: false).accepted[0].needsConfirm)
    }

    @Test func membersOfOtherWorkspacesAreIgnored() {
        let other = UUID()
        func m(_ w: UUID) -> FleetMember {
            FleetMember(id: UUID(), name: "Mila", agent: .claude, workspaceId: w, teamId: nil, state: .ready,
                        stateSince: Date(), isRunning: true, isPaused: false, resumePending: false)
        }
        let foreign = m(other), mine = m(ws)
        let ctx = BoardContext(workspaceId: ws, members: [foreign, mine], teams: [], presets: [], selectedConsole: nil)
        let r = ActionValidator.validate([.stop(targets: ["Mila"]), .stop(targets: ["all"])], context: ctx, fromAI: false)
        #expect(r.accepted.map(\.action) == [.stop([mine.id]), .stop([mine.id])])
    }
}
