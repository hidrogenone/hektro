import Foundation

/// The `--settings` file given to every Claude console: `hooks`, plus a `statusLine` that reads the usage numbers and
/// then runs the user's own status line on the same input (the user's padding, refresh interval
/// and vim-indicator switch are copied into it). Nothing else: any other scalar key
/// (tui, model) would override the user's own settings.
public enum ClaudeHookSettings {
    public static let events = ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Notification",
                                "Stop", "StopFailure", "SessionEnd"]

    public static func json(hookBinaryPath: String, ownerStatusLine: OwnerStatusLine? = nil) throws -> Data {
        let command = AgentLauncher.shellQuote(hookBinaryPath) + " claude"
        var hooks: [String: Any] = [:]
        for event in events {
            var handler: [String: Any] = ["type": "command", "command": command]
            if event != "SessionStart" { handler["async"] = true } // SessionStart must deliver the session id
            hooks[event] = [["hooks": [handler]]]
        }
        let object: [String: Any] = [
            "hooks": hooks,
            "statusLine": ClaudeStatusLineSettings.entry(hookBinaryPath: hookBinaryPath, owner: ownerStatusLine),
        ]
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    public static func write(to url: URL, hookBinaryPath: String, ownerStatusLine: OwnerStatusLine? = nil) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try json(hookBinaryPath: hookBinaryPath, ownerStatusLine: ownerStatusLine).write(to: url, options: .atomic)
    }
}
