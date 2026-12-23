import CoreGraphics
import Foundation

public struct TeamSeat: Codable, Equatable, Sendable {
    public var agent: AgentKind
    public var permissionMode: PermissionMode?
    public init(agent: AgentKind, permissionMode: PermissionMode?) { self.agent = agent; self.permissionMode = permissionMode }
}

public struct TeamRequest: Equatable, Sendable {
    public var name: String
    public var role: TeamRole
    public var seats: [TeamSeat]
    public init(name: String, role: TeamRole, seats: [TeamSeat]) { self.name = name; self.role = role; self.seats = seats }
}

/// New records for a team: one block of cards at a free spot, fresh names, one team id.
public enum TeamPlanner {
    public static func plan(_ request: TeamRequest, workspace: Workspace, around: CGPoint, clear: CGRect?, cwd: String,
                            dotPalette: [String], now: Date) -> (team: TeamRecord, consoles: [ConsoleRecord]) {
        let seats = Self.seats(for: request)
        let count = max(seats.count, 1)
        let cardSize = CardGeometry.defaultSize
        let block = TeamLayout.blockSize(count: count, cardSize: cardSize)
        let outer = CGSize(width: block.width + 2 * TeamLayout.padding,
                           height: block.height + 2 * TeamLayout.padding + TeamLayout.headerHeight)
        let occupied = workspace.consoles.map(\.frame.cgRect) + workspace.teams.map(\.frame.cgRect)
            + workspace.orchestrators.map(\.frame.cgRect)
        let spot = BoardBounds.clamp(card: CardGeometry.placement(for: outer, around: around, avoiding: occupied, clear: clear))
        let origin = CGPoint(x: spot.minX + TeamLayout.padding, y: spot.minY + TeamLayout.padding + TeamLayout.headerHeight)
        let frames = TeamLayout.cardFrames(count: seats.count, cardSize: cardSize, origin: origin)

        let teamId = UUID()
        var names = workspace.consoles.map(\.name)
        var consoles: [ConsoleRecord] = []
        for (index, seat) in seats.enumerated() {
            let name = NameAllocator.next(existing: names)
            names.append(name)
            let rect = frames[index]
            var record = ConsoleRecord(
                id: UUID(), agent: seat.agent, name: name,
                colorDot: dotPalette[(workspace.consoles.count + index) % max(dotPalette.count, 1)],
                frame: BoardRect(rect),
                cwd: cwd, sessionId: nil, permissionMode: seat.permissionMode, createdAt: now, lastState: .ready)
            record.teamId = teamId
            consoles.append(record)
        }
        let frame = TeamLayout.frame(around: frames) ?? spot
        let name = uniqueTeamName(request.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Team" : request.name,
                                  existing: workspace.teams.map(\.name))
        let team = TeamRecord(id: teamId, name: name, role: request.role, frame: BoardRect(frame), createdAt: now)
        return (team, consoles)
    }

    /// The seats a team really gets: at most `TeamLayout.maxSeats`, in order. `plan` creates one console per seat.
    public static func seats(for request: TeamRequest) -> [TeamSeat] {
        Array(request.seats.prefix(TeamLayout.maxSeats))
    }

    /// "Review", then "Review 2", "Review 3"… within one workspace.
    public static func uniqueTeamName(_ base: String, existing: [String]) -> String {
        let taken = Set(existing)
        if !taken.contains(base) { return base }
        var n = 2
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }
}
