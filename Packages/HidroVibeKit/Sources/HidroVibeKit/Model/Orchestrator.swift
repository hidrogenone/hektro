import Foundation

/// One line of an orchestrator card's log.
public struct OrchestratorLogLine: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case you, sent, ai, error, info }
    public var at: Date
    public var kind: Kind
    public var text: String

    public init(at: Date, kind: Kind, text: String) { self.at = at; self.kind = kind; self.text = text }
}

/// A card that sends to the consoles and teams linked to it.
public struct OrchestratorRecord: Codable, Equatable, Sendable, Identifiable {
    public static let logLimit = 50

    public var id: UUID
    public var name: String
    public var frame: BoardRect
    public var linkedTeamIds: [UUID]
    public var linkedConsoleIds: [UUID]
    public var log: [OrchestratorLogLine]
    public var extra: [String: JSONValue] = [:]

    public init(id: UUID, name: String, frame: BoardRect, linkedTeamIds: [UUID], linkedConsoleIds: [UUID],
                log: [OrchestratorLogLine]) {
        self.id = id; self.name = name; self.frame = frame
        self.linkedTeamIds = linkedTeamIds; self.linkedConsoleIds = linkedConsoleIds; self.log = log
    }

    public mutating func appendLog(_ line: OrchestratorLogLine) {
        log.append(line)
        if log.count > Self.logLimit { log.removeFirst(log.count - Self.logLimit) }
    }

    private static let known: Set<String> = ["id", "name", "frame", "linkedTeamIds", "linkedConsoleIds", "log"]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        id = try c.decode(UUID.self, forKey: DynamicKey("id"))
        name = try c.decode(String.self, forKey: DynamicKey("name"))
        frame = try c.decode(BoardRect.self, forKey: DynamicKey("frame"))
        linkedTeamIds = try c.decodeIfPresent([UUID].self, forKey: DynamicKey("linkedTeamIds")) ?? []
        linkedConsoleIds = try c.decodeIfPresent([UUID].self, forKey: DynamicKey("linkedConsoleIds")) ?? []
        var unreadableLog: [JSONValue] = []
        log = try c.lossyArray(OrchestratorLogLine.self, forKey: "log", unreadable: &unreadableLog)
        extra = try c.unknownFields(known: Self.known)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        try c.encodeUnknownFields(extra)
        try c.encode(id, forKey: DynamicKey("id"))
        try c.encode(name, forKey: DynamicKey("name"))
        try c.encode(frame, forKey: DynamicKey("frame"))
        try c.encode(linkedTeamIds, forKey: DynamicKey("linkedTeamIds"))
        try c.encode(linkedConsoleIds, forKey: DynamicKey("linkedConsoleIds"))
        try c.encode(log, forKey: DynamicKey("log"))
    }
}
