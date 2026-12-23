import Foundation

/// Per-console state machine. Pure: no I/O, no clocks except the `now` it is given.
public struct StatusModel: Sendable {
    public let agent: AgentKind
    public private(set) var state: ConsoleState = .ready
    public private(set) var detail: String?
    public private(set) var sessionId: String?
    public private(set) var lastAssistantMessage: String?
    public private(set) var lastTurnFinishedAt: Date?
    /// The last `StopFailure` of this process, until the next prompt or start.
    public private(set) var lastStopFailure: StopFailureKind?
    /// Once a console has spoken OSC 7501, it alone drives the state (hooks are async and late).
    private var sawProgramStatus = false

    public init(agent: AgentKind, sessionId: String?) {
        self.agent = agent
        self.sessionId = sessionId
    }

    /// Applies one event; returns true when anything observable changed.
    @discardableResult
    public mutating func apply(_ event: StatusEvent, now: Date = Date()) -> Bool {
        let before = (state, detail, sessionId, lastAssistantMessage, lastStopFailure)
        reduce(event, now: now)
        return before != (state, detail, sessionId, lastAssistantMessage, lastStopFailure)
    }

    private mutating func set(_ newState: ConsoleState, _ newDetail: String? = nil) {
        state = newState
        detail = newDetail
    }

    private mutating func reduce(_ event: StatusEvent, now: Date) {
        if case .processStarted = event {
            sawProgramStatus = false
            lastStopFailure = nil
            set(.ready)
            return
        }
        if case .launchFailed(let reason) = event {
            set(.error, reason)
            return
        }
        if case .processExited(let code) = event {
            set(.exited, Self.exitDetail(code: code, agent: agent))
            return
        }
        guard state != .exited, agent != .zsh else { return }

        switch event {
        case .programStatus(let update):
            sawProgramStatus = true
            switch update.state {
            case "working": set(.working, update.message)
            case "blocked": set(.needsYou, update.message ?? update.kind.map { "waiting for \($0)" })
            case "idle": set(.ready)
            case "done": set(.ready, update.message); lastTurnFinishedAt = now
            case "error": set(.error, update.message)
            default: break // "cleared": keep the last state until the process exits
            }

        case .hook(let hook):
            applyHook(hook, now: now)

        case .codexLog(let log):
            guard agent == .codex else { return }
            switch log {
            case .sessionMeta(let id, _): sessionId = id
            case .taskStarted: set(.working)
            case .taskComplete(let message):
                set(.ready, message)
                lastAssistantMessage = message
                lastTurnFinishedAt = now
            case .turnAborted: set(.ready)
            case .progress: if state == .needsYou { set(.working) }
            }

        case .notification(let notification):
            guard agent == .codex, notification.code == 9 else { return }
            if CodexNotification.needsUser(notification.text) {
                set(.needsYou, notification.text)
            } else {
                // Turn-complete texts are a preview of the reply, with no fixed prefix: the fallback.
                set(.ready, notification.text)
                lastTurnFinishedAt = now
            }

        case .processStarted, .processExited, .launchFailed:
            break
        }
    }

    private mutating func applyHook(_ hook: HookEvent, now: Date) {
        guard agent == .claude else { return }
        switch hook.name {
        case "SessionStart":
            if let id = hook.sessionId { sessionId = id }
        case "StopFailure":
            lastStopFailure = StopFailureKind(error: hook.error)
            set(.error, hook.error ?? "API error")
        case "Stop":
            if let message = hook.lastAssistantMessage { lastAssistantMessage = message }
            if !sawProgramStatus { set(.ready); lastTurnFinishedAt = now }
        case "UserPromptSubmit":
            lastStopFailure = nil
            if !sawProgramStatus { set(.working) }
        case "PermissionRequest":
            if !sawProgramStatus { set(.needsYou, hook.toolName.map { "approve \($0)" }) }
            else if state == .needsYou, let tool = hook.toolName, detail == nil { detail = "approve \(tool)" }
        case "Notification":
            let asksUser = hook.notificationType == "permission_prompt" || hook.notificationType == "elicitation_dialog"
            if asksUser && !sawProgramStatus { set(.needsYou, hook.message) }
        default:
            break // SessionEnd etc.: the PTY exit decides
        }
    }

    static func exitDetail(code: Int32, agent: AgentKind) -> String {
        if code == 127 && agent != .zsh { return "\(agent.rawValue) not found on PATH" }
        return "exited with code \(code)"
    }
}
