import Foundation

/// The throwaway folder a practice board lives in. Everything a practice
/// console could touch points inside it: the data folder, the project, the Claude and Codex folders,
/// and two stand-in "binaries". They exist only so `AgentLauncher` resolves an agent on a Mac with
/// none installed; `ScriptedPTYSpawner` never executes a spec, and if anything ever did run one,
/// it exits 0.
public struct PracticeSandbox: Equatable, Sendable {
    public static let folderPrefix = "Hektro-practice-"

    public let root: URL

    public var dataRoot: URL { root.appendingPathComponent("data", isDirectory: true) }
    public var projectPath: String { root.appendingPathComponent("project", isDirectory: true).path }
    public var binDirectory: URL { root.appendingPathComponent("bin", isDirectory: true) }
    var claudeSessionsDir: URL { root.appendingPathComponent("claude/sessions", isDirectory: true) }
    var claudeProjectsDir: URL { root.appendingPathComponent("claude/projects", isDirectory: true) }
    var codexSessionsRoot: URL { root.appendingPathComponent("codex/sessions", isDirectory: true) }
    var claudeStandIn: URL { binDirectory.appendingPathComponent("practice-claude") }
    var codexStandIn: URL { binDirectory.appendingPathComponent("practice-codex") }

    /// `HV_PRACTICE_DIR` (UI tests and by-effect checks) or the user's temporary folder.
    public static func parentDirectory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment["HV_PRACTICE_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return FileManager.default.temporaryDirectory
    }

    public static func create(in parent: URL) throws -> PracticeSandbox {
        let fileManager = FileManager.default
        let sandbox = PracticeSandbox(root: parent.appendingPathComponent(folderPrefix + UUID().uuidString, isDirectory: true))
        let project = URL(fileURLWithPath: sandbox.projectPath, isDirectory: true)
        for directory in [sandbox.dataRoot, project, sandbox.binDirectory, sandbox.claudeSessionsDir,
                          sandbox.claudeProjectsDir, sandbox.codexSessionsRoot] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try "# Practice project\n\nNothing here is real.\n".write(to: project.appendingPathComponent("README.md"),
                                                                 atomically: true, encoding: .utf8)
        for standIn in [sandbox.claudeStandIn, sandbox.codexStandIn] {
            try "#!/bin/sh\nexit 0\n".write(to: standIn, atomically: true, encoding: .utf8)
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: standIn.path)
        }
        return sandbox
    }

    /// No hook socket, no auto-approve, and every folder the controller reads inside the sandbox. With
    /// the defaults a practice console would read `~/.claude/sessions`, and its `RolloutMatcher` could
    /// bind a practice Codex card to a real Codex rollout written at the same moment.
    public func consoleEnvironment(base: [String: String]) -> ConsoleEnvironment {
        ConsoleEnvironment(socketPath: "", claudeSettingsPath: dataRoot.appendingPathComponent("hv-claude-settings.json").path,
                           baseEnvironment: base, searchPath: binDirectory.path,
                           codexSessionsRoot: codexSessionsRoot, claudeSessionsDir: claudeSessionsDir,
                           claudeProjectsDir: claudeProjectsDir,
                           claudeBinary: claudeStandIn.path, codexBinary: codexStandIn.path,
                           allowsAutoApprove: { _ in false })
    }

    public func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    /// Practice folders left by a crash or a quit mid-practice. Only folders older than `age` go:
    /// another Hektro (with its own data folder) may be practising in a newer one right now.
    @discardableResult
    public static func sweep(in parent: URL, olderThan age: TimeInterval = 86_400, now: Date = Date()) -> [URL] {
        let fileManager = FileManager.default
        let entries = (try? fileManager.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var removed: [URL] = []
        for url in entries where url.lastPathComponent.hasPrefix(folderPrefix) {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
            guard now.timeIntervalSince(modified) > age else { continue }
            try? fileManager.removeItem(at: url)
            removed.append(url)
        }
        return removed
    }
}
