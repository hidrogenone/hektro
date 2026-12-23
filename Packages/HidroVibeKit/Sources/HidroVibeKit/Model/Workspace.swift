import Foundation

public enum ConsoleState: String, Codable, Sendable {
    case ready, working, needsYou, error, exited
}

public struct BoardRect: Codable, Equatable, Sendable {
    public var x: Double, y: Double, w: Double, h: Double
    /// Fields written by a newer Hektro; carried through so an older build does not drop them.
    public var extra: [String: JSONValue] = [:]

    public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }

    private static let known: Set<String> = ["x", "y", "w", "h"]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        x = try c.decode(Double.self, forKey: DynamicKey("x"))
        y = try c.decode(Double.self, forKey: DynamicKey("y"))
        w = try c.decode(Double.self, forKey: DynamicKey("w"))
        h = try c.decode(Double.self, forKey: DynamicKey("h"))
        extra = try c.unknownFields(known: Self.known)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        try c.encodeUnknownFields(extra)
        try c.encode(x, forKey: DynamicKey("x"))
        try c.encode(y, forKey: DynamicKey("y"))
        try c.encode(w, forKey: DynamicKey("w"))
        try c.encode(h, forKey: DynamicKey("h"))
    }
}

/// Board point at the viewport centre, plus zoom.
public struct Camera: Codable, Equatable, Sendable {
    public var x: Double, y: Double, zoom: Double
    /// Fields written by a newer Hektro; carried through so an older build does not drop them.
    public var extra: [String: JSONValue] = [:]

    public init(x: Double, y: Double, zoom: Double) { self.x = x; self.y = y; self.zoom = zoom }
    public static let initial = Camera(x: 0, y: 0, zoom: 1)

    private static let known: Set<String> = ["x", "y", "zoom"]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        x = try c.decode(Double.self, forKey: DynamicKey("x"))
        y = try c.decode(Double.self, forKey: DynamicKey("y"))
        zoom = try c.decode(Double.self, forKey: DynamicKey("zoom"))
        extra = try c.unknownFields(known: Self.known)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        try c.encodeUnknownFields(extra)
        try c.encode(x, forKey: DynamicKey("x"))
        try c.encode(y, forKey: DynamicKey("y"))
        try c.encode(zoom, forKey: DynamicKey("zoom"))
    }
}

public struct ConsoleRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var agent: AgentKind
    public var name: String
    public var colorDot: String
    public var frame: BoardRect
    public var cwd: String
    public var sessionId: String?
    public var permissionMode: PermissionMode?
    public var createdAt: Date
    public var lastState: ConsoleState
    /// Conversation offered by "Continue where you left off?" until the user answers. Kept on disk
    /// so quitting again without answering does not lose it (sessionId holds the fresh session).
    public var resumeSessionId: String?
    /// The team frame this console belongs to; nil = on its own.
    public var teamId: UUID?
    /// The Claude account this console runs on; nil = Main. Stamped when the
    /// console is created; only "Continue on" and a removed account change it later.
    public var claudeAccountId: UUID?
    public var extra: [String: JSONValue] = [:]

    public init(id: UUID, agent: AgentKind, name: String, colorDot: String, frame: BoardRect, cwd: String,
                sessionId: String?, permissionMode: PermissionMode?, createdAt: Date, lastState: ConsoleState,
                resumeSessionId: String? = nil) {
        self.id = id; self.agent = agent; self.name = name; self.colorDot = colorDot; self.frame = frame
        self.cwd = cwd; self.sessionId = sessionId; self.permissionMode = permissionMode
        self.createdAt = createdAt; self.lastState = lastState; self.resumeSessionId = resumeSessionId
    }

    private static let known: Set<String> = ["id", "agent", "name", "colorDot", "frame", "cwd", "sessionId",
                                             "permissionMode", "createdAt", "lastState", "resumeSessionId", "teamId",
                                             "claudeAccountId"]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        id = try c.decode(UUID.self, forKey: DynamicKey("id"))
        agent = try c.decode(AgentKind.self, forKey: DynamicKey("agent"))
        name = try c.decode(String.self, forKey: DynamicKey("name"))
        colorDot = try c.decodeIfPresent(String.self, forKey: DynamicKey("colorDot")) ?? "#e8a33c"
        frame = try c.decode(BoardRect.self, forKey: DynamicKey("frame"))
        cwd = try c.decode(String.self, forKey: DynamicKey("cwd"))
        sessionId = try c.decodeIfPresent(String.self, forKey: DynamicKey("sessionId"))
        permissionMode = try c.decodeIfPresent(PermissionMode.self, forKey: DynamicKey("permissionMode"))
        createdAt = try c.decode(Date.self, forKey: DynamicKey("createdAt"))
        lastState = (try? c.decode(ConsoleState.self, forKey: DynamicKey("lastState"))) ?? .ready
        resumeSessionId = try c.decodeIfPresent(String.self, forKey: DynamicKey("resumeSessionId"))
        teamId = try c.decodeIfPresent(UUID.self, forKey: DynamicKey("teamId"))
        // `try?`, like lastState: a malformed id means Main and never fails the whole workspace.
        claudeAccountId = try? c.decodeIfPresent(UUID.self, forKey: DynamicKey("claudeAccountId"))
        extra = try c.unknownFields(known: Self.known)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        try c.encodeUnknownFields(extra)
        try c.encode(id, forKey: DynamicKey("id"))
        try c.encode(agent, forKey: DynamicKey("agent"))
        try c.encode(name, forKey: DynamicKey("name"))
        try c.encode(colorDot, forKey: DynamicKey("colorDot"))
        try c.encode(frame, forKey: DynamicKey("frame"))
        try c.encode(cwd, forKey: DynamicKey("cwd"))
        try c.encode(sessionId, forKey: DynamicKey("sessionId"))
        try c.encode(permissionMode, forKey: DynamicKey("permissionMode"))
        try c.encode(createdAt, forKey: DynamicKey("createdAt"))
        try c.encode(lastState, forKey: DynamicKey("lastState"))
        try c.encodeIfPresent(resumeSessionId, forKey: DynamicKey("resumeSessionId"))
        try c.encodeIfPresent(teamId, forKey: DynamicKey("teamId"))
        try c.encodeIfPresent(claudeAccountId, forKey: DynamicKey("claudeAccountId"))
    }

    /// A copy stamped with `account` when this is a Claude console; Codex and Terminal never carry one.
    public func withClaudeAccount(_ account: UUID?) -> ConsoleRecord {
        var copy = self
        copy.claudeAccountId = agent == .claude ? account : nil
        return copy
    }
}

public struct Workspace: Codable, Equatable, Sendable, Identifiable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: UUID
    public var name: String
    public var projectPath: String
    public var camera: Camera
    public var consoles: [ConsoleRecord]
    public var teams: [TeamRecord] = []
    public var orchestrators: [OrchestratorRecord] = []
    public var loops: [LoopRecord] = []
    /// Raw JSON of teams, orchestrators and loops (keys "teams", "orchestrators", "loops") that a newer
    /// Hektro wrote and this build could not read. Written back after the readable items on save.
    public var unreadable: [String: [JSONValue]] = [:]
    /// How many records were unreadable at load; the app shows a notice when it is not zero.
    public var droppedOnLoad: Int { unreadable.values.reduce(0) { $0 + $1.count } }
    public var savedAt: Date
    public var extra: [String: JSONValue] = [:]

    public static func new(name: String, projectPath: String) -> Workspace {
        Workspace(schemaVersion: currentSchemaVersion, id: UUID(), name: name, projectPath: projectPath,
                  camera: .initial, consoles: [], savedAt: Date())
    }

    public init(schemaVersion: Int, id: UUID, name: String, projectPath: String, camera: Camera,
                consoles: [ConsoleRecord], savedAt: Date) {
        self.schemaVersion = schemaVersion; self.id = id; self.name = name; self.projectPath = projectPath
        self.camera = camera; self.consoles = consoles; self.savedAt = savedAt
    }

    private static let known: Set<String> = ["schemaVersion", "id", "name", "projectPath", "camera", "consoles",
                                             "teams", "orchestrators", "loops", "savedAt"]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        schemaVersion = try c.decode(Int.self, forKey: DynamicKey("schemaVersion"))
        id = try c.decode(UUID.self, forKey: DynamicKey("id"))
        name = try c.decode(String.self, forKey: DynamicKey("name"))
        projectPath = try c.decode(String.self, forKey: DynamicKey("projectPath"))
        camera = try c.decodeIfPresent(Camera.self, forKey: DynamicKey("camera")) ?? .initial
        consoles = try c.decodeIfPresent([ConsoleRecord].self, forKey: DynamicKey("consoles")) ?? []
        var unreadableTeams: [JSONValue] = [], unreadableOrchestrators: [JSONValue] = [], unreadableLoops: [JSONValue] = []
        teams = try c.lossyArray(TeamRecord.self, forKey: "teams", unreadable: &unreadableTeams)
        orchestrators = try c.lossyArray(OrchestratorRecord.self, forKey: "orchestrators", unreadable: &unreadableOrchestrators)
        loops = try c.lossyArray(LoopRecord.self, forKey: "loops", unreadable: &unreadableLoops)
        unreadable = ["teams": unreadableTeams, "orchestrators": unreadableOrchestrators, "loops": unreadableLoops]
            .filter { !$0.value.isEmpty }
        savedAt = try c.decode(Date.self, forKey: DynamicKey("savedAt"))
        extra = try c.unknownFields(known: Self.known)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        try c.encodeUnknownFields(extra)
        try c.encode(schemaVersion, forKey: DynamicKey("schemaVersion"))
        try c.encode(id, forKey: DynamicKey("id"))
        try c.encode(name, forKey: DynamicKey("name"))
        try c.encode(projectPath, forKey: DynamicKey("projectPath"))
        try c.encode(camera, forKey: DynamicKey("camera"))
        try c.encode(consoles, forKey: DynamicKey("consoles"))
        try Self.encodeArray(teams, unreadable: unreadable["teams"] ?? [], key: "teams", into: &c)
        try Self.encodeArray(orchestrators, unreadable: unreadable["orchestrators"] ?? [], key: "orchestrators", into: &c)
        try Self.encodeArray(loops, unreadable: unreadable["loops"] ?? [], key: "loops", into: &c)
        try c.encode(savedAt, forKey: DynamicKey("savedAt"))
    }

    /// Readable items first, then the raw records this build could not read, so a newer Hektro's data
    /// is still on disk after this build saves.
    private static func encodeArray<T: Encodable>(_ items: [T], unreadable: [JSONValue], key: String,
                                                  into c: inout KeyedEncodingContainer<DynamicKey>) throws {
        var array = c.nestedUnkeyedContainer(forKey: DynamicKey(key))
        for item in items { try array.encode(item) }
        for raw in unreadable { try array.encode(raw) }
    }
}
