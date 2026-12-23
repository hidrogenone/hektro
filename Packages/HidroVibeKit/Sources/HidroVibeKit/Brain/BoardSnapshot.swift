// Packages/HidroVibeKit/Sources/HidroVibeKit/Brain/BoardSnapshot.swift
import Foundation

/// What the AI may see: names, kinds, states, structure. No paths, file contents,
/// terminal output or session ids.
public struct BoardSnapshot: Codable, Equatable, Sendable {
    public struct Console: Codable, Equatable, Sendable { var name: String; var agent: String; var state: String; var team: String?; var paused: Bool }
    public struct Team: Codable, Equatable, Sendable { var name: String; var role: String; var members: [String] }
    public struct Orchestrator: Codable, Equatable, Sendable { var name: String; var linked: [String] }
    public struct Loop: Codable, Equatable, Sendable { var name: String; var enabled: Bool; var trigger: String }

    public var workspace: String
    public var projectFolder: String
    public var consoles: [Console]
    public var teams: [Team]
    public var orchestrators: [Orchestrator]
    public var loops: [Loop]
    public var selected: String?
    public var presets: [String]

    public static func make(workspace: Workspace, members: [FleetMember], selected: UUID?, presets: [String]) -> BoardSnapshot {
        let teamName = Dictionary(workspace.teams.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let consoleName = Dictionary(members.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return BoardSnapshot(
            workspace: workspace.name,
            projectFolder: URL(fileURLWithPath: workspace.projectPath).lastPathComponent,
            consoles: members.map { Console(name: $0.name, agent: $0.agent == .zsh ? "terminal" : $0.agent.rawValue,
                                            state: $0.state.rawValue, team: $0.teamId.flatMap { teamName[$0] }, paused: $0.isPaused) },
            teams: workspace.teams.map { team in
                Team(name: team.name, role: team.role.rawValue, members: members.filter { $0.teamId == team.id }.map(\.name))
            },
            orchestrators: workspace.orchestrators.map { o in
                Orchestrator(name: o.name, linked: o.linkedTeamIds.compactMap { teamName[$0] } + o.linkedConsoleIds.compactMap { consoleName[$0] })
            },
            loops: workspace.loops.map { loop in
                let trigger: String = switch loop.trigger {
                case .schedule: "schedule"
                case .agentFinished: "agentFinished"
                case .outputContains: "outputContains"
                }
                return Loop(name: loop.name, enabled: loop.enabled, trigger: trigger)
            },
            selected: selected.flatMap { consoleName[$0] },
            presets: presets)
    }

    public func json() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}
