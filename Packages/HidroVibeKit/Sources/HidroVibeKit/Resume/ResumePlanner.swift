import Foundation

/// Rules and copy of the reopen flow.
public enum ResumePlanner {
    /// The conversation to offer: the persisted target first (an earlier offer not answered yet),
    /// then the current session — whichever still has a transcript.
    public static func offer(for console: ConsoleRecord, hasTranscript: (AgentKind, String) -> Bool) -> String? {
        guard console.agent != .zsh else { return nil }
        return [console.resumeSessionId, console.sessionId].compactMap { $0 }.first { hasTranscript(console.agent, $0) }
    }

    public static func offers(for workspace: Workspace, hasTranscript: (AgentKind, String) -> Bool) -> [UUID: String] {
        var offers: [UUID: String] = [:]
        for console in workspace.consoles {
            if let id = offer(for: console, hasTranscript: hasTranscript) { offers[console.id] = id }
        }
        return offers
    }

    /// Real typing ("typing begins a new conversation") answers No to a visible offer, and also clears a target that a
    /// failed resume left behind without a toast: otherwise that failed id would outrank, at the next
    /// launch, the session the user actually worked in.
    public static func shouldDeclineOnTyping(hasPendingOffer: Bool, resumeTarget: String?) -> Bool {
        hasPendingOffer || resumeTarget != nil
    }

    public static func restoredBanner(for agent: AgentKind) -> String? {
        switch agent {
        case .claude: "Starting Claude Code with your conversation…"
        case .codex: "Starting Codex with your conversation…"
        case .zsh: nil
        }
    }

    public static func globalPrompt(count: Int) -> String {
        count == 1 ? "1 console can resume its conversation" : "\(count) consoles can resume their conversation"
    }
}
