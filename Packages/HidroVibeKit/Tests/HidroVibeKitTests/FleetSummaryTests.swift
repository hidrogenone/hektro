// Packages/HidroVibeKit/Tests/HidroVibeKitTests/FleetSummaryTests.swift
import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Fleet summary")
struct FleetSummaryTests {
    let ws = UUID(), teamId = UUID()

    func m(_ name: String, _ state: ConsoleState, running: Bool = true, paused: Bool = false, team: UUID? = nil) -> FleetMember {
        FleetMember(id: UUID(), name: name, agent: .claude, workspaceId: ws, teamId: team, state: state,
                    stateSince: Date(), isRunning: running, isPaused: paused, resumePending: false)
    }

    @Test func categories() {
        #expect(FleetSummary.category(m("a", .working)) == .working)
        #expect(FleetSummary.category(m("a", .needsYou)) == .waiting)
        #expect(FleetSummary.category(m("a", .error)) == .waiting)
        #expect(FleetSummary.category(m("a", .ready)) == .idle)
        #expect(FleetSummary.category(m("a", .ready, paused: true)) == .idle)
        #expect(FleetSummary.category(m("a", .exited)) == .finished)
        #expect(FleetSummary.category(m("a", .ready, running: false)) == .finished)
    }

    @Test func pausedWorkingConsoleIsIdle() {
        let paused = m("a", .working, paused: true)
        #expect(FleetSummary.category(paused) == .idle)
        let counts = FleetSummary.counts([paused])
        #expect(counts.working == 0 && counts.idle == 1)
    }

    @Test func countsAndHeadline() {
        let members = [m("a", .working), m("b", .working), m("c", .needsYou), m("d", .ready), m("e", .exited)]
        #expect(FleetSummary.counts(members) == FleetCounts(all: 5, working: 2, waiting: 1, idle: 1, finished: 1))
        #expect(FleetSummary.headline(orchestrators: 1, teams: 2, members: members) == "1 orchestrator · 2 teams · 5 consoles · 2 working")
        #expect(FleetSummary.headline(orchestrators: 0, teams: 0, members: []) == "No consoles yet")
    }

    @Test func filterBySearchMatchesNamesAndTeams() {
        let team = TeamRecord(id: teamId, name: "Backend", role: .backend, frame: BoardRect(x: 0, y: 0, w: 1, h: 1), createdAt: Date())
        let members = [m("Ștefan", .ready), m("Ada", .working, team: teamId), m("Kai", .ready)]
        #expect(FleetSummary.filter(members, category: nil, search: "stef", teams: [team]).map(\.name) == ["Ștefan"])
        #expect(FleetSummary.filter(members, category: nil, search: "back", teams: [team]).map(\.name) == ["Ada"])
        #expect(FleetSummary.filter(members, category: .idle, search: "", teams: [team]).map(\.name) == ["Ștefan", "Kai"])
    }

    @Test func durations() {
        let t = Date(timeIntervalSince1970: 0)
        #expect(FleetSummary.durationText(from: t, to: t.addingTimeInterval(40)) == "40s")
        #expect(FleetSummary.durationText(from: t, to: t.addingTimeInterval(12 * 60 + 5)) == "12m")
        #expect(FleetSummary.durationText(from: t, to: t.addingTimeInterval(3900)) == "1h 5m")
        #expect(FleetSummary.durationText(from: t, to: t.addingTimeInterval(2 * 86400 + 3 * 3600)) == "2d 3h")
    }

    @Test func edgesLinkOrchestratorsTeamsAndConsoles() {
        let a = m("Ada", .ready, team: teamId), b = m("Bex", .ready), c = m("Cy", .ready)
        let team = TeamRecord(id: teamId, name: "Backend", role: .backend, frame: BoardRect(x: 0, y: 0, w: 1, h: 1), createdAt: Date())
        let o = OrchestratorRecord(id: UUID(), name: "O", frame: BoardRect(x: 0, y: 0, w: 1, h: 1),
                                   linkedTeamIds: [teamId], linkedConsoleIds: [b.id], log: [])
        let edges = Set(FleetSummary.edges(orchestrators: [o], teams: [team], members: [a, b, c]))
        #expect(edges == [FleetEdge(from: o.id, to: teamId, dashed: false), FleetEdge(from: teamId, to: a.id, dashed: false),
                          FleetEdge(from: o.id, to: b.id, dashed: false)])
    }
}
