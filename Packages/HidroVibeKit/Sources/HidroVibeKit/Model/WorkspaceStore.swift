import CryptoKit
import Foundation

public struct RecentProject: Codable, Equatable, Sendable {
    public var path: String
    public var lastOpenedAt: Date
    /// The workspace tab that was active when the project was last used.
    public var lastWorkspaceId: UUID?

    /// Fields written by a newer Hektro; carried through so an older build does not drop them.
    public var extra: [String: JSONValue] = [:]

    public init(path: String, lastOpenedAt: Date, lastWorkspaceId: UUID? = nil) {
        self.path = path; self.lastOpenedAt = lastOpenedAt; self.lastWorkspaceId = lastWorkspaceId
    }

    private static let known: Set<String> = ["path", "lastOpenedAt", "lastWorkspaceId"]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: DynamicKey.self)
        path = try c.decode(String.self, forKey: DynamicKey("path"))
        lastOpenedAt = try c.decode(Date.self, forKey: DynamicKey("lastOpenedAt"))
        lastWorkspaceId = try? c.decodeIfPresent(UUID.self, forKey: DynamicKey("lastWorkspaceId"))
        extra = try c.unknownFields(known: Self.known)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: DynamicKey.self)
        try c.encodeUnknownFields(extra)
        try c.encode(path, forKey: DynamicKey("path"))
        try c.encode(lastOpenedAt, forKey: DynamicKey("lastOpenedAt"))
        try c.encodeIfPresent(lastWorkspaceId, forKey: DynamicKey("lastWorkspaceId"))
    }
}

/// Reads and writes everything Hektro keeps on disk.
public final class WorkspaceStore: @unchecked Sendable {
    public let root: URL
    private let fileManager = FileManager.default
    private let lock = NSLock()

    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    public init(root: URL) {
        self.root = root
    }

    /// Folder name under `~/Library/Application Support`. The product was called HidroVibe first
    /// and Hydrion after that.
    public static let dataFolderName = "Hektro"
    /// Earlier folder names, newest first. `resolveRoot` renames the first one that exists.
    public static let legacyDataFolderNames = ["Hydrion", "HidroVibe"]
    /// The Release app's bundle id: the only one that owns the `Hektro` folder and may move the legacy ones.
    public static let releaseBundleId = "com.hidrogenone.Hektro"
    /// Where every other id (a Debug build, a rehearsal build, tests, `swift test`) keeps its boards when
    /// its id has no suffix to derive a name from.
    public static let debugDataFolderName = "Hektro-dev"

    /// The data folder follows the running app's bundle id, not the build configuration.
    /// Exactly `com.hidrogenone.Hektro` is `Hektro`; `com.hidrogenone.Hektro<suffix>` is `Hektro` + the
    /// suffix with dots turned into dashes (`.dev` is `Hektro-dev`, `.rehearsal` is `Hektro-rehearsal`);
    /// nil or any other id is `Hektro-dev`, never the real folder.
    public static func dataFolderName(bundleId: String?) -> String {
        guard let bundleId else { return debugDataFolderName }
        if bundleId == releaseBundleId { return dataFolderName }
        guard bundleId.hasPrefix(releaseBundleId + ".") else { return debugDataFolderName }
        let suffix = bundleId.dropFirst(releaseBundleId.count).replacingOccurrences(of: ".", with: "-")
        return dataFolderName + suffix
    }

    private static func applicationSupport(under home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    /// Where the data lives. Pure: never touches the disk (see `resolveRoot` for the one-time move).
    public static func defaultRoot(bundleId: String? = Bundle.main.bundleIdentifier,
                                   environment: [String: String] = ProcessInfo.processInfo.environment,
                                   home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        if let override = environment["HV_DATA_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return applicationSupport(under: home).appendingPathComponent(dataFolderName(bundleId: bundleId), isDirectory: true)
    }

    /// `defaultRoot`, after the one-time move of an older data folder:
    /// - `HV_DATA_DIR` set: that folder, and nothing is moved.
    /// - `Hektro` does not exist and an older folder does: the first one of `legacyDataFolderNames`
    ///   (newest first) that is a directory is renamed to `Hektro` (never copied and deleted), on the
    ///   same volume, so it is atomic. Any older folder after it is left alone. If the rename throws,
    ///   `onMoveFailure` gets the error and the folder that was chosen is returned for this launch, so
    ///   the workspaces never look lost; the next launch tries again.
    /// - `Hektro` exists, or no older folder does: `Hektro`. Nothing is created or moved here.
    /// - `bundleId`: the folder is `dataFolderName(bundleId:)`, and the move above runs ONLY
    ///   when the id is exactly `releaseBundleId`: the legacy folders are the user's.
    public static func resolveRoot(bundleId: String? = Bundle.main.bundleIdentifier,
                                   environment: [String: String] = ProcessInfo.processInfo.environment,
                                   home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                   fileManager: FileManager = .default,
                                   onMoveFailure: (Error) -> Void = { _ in }) -> URL {
        let root = defaultRoot(bundleId: bundleId, environment: environment, home: home)
        if let override = environment["HV_DATA_DIR"], !override.isEmpty { return root }
        if bundleId != releaseBundleId { return root }
        guard !fileManager.fileExists(atPath: root.path) else { return root }
        let support = applicationSupport(under: home)
        for name in legacyDataFolderNames {
            let legacy = support.appendingPathComponent(name, isDirectory: true)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: legacy.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            do {
                try fileManager.moveItem(at: legacy, to: root)
                return root
            } catch {
                onMoveFailure(error)
                return legacy
            }
        }
        return root
    }

    public var claudeSettingsURL: URL { root.appendingPathComponent("hv-claude-settings.json") }
    public var socketURL: URL { root.appendingPathComponent("run/hv.sock") }
    private var projectsURL: URL { root.appendingPathComponent("projects.json") }

    public func projectDirectory(for projectPath: String) -> URL {
        let digest = SHA256.hash(data: Data(projectPath.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent("workspaces/\(digest)", isDirectory: true)
    }

    public struct LoadResult: Sendable {
        public var workspaces: [Workspace]
        public var quarantined: [URL]
    }

    public func loadWorkspaces(projectPath: String) -> LoadResult {
        lock.lock(); defer { lock.unlock() }
        let directory = projectDirectory(for: projectPath)
        guard let files = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return LoadResult(workspaces: [], quarantined: [])
        }
        var workspaces: [Workspace] = []
        var quarantined: [URL] = []
        for file in files where file.pathExtension == "json" && !file.lastPathComponent.contains(".corrupt-") {
            // A read failure (permissions, a file mid-sync) is transient: skip it for this load and
            // leave it where it is. Only content that fails to decode is moved aside.
            guard let data = try? Data(contentsOf: file) else { continue }
            do {
                workspaces.append(try Self.decoder.decode(Workspace.self, from: data))
            } catch {
                let stamp = Self.stampFormatter.string(from: Date())
                let target = directory.appendingPathComponent(
                    "\(file.deletingPathExtension().lastPathComponent).corrupt-\(stamp).json")
                // If the move fails the file stays put; report it anyway so the caller can warn.
                quarantined.append((try? fileManager.moveItem(at: file, to: target)) != nil ? target : file)
            }
        }
        workspaces.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return LoadResult(workspaces: workspaces, quarantined: quarantined)
    }

    /// Atomic write (temp file + rename) of one workspace.
    public func save(_ workspace: Workspace) throws {
        lock.lock(); defer { lock.unlock() }
        var copy = workspace
        copy.savedAt = Date()
        let directory = projectDirectory(for: workspace.projectPath)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.encoder.encode(copy).write(to: directory.appendingPathComponent("\(workspace.id.uuidString).json"),
                                             options: .atomic)
    }

    public func delete(workspaceId: UUID, projectPath: String) {
        lock.lock(); defer { lock.unlock() }
        let file = projectDirectory(for: projectPath).appendingPathComponent("\(workspaceId.uuidString).json")
        try? fileManager.removeItem(at: file)
    }

    public func recentProjects() -> [RecentProject] {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: projectsURL),
              let projects = try? Self.decoder.decode([RecentProject].self, from: data) else { return [] }
        return projects.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
    }

    /// Moves `path` to the top (newest). Its remembered tab and unknown fields are kept.
    public func touchProject(path: String, now: Date = Date()) {
        var projects = recentProjects()
        var entry = projects.first { $0.path == path } ?? RecentProject(path: path, lastOpenedAt: now)
        entry.lastOpenedAt = now
        projects.removeAll { $0.path == path }
        projects.insert(entry, at: 0)
        writeProjects(Array(projects.prefix(20)))
    }

    private func writeProjects(_ projects: [RecentProject]) {
        lock.lock(); defer { lock.unlock() }
        try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try? Self.encoder.encode(projects).write(to: projectsURL, options: .atomic)
    }

    /// The workspace tab last active in `projectPath`, if it was remembered.
    public func lastWorkspaceId(projectPath: String) -> UUID? {
        recentProjects().first { $0.path == projectPath }?.lastWorkspaceId
    }

    /// Remembers `workspaceId` as the active tab of `projectPath` (an entry `touchProject` created).
    public func rememberWorkspace(_ workspaceId: UUID, projectPath: String) {
        var projects = recentProjects()
        guard let index = projects.firstIndex(where: { $0.path == projectPath }),
              projects[index].lastWorkspaceId != workspaceId else { return }
        projects[index].lastWorkspaceId = workspaceId
        writeProjects(projects)
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()
}
