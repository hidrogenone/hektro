import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Team seat cap")
struct TeamSeatCapTests {
    @Test func aTeamStartsOneConsolePerKeptSeatAndNeverMoreThanTheCap() {
        let agents: [AgentKind] = [.claude, .codex, .zsh]
        for count in [0, 1, 4, 12, 13, 20] {
            let seats = (0..<count).map { TeamSeat(agent: agents[$0 % 3], permissionMode: $0 % 2 == 0 ? .plan : nil) }
            let request = TeamRequest(name: "T", role: .general, seats: seats)
            let plan = TeamPlanner.plan(request, workspace: Workspace.new(name: "W", projectPath: "/p"), around: .zero,
                                        clear: nil, cwd: "/p", dotPalette: ["#111111"], now: Date())
            #expect(plan.consoles.count == min(count, TeamLayout.maxSeats))
            #expect(TeamPlanner.seats(for: request).map(\.agent) == plan.consoles.map(\.agent))
            #expect(TeamPlanner.seats(for: request).map(\.permissionMode) == plan.consoles.map(\.permissionMode))
        }
    }
}
