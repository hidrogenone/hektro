import Foundation

/// What a team does; sets its frame tint.
public enum TeamRole: String, Codable, Sendable, CaseIterable {
    case frontend, backend, testing, review, design, docs, security, general

    public var displayName: String {
        switch self {
        case .frontend: "Frontend"
        case .backend: "Backend"
        case .testing: "Testing"
        case .review: "Review"
        case .design: "Design"
        case .docs: "Docs"
        case .security: "Security"
        case .general: "General"
        }
    }

    /// Frame and chip tint (sRGB hex). Backend is a light violet, not the selection purple.
    public var tintHex: String {
        switch self {
        case .frontend: "#e8a33c"
        case .backend: "#b49cff"
        case .testing: "#4cc38a"
        case .review: "#5b9cf6"
        case .design: "#e86fb0"
        case .docs: "#3fc7c7"
        case .security: "#f07c6c"
        case .general: "#9a9aa0"
        }
    }
}

/// A group of consoles drawn in one tinted frame. Membership lives on `ConsoleRecord.teamId`;
/// `frame` is derived from the members and stored so a restore can draw it before they are back.
public struct TeamRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var role: TeamRole
    public var frame: BoardRect
    public var createdAt: Date
    public var extra: [String: JSONValue] = [:]

    public init(id: UUID, name: String, role: TeamRole, frame: BoardRect, createdAt: Date) {
        self.id = id; self.name = name; self.role = role; self.frame = frame; self.createdAt = createdAt
    }

    private static let known: Set<String> = ["id", "name", "role", "frame", "createdAt"]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        id = try c.decode(UUID.self, forKey: DynamicKey("id"))
        name = try c.decode(String.self, forKey: DynamicKey("name"))
        role = TeamRole(rawValue: (try? c.decode(String.self, forKey: DynamicKey("role"))) ?? "") ?? .general
        frame = try c.decode(BoardRect.self, forKey: DynamicKey("frame"))
        createdAt = try c.decode(Date.self, forKey: DynamicKey("createdAt"))
        extra = try c.unknownFields(known: Self.known)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        try c.encodeUnknownFields(extra)
        try c.encode(id, forKey: DynamicKey("id"))
        try c.encode(name, forKey: DynamicKey("name"))
        try c.encode(role, forKey: DynamicKey("role"))
        try c.encode(frame, forKey: DynamicKey("frame"))
        try c.encode(createdAt, forKey: DynamicKey("createdAt"))
    }
}
