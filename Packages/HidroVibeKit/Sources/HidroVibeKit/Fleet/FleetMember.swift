// Packages/HidroVibeKit/Sources/HidroVibeKit/Fleet/FleetMember.swift
import Foundation

/// Whether a console may receive an orchestrator broadcast or a loop instruction now.
public enum SendEligibility: Equatable, Sendable {
    case eligible
    case terminal
    case notRunning
    case paused
    case resumePending
    /// A handoff brief is typed and waiting for the user's Enter: an Enter of ours would submit it.
    case draftPending
    case busy(ConsoleState)

    public static func check(agent: AgentKind, isRunning: Bool, isPaused: Bool, state: ConsoleState,
                             resumePending: Bool, hasUnsentDraft: Bool) -> SendEligibility {
        if agent == .zsh { return .terminal }
        if !isRunning { return .notRunning }
        if isPaused { return .paused }
        if resumePending { return .resumePending }
        if hasUnsentDraft { return .draftPending }
        if state != .ready { return .busy(state) }
        return .eligible
    }

    /// Completes "<name> …" in skip reports; nil when eligible.
    public var reason: String? {
        switch self {
        case .eligible: nil
        case .terminal: "is a Terminal"
        case .notRunning: "is not running"
        case .paused: "is paused"
        case .resumePending: "is waiting for its resume answer"
        case .draftPending: "has an unsent brief"
        case .busy(.working): "is working"
        case .busy(.needsYou): "is waiting on you"
        case .busy(.error): "has an error"
        case .busy(.exited): "has stopped"
        case .busy(.ready): nil
        }
    }
}

/// One console as the engines see it: plain values, built by the app from its live controllers.
public struct FleetMember: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var agent: AgentKind
    public var workspaceId: UUID
    public var teamId: UUID?
    public var state: ConsoleState
    public var stateSince: Date
    public var isRunning: Bool
    public var isPaused: Bool
    public var resumePending: Bool
    /// `ConsoleController.hasUnsentDraft`.
    public var hasUnsentDraft: Bool

    public init(id: UUID, name: String, agent: AgentKind, workspaceId: UUID, teamId: UUID?, state: ConsoleState,
                stateSince: Date, isRunning: Bool, isPaused: Bool, resumePending: Bool, hasUnsentDraft: Bool = false) {
        self.id = id; self.name = name; self.agent = agent; self.workspaceId = workspaceId; self.teamId = teamId
        self.state = state; self.stateSince = stateSince; self.isRunning = isRunning; self.isPaused = isPaused
        self.resumePending = resumePending; self.hasUnsentDraft = hasUnsentDraft
    }

    public var eligibility: SendEligibility {
        SendEligibility.check(agent: agent, isRunning: isRunning, isPaused: isPaused, state: state, resumePending: resumePending,
                              hasUnsentDraft: hasUnsentDraft)
    }
}
