import Foundation

/// Does a conversation still exist on disk? Used so "Resume …?" is only offered for real chats.
public enum TranscriptLocator {
    public static var defaultClaudeProjectsDir: URL {
        ClaudeLiveSessions.claudeConfigDir.appendingPathComponent("projects", isDirectory: true)
    }

    public static func hasTranscript(agent: AgentKind, sessionId: String,
                                     claudeProjectsDir: URL = defaultClaudeProjectsDir,
                                     codexSessionsRoot: URL = CodexRollout.defaultSessionsRoot) -> Bool {
        switch agent {
        case .zsh:
            return false
        case .codex:
            return CodexRollout.file(forSessionId: sessionId, sessionsRoot: codexSessionsRoot) != nil
        case .claude:
            // The project folder name is an internal encoding of the cwd: look in every folder.
            let fm = FileManager.default
            guard let projects = try? fm.contentsOfDirectory(at: claudeProjectsDir, includingPropertiesForKeys: nil) else { return false }
            return projects.contains { fm.fileExists(atPath: $0.appendingPathComponent("\(sessionId).jsonl").path) }
        }
    }
}
