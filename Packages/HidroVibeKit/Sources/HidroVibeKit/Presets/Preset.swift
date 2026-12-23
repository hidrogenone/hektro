// Packages/HidroVibeKit/Sources/HidroVibeKit/Presets/Preset.swift
import Foundation

public struct PresetTeam: Codable, Equatable, Sendable {
    public var name: String
    public var role: TeamRole
    public var seats: [TeamSeat]
    public init(name: String, role: TeamRole, seats: [TeamSeat]) { self.name = name; self.role = role; self.seats = seats }
}

public struct PresetOrchestrator: Codable, Equatable, Sendable {
    public var name: String
    /// Indexes into `PresetRecord.teams`.
    public var teamIndexes: [Int]
    public init(name: String, teamIndexes: [Int]) { self.name = name; self.teamIndexes = teamIndexes }
}

/// A board layout to deploy in one go: structure only — no sessions, no paths.
public struct PresetRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var teams: [PresetTeam]
    public var orchestrators: [PresetOrchestrator]
    public var builtIn: Bool
    public init(id: UUID, name: String, teams: [PresetTeam], orchestrators: [PresetOrchestrator], builtIn: Bool) {
        self.id = id; self.name = name; self.teams = teams; self.orchestrators = orchestrators; self.builtIn = builtIn
    }
}

public enum PresetLibrary {
    public static let devHQ: PresetRecord = {
        let four = Array(repeating: TeamSeat(agent: .claude, permissionMode: nil), count: 4)
        return PresetRecord(id: UUID(uuidString: "D0D0D0D0-0000-4000-8000-000000000001")!, name: "Dev HQ",
                            teams: [PresetTeam(name: "Frontend", role: .frontend, seats: four),
                                    PresetTeam(name: "Backend", role: .backend, seats: four),
                                    PresetTeam(name: "Review", role: .review, seats: four)],
                            orchestrators: [PresetOrchestrator(name: "Orchestrator", teamIndexes: [0, 1, 2])], builtIn: true)
    }()

    public static let builtIns = [devHQ]

    /// Teams (members in board order, with their modes) and orchestrators linked to those teams.
    /// Consoles outside teams and direct console links are not part of a preset.
    public static func capture(name: String, workspace: Workspace) -> PresetRecord {
        let teams = workspace.teams.map { team in
            PresetTeam(name: team.name, role: team.role,
                       seats: workspace.consoles.filter { $0.teamId == team.id }.map { TeamSeat(agent: $0.agent, permissionMode: $0.permissionMode) })
        }
        let index = Dictionary(uniqueKeysWithValues: workspace.teams.enumerated().map { ($0.element.id, $0.offset) })
        let orchestrators = workspace.orchestrators.map { o in
            PresetOrchestrator(name: o.name, teamIndexes: o.linkedTeamIds.compactMap { index[$0] })
        }
        return PresetRecord(id: UUID(), name: name, teams: teams, orchestrators: orchestrators, builtIn: false)
    }
}

/// `presets.json` in the data folder (honours HV_DATA_DIR through the store root).
public final class PresetStore: @unchecked Sendable {
    private let file: URL
    private let lock = NSLock()

    public init(root: URL) { file = root.appendingPathComponent("presets.json") }

    public func load() -> [PresetRecord] {
        lock.withLock { PresetLibrary.builtIns + read().saved }
    }

    public func save(_ preset: PresetRecord) throws {
        try lock.withLock {
            let current = read()
            try write(current.saved.filter { $0.id != preset.id } + [preset], unreadable: current.unreadable, corrupt: current.corrupt)
        }
    }

    public func delete(_ id: UUID) throws {
        try lock.withLock {
            let current = read()
            try write(current.saved.filter { $0.id != id }, unreadable: current.unreadable, corrupt: current.corrupt)
        }
    }

    /// Readable user presets, the raw entries this build cannot read (kept so a save writes them back),
    /// and whether the file exists but is not a JSON array at all.
    private func read() -> (saved: [PresetRecord], unreadable: [JSONValue], corrupt: Bool) {
        guard let data = try? Data(contentsOf: file) else { return ([], [], false) }
        guard let items = try? WorkspaceStore.decoder.decode([Lossy<PresetRecord>].self, from: data) else { return ([], [], true) }
        return (items.compactMap(\.value).filter { !$0.builtIn }, items.compactMap(\.raw), false)
    }

    private func write(_ list: [PresetRecord], unreadable: [JSONValue], corrupt: Bool) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if corrupt {
            let stamp = DateFormatter()
            stamp.locale = Locale(identifier: "en_US_POSIX")
            stamp.dateFormat = "yyyyMMdd-HHmmss"
            let backup = file.deletingLastPathComponent().appendingPathComponent("presets.json.bak-\(stamp.string(from: Date()))")
            try? fm.removeItem(at: backup)
            try fm.moveItem(at: file, to: backup)
        }
        var out = try JSONSerialization.jsonObject(with: WorkspaceStore.encoder.encode(list)) as? [Any] ?? []
        for raw in unreadable { out.append(try JSONSerialization.jsonObject(with: WorkspaceStore.encoder.encode(raw), options: .fragmentsAllowed)) }
        try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]).write(to: file, options: .atomic)
    }
}
