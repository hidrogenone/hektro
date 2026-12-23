import Foundation

/// When a loop fires. Encoded as {"kind": …} so a newer kind fails alone (Lossy).
public enum LoopTrigger: Equatable, Sendable {
    case schedule(minutes: Int)
    case agentFinished
    case outputContains(text: String, isRegex: Bool)
}

public enum LoopTarget: Equatable, Sendable {
    case allConsoles
    case team(UUID)
    case consoles([UUID])
}

public enum LoopGoal: Equatable, Sendable {
    /// A shell command run in the project folder; exit 0 = goal reached.
    case commandPasses(String)
    /// A read-only agent answers this question about the repository.
    case agentJudges(String)
}

public struct LoopStop: Codable, Equatable, Sendable {
    public var afterRuns: Int?
    public var afterMinutes: Int?
    public var goal: LoopGoal?

    public init(afterRuns: Int?, afterMinutes: Int?, goal: LoopGoal?) {
        self.afterRuns = afterRuns; self.afterMinutes = afterMinutes; self.goal = goal
    }

    /// No condition at all: the loop runs until switched off.
    public var isEmpty: Bool { afterRuns == nil && afterMinutes == nil && goal == nil }
}

public struct LoopRecord: Codable, Equatable, Sendable, Identifiable {
    public static let minimumMinutes = 5
    public static let maxEnabledPerWorkspace = 20

    public var id: UUID
    public var name: String
    public var instruction: String
    public var trigger: LoopTrigger
    public var target: LoopTarget
    public var stop: LoopStop
    public var keepRunningInOtherTabs: Bool
    public var enabled: Bool
    public var runs: Int
    /// Set when the loop is switched on; the schedule and the time limit count from here.
    public var startedAt: Date?
    public var lastRunAt: Date?
    /// "Run 4 · sent 2 · skipped 1 (Maya is working)" or why it stopped.
    public var lastResult: String?
    public var consecutiveCheckFailures: Int
    public var createdAt: Date
    public var extra: [String: JSONValue] = [:]

    public init(id: UUID, name: String, instruction: String, trigger: LoopTrigger, target: LoopTarget, stop: LoopStop,
                keepRunningInOtherTabs: Bool, enabled: Bool, runs: Int, startedAt: Date?, lastRunAt: Date?,
                lastResult: String?, consecutiveCheckFailures: Int, createdAt: Date) {
        self.id = id; self.name = name; self.instruction = instruction; self.trigger = trigger; self.target = target
        self.stop = stop; self.keepRunningInOtherTabs = keepRunningInOtherTabs; self.enabled = enabled; self.runs = runs
        self.startedAt = startedAt; self.lastRunAt = lastRunAt; self.lastResult = lastResult
        self.consecutiveCheckFailures = consecutiveCheckFailures; self.createdAt = createdAt
    }

    private static let known: Set<String> = ["id", "name", "instruction", "trigger", "target", "stop",
                                             "keepRunningInOtherTabs", "enabled", "runs", "startedAt", "lastRunAt",
                                             "lastResult", "consecutiveCheckFailures", "createdAt"]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        id = try c.decode(UUID.self, forKey: DynamicKey("id"))
        name = try c.decode(String.self, forKey: DynamicKey("name"))
        instruction = try c.decode(String.self, forKey: DynamicKey("instruction"))
        trigger = try c.decode(LoopTrigger.self, forKey: DynamicKey("trigger"))
        target = try c.decode(LoopTarget.self, forKey: DynamicKey("target"))
        stop = try c.decodeIfPresent(LoopStop.self, forKey: DynamicKey("stop")) ?? LoopStop(afterRuns: nil, afterMinutes: nil, goal: nil)
        keepRunningInOtherTabs = try c.decodeIfPresent(Bool.self, forKey: DynamicKey("keepRunningInOtherTabs")) ?? false
        enabled = try c.decodeIfPresent(Bool.self, forKey: DynamicKey("enabled")) ?? false
        runs = try c.decodeIfPresent(Int.self, forKey: DynamicKey("runs")) ?? 0
        startedAt = try c.decodeIfPresent(Date.self, forKey: DynamicKey("startedAt"))
        lastRunAt = try c.decodeIfPresent(Date.self, forKey: DynamicKey("lastRunAt"))
        lastResult = try c.decodeIfPresent(String.self, forKey: DynamicKey("lastResult"))
        consecutiveCheckFailures = try c.decodeIfPresent(Int.self, forKey: DynamicKey("consecutiveCheckFailures")) ?? 0
        createdAt = try c.decode(Date.self, forKey: DynamicKey("createdAt"))
        extra = try c.unknownFields(known: Self.known)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        try c.encodeUnknownFields(extra)
        try c.encode(id, forKey: DynamicKey("id"))
        try c.encode(name, forKey: DynamicKey("name"))
        try c.encode(instruction, forKey: DynamicKey("instruction"))
        try c.encode(trigger, forKey: DynamicKey("trigger"))
        try c.encode(target, forKey: DynamicKey("target"))
        try c.encode(stop, forKey: DynamicKey("stop"))
        try c.encode(keepRunningInOtherTabs, forKey: DynamicKey("keepRunningInOtherTabs"))
        try c.encode(enabled, forKey: DynamicKey("enabled"))
        try c.encode(runs, forKey: DynamicKey("runs"))
        try c.encodeIfPresent(startedAt, forKey: DynamicKey("startedAt"))
        try c.encodeIfPresent(lastRunAt, forKey: DynamicKey("lastRunAt"))
        try c.encodeIfPresent(lastResult, forKey: DynamicKey("lastResult"))
        try c.encode(consecutiveCheckFailures, forKey: DynamicKey("consecutiveCheckFailures"))
        try c.encode(createdAt, forKey: DynamicKey("createdAt"))
    }
}

// MARK: Coding of the enums ({"kind": …})

private enum KindKeys: String, CodingKey { case kind, minutes, text, isRegex, id, ids, command, question }

extension LoopTrigger: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: KindKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "schedule": self = .schedule(minutes: try c.decode(Int.self, forKey: .minutes))
        case "agentFinished": self = .agentFinished
        case "outputContains":
            self = .outputContains(text: try c.decode(String.self, forKey: .text),
                                   isRegex: try c.decodeIfPresent(Bool.self, forKey: .isRegex) ?? false)
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown loop trigger \(other)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: KindKeys.self)
        switch self {
        case .schedule(let minutes): try c.encode("schedule", forKey: .kind); try c.encode(minutes, forKey: .minutes)
        case .agentFinished: try c.encode("agentFinished", forKey: .kind)
        case .outputContains(let text, let isRegex):
            try c.encode("outputContains", forKey: .kind); try c.encode(text, forKey: .text); try c.encode(isRegex, forKey: .isRegex)
        }
    }
}

extension LoopTarget: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: KindKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "all": self = .allConsoles
        case "team": self = .team(try c.decode(UUID.self, forKey: .id))
        case "consoles": self = .consoles(try c.decode([UUID].self, forKey: .ids))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown loop target \(other)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: KindKeys.self)
        switch self {
        case .allConsoles: try c.encode("all", forKey: .kind)
        case .team(let id): try c.encode("team", forKey: .kind); try c.encode(id, forKey: .id)
        case .consoles(let ids): try c.encode("consoles", forKey: .kind); try c.encode(ids, forKey: .ids)
        }
    }
}

extension LoopGoal: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: KindKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "command": self = .commandPasses(try c.decode(String.self, forKey: .command))
        case "judge": self = .agentJudges(try c.decode(String.self, forKey: .question))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown loop goal \(other)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: KindKeys.self)
        switch self {
        case .commandPasses(let command): try c.encode("command", forKey: .kind); try c.encode(command, forKey: .command)
        case .agentJudges(let question): try c.encode("judge", forKey: .kind); try c.encode(question, forKey: .question)
        }
    }
}
