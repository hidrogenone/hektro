public enum AgentKind: String, Codable, Sendable, CaseIterable {
    case claude, codex, zsh

    public var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .zsh: "Terminal"
        }
    }
}

/// Claude Code permission modes; Codex honours only `.bypassPermissions` (YOLO).
public enum PermissionMode: String, Codable, Sendable, CaseIterable {
    case `default`, acceptEdits, plan, auto, bypassPermissions
}
