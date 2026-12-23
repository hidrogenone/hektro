/// Facts read from a Codex rollout JSONL line.
public enum CodexLogEvent: Equatable, Sendable {
    case sessionMeta(id: String, cwd: String)
    case taskStarted
    case taskComplete(lastMessage: String?)
    case turnAborted
    /// A tool OUTPUT line was written: a tool finished (e.g. the one the user just approved).
    /// Tool CALL lines are written before the approval prompt, so they are not progress.
    case progress
}

/// Everything that can change a console's status.
public enum StatusEvent: Equatable, Sendable {
    case processStarted
    case processExited(code: Int32)
    /// The console could not be launched for a reason Hektro knows: a token
    /// account whose token is missing or unreadable. Shown as an error with this reason.
    case launchFailed(reason: String)
    case programStatus(ProgramStatusUpdate)
    case hook(HookEvent)
    case codexLog(CodexLogEvent)
    case notification(TerminalNotification)
}

public enum CodexNotification {
    /// Codex OSC 9 texts (codex-rs/tui chatwidget notifications, present in 0.155.1):
    /// exec "Approval requested: <cmd>", MCP "Approval requested by <server>",
    /// patch "Codex wants to edit <path>". Turn-complete texts are a preview of the agent's reply,
    /// so matching is anchored and case-sensitive: a reply can never match by accident.
    public static let approvalPrefixes = ["Approval requested", "Codex wants to edit"]

    /// Texts that ask the user to choose, not to approve: "Plan mode prompt: <title>" (the
    /// "Implement this plan?" picker and Plan-mode questions). Codex is blocked on the user.
    public static let needsInputPrefixes = ["Plan mode prompt: "]

    /// NEEDS YOU: an approval request or a Plan-mode prompt. Every other text is turn-complete.
    public static func needsUser(_ text: String) -> Bool {
        isApprovalRequest(text) || needsInputPrefixes.contains { text.hasPrefix($0) }
    }

    public static func isApprovalRequest(_ text: String) -> Bool {
        approvalPrefixes.contains { text.hasPrefix($0) }
    }
}
