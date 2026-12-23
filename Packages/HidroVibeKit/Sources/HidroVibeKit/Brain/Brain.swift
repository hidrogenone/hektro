// Packages/HidroVibeKit/Sources/HidroVibeKit/Brain/Brain.swift
import Foundation

public enum BrainOutcome: Equatable, Sendable {
    case actions(accepted: [ValidatedAction], rejected: [String], fromAI: Bool)
    /// The AI says the text was meant for the agents: send it as a message.
    case message
    case failed(String)
}

/// Local parser first; the user's own agent only for what it cannot parse.
public struct Brain: Sendable {
    public var runner: AgentRunner
    public var agent: BrainAgent

    public init(runner: AgentRunner, agent: BrainAgent) { self.runner = runner; self.agent = agent }

    public static let systemPrompt = """
    You control Hektro, a macOS board of coding-agent consoles (Claude Code, Codex, Terminal) grouped in teams and \
    linked to orchestrators. Turn the user's command into board actions. Use only names that appear in the board JSON. \
    Targets may be console names, team names, "all", "claude", "codex" or "terminal". At most 10 actions and at most \
    12 new consoles. If the text is work meant for the coding agents themselves (for example "fix the tests"), answer \
    kind "message" with no actions. Fill every field; use null when a field does not apply. Answer with JSON only.
    """

    public static let schema = #"""
    {"type":"object","additionalProperties":false,"required":["kind","actions"],"properties":{
     "kind":{"type":"string","enum":["actions","message"]},
     "actions":{"type":"array","maxItems":10,"items":{"type":"object","additionalProperties":false,
      "required":["type","agent","count","team","name","role","targets","text","from","to"],
      "properties":{
       "type":{"type":"string","enum":["spawn","createTeam","addToTeam","ungroup","link","unlink","send","pause","resume","stop","closeTeam","focus","openMap","openLoops","handoff","deployPreset"]},
       "agent":{"type":["string","null"],"enum":["claude","codex","terminal",null]},
       "count":{"type":["integer","null"]},
       "team":{"type":["string","null"]},
       "name":{"type":["string","null"]},
       "role":{"type":["string","null"],"enum":["frontend","backend","testing","review","design","docs","security","general",null]},
       "targets":{"type":["array","null"],"items":{"type":"string"}},
       "text":{"type":["string","null"]},
       "from":{"type":["string","null"]},
       "to":{"type":["string","null"]}}}}}}
    """#

    public func interpret(_ text: String, context: BoardContext, snapshot: BoardSnapshot) async -> BrainOutcome {
        let names = context.members.map(\.name) + context.teams.map(\.name)
        if let local = LocalCommandParser.parse(text, boardNames: names) {
            let result = ActionValidator.validate(local, context: context, fromAI: false)
            return .actions(accepted: result.accepted, rejected: result.rejected, fromAI: false)
        }
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-brain-cwd-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        let request = AgentRunRequest(agent: agent, systemPrompt: Self.systemPrompt,
                                      prompt: "Board:\n\(snapshot.json())\n\nCommand: \(text)",
                                      schema: Self.schema, cwd: empty, readsRepository: false)
        switch await runner.run(request) {
        case .failure(let error):
            return .failed("Brain unavailable: \(error.message)")
        case .success(let data):
            guard let parsed = Self.actions(fromAIJSON: data) else {
                return .failed("Brain unavailable: \(AgentRunError.invalidOutput("").message)")
            }
            if parsed.isMessage { return .message }
            var result = ActionValidator.validate(parsed.actions, context: context, fromAI: true)
            if parsed.unknown > 0 { result.rejected.append("\(parsed.unknown) unknown action\(parsed.unknown == 1 ? " was" : "s were") ignored") }
            return .actions(accepted: result.accepted, rejected: result.rejected, fromAI: true)
        }
    }

    private struct Answer: Decodable {
        var kind: String
        var actions: [Item]
        struct Item: Decodable {
            var type: String
            var agent: String?, count: Int?, team: String?, name: String?, role: String?
            var targets: [String]?, text: String?, from: String?, to: String?
        }
    }

    /// The AI's JSON as actions; unknown or incomplete items are counted, not run. Nil when the JSON
    /// is not the brain's shape at all.
    public static func actions(fromAIJSON data: Data) -> (actions: [BoardAction], isMessage: Bool, unknown: Int)? {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        if answer.kind == "message" { return ([], true, 0) }
        var actions: [BoardAction] = [], unknown = 0
        for item in answer.actions {
            if let action = action(item) { actions.append(action) } else { unknown += 1 }
        }
        return (actions, false, unknown)
    }

    private static func agent(_ text: String?) -> AgentKind? {
        switch text?.lowercased() {
        case "claude": .claude
        case "codex": .codex
        case "terminal": .zsh
        default: nil
        }
    }

    private static func action(_ item: Answer.Item) -> BoardAction? {
        let targets = item.targets ?? []
        switch item.type {
        case "spawn":
            return .spawn(agent: agent(item.agent) ?? .claude, count: item.count ?? 1, team: item.team)
        case "createTeam":
            return .createTeam(name: item.name, role: item.role.flatMap(TeamRole.init(rawValue:)) ?? .general,
                               agent: agent(item.agent) ?? .claude, count: item.count ?? 1)
        case "addToTeam": return item.team.map { .addToTeam(consoles: targets, team: $0) }
        case "ungroup": return item.team.map { .ungroup(team: $0) }
        case "link": return targets.isEmpty ? nil : .link(targets: targets)
        case "unlink": return targets.isEmpty ? nil : .unlink(targets: targets)
        case "send": return item.text.map { .send(targets: targets.isEmpty ? ["all"] : targets, text: $0) }
        case "pause": return targets.isEmpty ? nil : .pause(targets: targets)
        case "resume": return targets.isEmpty ? nil : .resume(targets: targets)
        case "stop": return targets.isEmpty ? nil : .stop(targets: targets)
        case "closeTeam": return item.team.map { .closeTeam(team: $0) }
        case "focus": return (item.name ?? targets.first).map { .focus(target: $0) }
        case "openMap": return .openMap
        case "openLoops": return .openLoops
        case "handoff":
            guard let to = item.to else { return nil }
            if let kind = agent(to), kind != .zsh { return .handoff(from: item.from, to: .newConsole(kind)) }
            return .handoff(from: item.from, to: .console(to))
        case "deployPreset": return item.name.map { .deployPreset(name: $0) }
        default: return nil
        }
    }
}
