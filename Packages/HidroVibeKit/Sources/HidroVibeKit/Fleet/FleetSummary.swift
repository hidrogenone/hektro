// Packages/HidroVibeKit/Sources/HidroVibeKit/Fleet/FleetSummary.swift
import Foundation

public enum FleetCategory: String, CaseIterable, Sendable {
    case working, waiting, idle, finished
    public var title: String {
        switch self {
        case .working: "Working"
        case .waiting: "Waiting on you"
        case .idle: "Idle"
        case .finished: "Finished"
        }
    }
}

public struct FleetCounts: Equatable, Sendable {
    public var all = 0, working = 0, waiting = 0, idle = 0, finished = 0
    public init(all: Int = 0, working: Int = 0, waiting: Int = 0, idle: Int = 0, finished: Int = 0) {
        self.all = all; self.working = working; self.waiting = waiting; self.idle = idle; self.finished = finished
    }
    public func count(_ category: FleetCategory?) -> Int {
        switch category {
        case nil: all
        case .working?: working
        case .waiting?: waiting
        case .idle?: idle
        case .finished?: finished
        }
    }
}

public struct FleetEdge: Hashable, Sendable {
    public var from: UUID, to: UUID, dashed: Bool
    public init(from: UUID, to: UUID, dashed: Bool) { self.from = from; self.to = to; self.dashed = dashed }
}

/// What the board map shows.
public enum FleetSummary {
    public static func category(_ member: FleetMember) -> FleetCategory {
        guard member.isRunning else { return .finished }
        if member.isPaused { return .idle } // SIGSTOP leaves `state` untouched; a paused console is not working
        switch member.state {
        case .working: return .working
        case .needsYou, .error: return .waiting
        case .ready: return .idle
        case .exited: return .finished
        }
    }

    public static func counts(_ members: [FleetMember]) -> FleetCounts {
        var counts = FleetCounts(all: members.count)
        for member in members {
            switch category(member) {
            case .working: counts.working += 1
            case .waiting: counts.waiting += 1
            case .idle: counts.idle += 1
            case .finished: counts.finished += 1
            }
        }
        return counts
    }

    public static func filter(_ members: [FleetMember], category: FleetCategory?, search: String, teams: [TeamRecord]) -> [FleetMember] {
        let query = TextFold.key(search)
        let teamNames = Dictionary(uniqueKeysWithValues: teams.map { ($0.id, TextFold.key($0.name)) })
        return members.filter { member in
            (category == nil || self.category(member) == category)
                && (query.isEmpty || TextFold.key(member.name).contains(query)
                    || member.teamId.flatMap { teamNames[$0] }?.contains(query) == true)
        }
    }

    public static func durationText(from start: Date, to end: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSince(start)))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 86400 { return "\(seconds / 3600)h \(seconds % 3600 / 60)m" }
        return "\(seconds / 86400)d \(seconds % 86400 / 3600)h"
    }

    public static func headline(orchestrators: Int, teams: Int, members: [FleetMember]) -> String {
        guard !members.isEmpty else { return "No consoles yet" }
        func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        var parts: [String] = []
        if orchestrators > 0 { parts.append(plural(orchestrators, "orchestrator")) }
        if teams > 0 { parts.append(plural(teams, "team")) }
        parts.append(plural(members.count, "console"))
        parts.append("\(counts(members).working) working")
        return parts.joined(separator: " · ")
    }

    /// Orchestrator → linked team, team → member, orchestrator → directly linked console.
    public static func edges(orchestrators: [OrchestratorRecord], teams: [TeamRecord], members: [FleetMember]) -> [FleetEdge] {
        var edges: [FleetEdge] = []
        let teamIds = Set(teams.map(\.id)), memberIds = Set(members.map(\.id))
        for o in orchestrators {
            for team in o.linkedTeamIds where teamIds.contains(team) { edges.append(FleetEdge(from: o.id, to: team, dashed: false)) }
            for console in o.linkedConsoleIds where memberIds.contains(console) { edges.append(FleetEdge(from: o.id, to: console, dashed: false)) }
        }
        for member in members { if let team = member.teamId, teamIds.contains(team) { edges.append(FleetEdge(from: team, to: member.id, dashed: false)) } }
        return edges
    }
}
