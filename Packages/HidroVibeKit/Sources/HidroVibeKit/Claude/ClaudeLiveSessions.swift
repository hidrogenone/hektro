import Darwin
import Foundation

/// Reads Claude Code's live registry (~/.claude/sessions/<pid>.json) to see whether a session is
/// already open in another process. Undocumented format: read defensively, never the .key files.
public enum ClaudeLiveSessions {
    public static var defaultDirectory: URL {
        claudeConfigDir.appendingPathComponent("sessions", isDirectory: true)
    }

    static var claudeConfigDir: URL {
        let env = ProcessInfo.processInfo.environment
        return env["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
    }

    /// - Parameter excludingPid: a process that does not count, e.g. the console's own process that is
    ///   being stopped right now (it was only sent SIGHUP and may still be registered).
    public static func isLive(sessionId: String, directory: URL = defaultDirectory, excludingPid: pid_t? = nil,
                              isAlive: (pid_t) -> Bool = { kill($0, 0) == 0 }) -> Bool {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return false }
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  object["sessionId"] as? String == sessionId,
                  let pid = (object["pid"] as? NSNumber)?.int32Value else { continue }
            if pid != excludingPid, isAlive(pid) { return true }
        }
        return false
    }
}
