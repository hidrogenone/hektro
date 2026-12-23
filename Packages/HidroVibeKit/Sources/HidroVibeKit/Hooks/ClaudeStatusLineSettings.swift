import Foundation

/// The user's own Claude status line. Hektro's status line reads the usage numbers, then runs
/// this command on the same input, so the terminal shows exactly what it showed without Hektro.
public struct OwnerStatusLine: Equatable, Sendable {
    public var command: String
    public var padding: Int?
    public var refreshInterval: Int?
    public var hideVimModeIndicator: Bool?

    public init(command: String, padding: Int? = nil, refreshInterval: Int? = nil, hideVimModeIndicator: Bool? = nil) {
        self.command = command; self.padding = padding; self.refreshInterval = refreshInterval
        self.hideVimModeIndicator = hideVimModeIndicator
    }
}

public enum ClaudeStatusLineSettings {
    /// `$CLAUDE_CONFIG_DIR/settings.json`, else `~/.claude/settings.json`.
    public static func userSettingsURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let dir = environment["CLAUDE_CONFIG_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: (dir as NSString).expandingTildeInPath, isDirectory: true)
                .appendingPathComponent("settings.json")
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    }

    /// The `statusLine` of one settings file when it is a command; nil for a missing, unreadable or malformed file.
    public static func read(_ url: URL) -> OwnerStatusLine? {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let line = object["statusLine"] as? [String: Any],
              line["type"] as? String == "command",
              let command = line["command"] as? String,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return OwnerStatusLine(command: command, padding: integer(line["padding"]),
                               refreshInterval: integer(line["refreshInterval"]),
                               hideVimModeIndicator: boolean(line["hideVimModeIndicator"]))
    }

    /// Claude Code's order for a console in `cwd`: the local project file, the shared project file, then the user's.
    /// The first file with a usable status line wins.
    public static func resolve(cwd: String, userSettingsURL: URL) -> OwnerStatusLine? {
        let project = URL(fileURLWithPath: cwd, isDirectory: true).appendingPathComponent(".claude")
        for url in [project.appendingPathComponent("settings.local.json"),
                    project.appendingPathComponent("settings.json"),
                    userSettingsURL] {
            if let line = read(url) { return line }
        }
        return nil
    }

    /// The `statusLine` object of Hektro's `--settings` file. Only the user's padding, refresh interval and vim-indicator switch are copied;
    /// the command itself travels in each console's environment (`AgentLauncher.statusLineCommandVariable`).
    public static func entry(hookBinaryPath: String, owner: OwnerStatusLine?) -> [String: Any] {
        var entry: [String: Any] = ["type": "command",
                                    "command": AgentLauncher.shellQuote(hookBinaryPath) + " claude statusline"]
        if let padding = owner?.padding { entry["padding"] = padding }
        if let refresh = owner?.refreshInterval { entry["refreshInterval"] = refresh }
        if let hide = owner?.hideVimModeIndicator { entry["hideVimModeIndicator"] = hide }
        return entry
    }

    /// A JSON boolean only (not 0/1, not a string).
    static func boolean(_ raw: Any?) -> Bool? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    static func integer(_ raw: Any?) -> Int? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite else { return nil }
        return number.intValue
    }
}
