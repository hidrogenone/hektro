// Packages/HidroVibeKit/Sources/HidroVibeKit/Brain/BoardAction.swift
import Foundation

public enum HandoffDestination: Equatable, Sendable {
    case newConsole(AgentKind)
    case console(String)
}

/// What a command asks for, in names. From the local parser or the AI.
public enum BoardAction: Equatable, Sendable {
    case spawn(agent: AgentKind, count: Int, team: String?)
    case createTeam(name: String?, role: TeamRole, agent: AgentKind, count: Int)
    case addToTeam(consoles: [String], team: String)
    case ungroup(team: String)
    case link(targets: [String])
    case unlink(targets: [String])
    case send(targets: [String], text: String)
    case pause(targets: [String])
    case resume(targets: [String])
    case stop(targets: [String])
    case closeTeam(team: String)
    case focus(target: String)
    case openMap
    case openLoops
    case handoff(from: String?, to: HandoffDestination)
    case deployPreset(name: String)
    /// The AI says the text was meant for the agents, not the board.
    case message(text: String)
}

public enum ResolvedHandoffDestination: Equatable, Sendable {
    case newConsole(AgentKind)
    case console(UUID)
}

/// The same actions with real ids, ready to run.
public enum ResolvedAction: Equatable, Sendable {
    case spawn(agent: AgentKind, count: Int, teamId: UUID?)
    case createTeam(TeamRequest)
    case addToTeam(consoleIds: [UUID], teamId: UUID)
    case ungroup(teamId: UUID)
    case link(consoleIds: [UUID], teamIds: [UUID])
    case unlink(consoleIds: [UUID], teamIds: [UUID])
    case send(consoleIds: [UUID], text: String)
    case pause([UUID])
    case resume([UUID])
    case stop([UUID])
    case closeTeam(UUID)
    case focus(UUID)
    case openMap
    case openLoops
    case handoff(from: UUID, to: ResolvedHandoffDestination)
    case deployPreset(String)
    case message(String)
}

public struct BoardContext: Sendable {
    public var workspaceId: UUID
    /// Consoles of this workspace only.
    public var members: [FleetMember]
    public var teams: [TeamRecord]
    public var presets: [String]
    public var selectedConsole: UUID?

    public init(workspaceId: UUID, members: [FleetMember], teams: [TeamRecord], presets: [String], selectedConsole: UUID?) {
        self.workspaceId = workspaceId; self.members = members; self.teams = teams; self.presets = presets
        self.selectedConsole = selectedConsole
    }
}

public struct ValidatedAction: Equatable, Sendable {
    public var action: ResolvedAction
    public var needsConfirm: Bool
    /// "Pause 3: Ada, Kai, Bex" — shown in the card and on the Confirm row.
    public var summary: String
}

/// Names → ids, limits and the confirm gate. Nothing unknown ever runs.
public enum ActionValidator {
    public static let maxActions = 10
    public static let maxSpawnPerCommand = 12
    public static let confirmSendAbove = 8

    public static func validate(_ actions: [BoardAction], context: BoardContext, fromAI: Bool) -> (accepted: [ValidatedAction], rejected: [String]) {
        var context = context
        context.members = context.members.filter { $0.workspaceId == context.workspaceId }
        var accepted: [ValidatedAction] = [], rejected: [String] = []
        var spawned = 0, presets = 0
        for action in actions.prefix(maxActions) {
            switch resolve(action, context: context, fromAI: fromAI) {
            case .success(var valid):
                if case .deployPreset = valid.action {
                    if presets >= 1 { rejected.append("One preset per command"); continue }
                    presets += 1
                    if fromAI { valid.needsConfirm = true }
                }
                let count = spawnCount(valid.action)
                if spawned + count > maxSpawnPerCommand { rejected.append("At most \(maxSpawnPerCommand) new consoles per command"); continue }
                spawned += count
                accepted.append(valid)
            case .failure(let reason):
                rejected.append(reason.text)
            }
        }
        if actions.count > maxActions { rejected.append("Only the first \(maxActions) actions were kept") }
        return (accepted, rejected)
    }

    struct Reason: Error { let text: String }

    private static func spawnCount(_ action: ResolvedAction) -> Int {
        switch action {
        case .spawn(_, let count, _): count
        case .createTeam(let request): request.seats.count
        default: 0
        }
    }

    /// Target words → members (all, claude/codex/terminal, team names, console names) and team ids.
    static func targets(_ words: [String], context: BoardContext) -> (members: [FleetMember], teams: [UUID], unknown: [String]) {
        var members: [FleetMember] = [], teams: [UUID] = [], unknown: [String] = [], seen = Set<UUID>()
        func add(_ list: [FleetMember]) { for m in list where seen.insert(m.id).inserted { members.append(m) } }
        for word in words {
            let key = TextFold.key(word)
            switch key {
            case "all", "everyone", "everything", "tot", "toti", "toate": add(context.members)
            case "claude", "claudes": add(context.members.filter { $0.agent == .claude })
            case "codex": add(context.members.filter { $0.agent == .codex })
            case "terminal", "terminals", "shell": add(context.members.filter { $0.agent == .zsh })
            default:
                if let console = context.members.first(where: { TextFold.key($0.name) == key }) { add([console]) }
                else if let team = context.teams.first(where: { TextFold.key($0.name) == key }) {
                    teams.append(team.id)
                    add(context.members.filter { $0.teamId == team.id })
                } else { unknown.append(word) }
            }
        }
        return (members, teams, unknown)
    }

    private static func team(_ name: String, _ context: BoardContext) -> TeamRecord? {
        context.teams.first { TextFold.key($0.name) == TextFold.key(name) }
    }

    private static func console(_ name: String, _ context: BoardContext) -> FleetMember? {
        context.members.first { TextFold.key($0.name) == TextFold.key(name) }
    }

    private static func list(_ members: [FleetMember]) -> String {
        let names = members.prefix(4).map(\.name).joined(separator: ", ")
        return members.count > 4 ? "\(names) +\(members.count - 4)" : names
    }

    private static func verb(_ word: String, _ members: [FleetMember]) -> String {
        members.count == 1 ? "\(word) \(members[0].name)" : "\(word) \(members.count): \(list(members))"
    }

    private static func resolve(_ action: BoardAction, context: BoardContext, fromAI: Bool) -> Result<ValidatedAction, Reason> {
        func ok(_ resolved: ResolvedAction, _ summary: String, confirm: Bool = false) -> Result<ValidatedAction, Reason> {
            .success(ValidatedAction(action: resolved, needsConfirm: confirm, summary: summary))
        }
        func fail(_ text: String) -> Result<ValidatedAction, Reason> { .failure(Reason(text: text)) }
        func needTargets(_ words: [String]) -> Result<[FleetMember], Reason> {
            let found = targets(words, context: context)
            if let first = found.unknown.first { return .failure(Reason(text: "No console or team called \(first)")) }
            if found.members.isEmpty { return .failure(Reason(text: "Nothing on this board matches \(words.joined(separator: ", "))")) }
            return .success(found.members)
        }

        switch action {
        case .spawn(let agent, let count, let teamName):
            let n = min(max(count, 1), maxSpawnPerCommand)
            var teamId: UUID?
            if let teamName {
                guard let found = team(teamName, context) else { return fail("No team called \(teamName)") }
                teamId = found.id
            }
            return ok(.spawn(agent: agent, count: n, teamId: teamId),
                      "Spawn \(n) \(agent.displayName)" + (teamName.map { " in \($0)" } ?? ""))
        case .createTeam(let name, let role, let agent, let count):
            let n = min(max(count, 1), maxSpawnPerCommand)
            let request = TeamRequest(name: name ?? role.displayName, role: role,
                                      seats: Array(repeating: TeamSeat(agent: agent, permissionMode: nil), count: n))
            return ok(.createTeam(request), "New team \(request.name): \(n) \(agent.displayName)")
        case .addToTeam(let names, let teamName):
            guard let found = team(teamName, context) else { return fail("No team called \(teamName)") }
            switch needTargets(names) {
            case .failure(let reason): return .failure(reason)
            case .success(let members): return ok(.addToTeam(consoleIds: members.map(\.id), teamId: found.id), "Move \(list(members)) into \(found.name)")
            }
        case .ungroup(let teamName):
            guard let found = team(teamName, context) else { return fail("No team called \(teamName)") }
            return ok(.ungroup(teamId: found.id), "Ungroup \(found.name) (consoles stay)", confirm: true)
        case .link(let words), .unlink(let words):
            var consoles: [UUID] = [], teams: [UUID] = []
            for word in words {
                if let found = team(word, context) { teams.append(found.id); continue }
                let resolved = targets([word], context: context)
                if let first = resolved.unknown.first { return fail("No console or team called \(first)") }
                for member in resolved.members {
                    if member.agent == .zsh { return fail("\(member.name) is a Terminal and can't be linked") }
                    consoles.append(member.id)
                }
            }
            if case .link = action { return ok(.link(consoleIds: consoles, teamIds: teams), "Link \(words.joined(separator: ", "))") }
            return ok(.unlink(consoleIds: consoles, teamIds: teams), "Unlink \(words.joined(separator: ", "))")
        case .send(let words, let text):
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return fail("Nothing to send") }
            switch needTargets(words) {
            case .failure(let reason): return .failure(reason)
            case .success(let members):
                let agents = members.filter { $0.agent != .zsh }
                guard !agents.isEmpty else { return fail("Terminals don't receive messages") }
                return ok(.send(consoleIds: agents.map(\.id), text: text), verb("Send to", agents),
                          confirm: fromAI && agents.count > confirmSendAbove)
            }
        case .pause(let words), .resume(let words), .stop(let words):
            switch needTargets(words) {
            case .failure(let reason): return .failure(reason)
            case .success(let members):
                let ids = members.map(\.id)
                if case .pause = action { return ok(.pause(ids), verb("Pause", members)) }
                if case .resume = action { return ok(.resume(ids), verb("Resume", members)) }
                return ok(.stop(ids), verb("Stop", members), confirm: true)
            }
        case .closeTeam(let teamName):
            guard let found = team(teamName, context) else { return fail("No team called \(teamName)") }
            let n = context.members.filter { $0.teamId == found.id }.count
            return ok(.closeTeam(found.id), "Close the team \(found.name) (\(n) console\(n == 1 ? "" : "s"))", confirm: true)
        case .focus(let name):
            if let found = console(name, context) { return ok(.focus(found.id), "Show \(found.name)") }
            return fail("No console called \(name)")
        case .openMap:
            return ok(.openMap, "Open the board map")
        case .openLoops:
            return ok(.openLoops, "Open loops")
        case .handoff(let fromName, let destination):
            let source: FleetMember?
            if let fromName { source = console(fromName, context) } else { source = context.members.first { $0.id == context.selectedConsole } }
            guard let source else {
                return fail(fromName.map { "No console called \($0)" } ?? "Select the console to hand off from, or name it")
            }
            guard source.agent != .zsh else { return fail("\(source.name) is a Terminal: only Claude Code and Codex conversations can be handed off") }
            switch destination {
            case .newConsole(let agent):
                guard agent != .zsh else { return fail("Hand off to Claude Code or Codex") }
                return ok(.handoff(from: source.id, to: .newConsole(agent)), "Hand off \(source.name) → new \(agent.displayName)")
            case .console(let name):
                guard let target = console(name, context), target.agent != .zsh, target.id != source.id else {
                    return fail("No Claude Code or Codex console called \(name) to hand off to")
                }
                return ok(.handoff(from: source.id, to: .console(target.id)), "Hand off \(source.name) → \(target.name)")
            }
        case .deployPreset(let name):
            guard let preset = context.presets.first(where: { TextFold.key($0) == TextFold.key(name) }) else { return fail("No preset called \(name)") }
            return ok(.deployPreset(preset), "Deploy the preset \(preset)")
        case .message(let text):
            return ok(.message(text), "Send as a message")
        }
    }
}
