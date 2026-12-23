import CoreGraphics
import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Team layout and planner")
struct TeamLayoutTests {
    @Test(arguments: [
        (1, [1]), (2, [2]), (3, [3]), (4, [2, 2]), (5, [3, 2]), (6, [3, 3]), (7, [3, 3, 1]),
        (8, [3, 3, 2]), (9, [3, 3, 3]), (10, [4, 3, 3]), (11, [4, 4, 3]), (12, [4, 4, 4]),
    ])
    func rowsPerCount(count: Int, rows: [Int]) {
        #expect(TeamLayout.rows(for: count) == rows)
    }

    @Test func countsOutsideOneToTwelveAreClamped() {
        #expect(TeamLayout.rows(for: 0) == [1])
        #expect(TeamLayout.rows(for: 40) == [4, 4, 4])
    }

    @Test func fiveCardsCentreTheShortRow() {
        let size = CGSize(width: 100, height: 50)
        let frames = TeamLayout.cardFrames(count: 5, cardSize: size, origin: .zero)
        #expect(frames.count == 5)
        // Row 1: three cards at x 0, 124, 248. Row 2: two cards centred under them.
        #expect(frames[0] == CGRect(x: 0, y: 0, width: 100, height: 50))
        #expect(frames[2].minX == 248)
        #expect(frames[3].minY == 74)
        #expect(frames[3].minX == 62)
        #expect(frames[4].minX == 186)
    }

    @Test func frameAroundMembersAddsPaddingAndHeader() {
        let a = CGRect(x: 0, y: 100, width: 100, height: 50), b = CGRect(x: 200, y: 100, width: 100, height: 50)
        let frame = try! #require(TeamLayout.frame(around: [a, b]))
        #expect(frame == CGRect(x: -20, y: 100 - 20 - 34, width: 340, height: 50 + 40 + 34))
        #expect(TeamLayout.frame(around: []) == nil)
    }

    @Test func membershipUsesTheCardCentreAndTheTopmostFrame() {
        let low = UUID(), high = UUID()
        let frames = [(id: low, frame: CGRect(x: 0, y: 0, width: 500, height: 500)),
                      (id: high, frame: CGRect(x: 100, y: 100, width: 200, height: 200))]
        #expect(TeamLayout.team(containing: CGRect(x: 150, y: 150, width: 50, height: 50), frames: frames) == high)
        #expect(TeamLayout.team(containing: CGRect(x: 10, y: 10, width: 50, height: 50), frames: frames) == low)
        #expect(TeamLayout.team(containing: CGRect(x: 480, y: 480, width: 100, height: 100), frames: frames) == nil)
    }

    @Test func chipTextCountsWorkingIdleAndPaused() {
        #expect(TeamLayout.chipText(name: "Backend", states: [.working, .working, .ready, .needsYou], paused: 0)
                == "BACKEND · 2 working · 1 waiting · 1 idle")
        #expect(TeamLayout.chipText(name: "Docs", states: [.ready, .ready], paused: 0) == "DOCS · 2 idle")
        #expect(TeamLayout.chipText(name: "Ops", states: [.ready, .exited], paused: 1) == "OPS · 1 paused · 1 stopped")
        #expect(TeamLayout.chipText(name: "Empty", states: [], paused: 0) == "EMPTY")
    }

    @Test func plannerPlacesOneBlockWithFreshNamesAndTheTeamId() {
        var ws = Workspace.new(name: "W", projectPath: "/p")
        ws.consoles = [ConsoleRecord(id: UUID(), agent: .claude, name: "Mila", colorDot: "#e8a33c",
                                     frame: BoardRect(x: 0, y: 0, w: 640, h: 420), cwd: "/p", sessionId: nil,
                                     permissionMode: nil, createdAt: Date(), lastState: .ready)]
        let request = TeamRequest(name: "Backend", role: .backend,
                                  seats: [TeamSeat(agent: .claude, permissionMode: .acceptEdits),
                                          TeamSeat(agent: .claude, permissionMode: nil),
                                          TeamSeat(agent: .codex, permissionMode: nil),
                                          TeamSeat(agent: .zsh, permissionMode: nil)])
        let plan = TeamPlanner.plan(request, workspace: ws, around: .zero, clear: nil, cwd: "/p",
                                    dotPalette: ["#111111", "#222222"], now: Date())
        #expect(plan.consoles.count == 4)
        #expect(plan.consoles.allSatisfy { $0.teamId == plan.team.id })
        #expect(plan.consoles.map(\.name) == ["Volta", "Curie", "Bohr", "Pauli"])  // Mila is taken
        #expect(plan.consoles.map(\.agent) == [.claude, .claude, .codex, .zsh])
        #expect(plan.consoles[0].permissionMode == .acceptEdits)
        let rects = plan.consoles.map(\.frame.cgRect)
        // 2×2 grid, nothing overlaps the existing card.
        #expect(Set(rects.map(\.minY)).count == 2)
        #expect(!rects.contains { $0.intersects(CGRect(x: 0, y: 0, width: 640, height: 420)) })
        #expect(TeamLayout.frame(around: rects) == plan.team.frame.cgRect)
    }

    @Test func plannerCapsSeatsAtTwelve() {
        let request = TeamRequest(name: "Big", role: .general, seats: Array(repeating: TeamSeat(agent: .claude, permissionMode: nil), count: 20))
        let plan = TeamPlanner.plan(request, workspace: Workspace.new(name: "W", projectPath: "/p"), around: .zero,
                                    clear: nil, cwd: "/p", dotPalette: ["#111111"], now: Date())
        #expect(plan.consoles.count == 12)
    }

    @Test func uniqueTeamNamesGetANumber() {
        #expect(TeamPlanner.uniqueTeamName("Review", existing: ["Backend"]) == "Review")
        #expect(TeamPlanner.uniqueTeamName("Review", existing: ["Review", "Review 2"]) == "Review 3")
    }
}
