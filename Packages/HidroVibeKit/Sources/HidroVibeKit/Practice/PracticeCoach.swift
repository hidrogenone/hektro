import Foundation

public struct PracticeRoles: Equatable, Sendable {
    public var claude: UUID
    public var codex: UUID
    public var zsh: UUID

    public init(claude: UUID, codex: UUID, zsh: UUID) { self.claude = claude; self.codex = codex; self.zsh = zsh }
}

public enum PracticeTick: String, CaseIterable, Sendable {
    case pan, zoom, fit, move, resize

    public var label: String {
        switch self {
        case .pan: "Pan"
        case .zoom: "Zoom"
        case .fit: "Fit all"
        case .move: "Move"
        case .resize: "Resize"
        }
    }
}

/// The six exercises of the practice board.
public enum PracticeExercise: Int, CaseIterable, Sendable {
    case moveAround, talk, arrange, answer, spawn, resume

    public var number: Int { rawValue + 1 }

    public var title: String {
        switch self {
        case .moveAround: "Move around"
        case .talk: "Talk to a console"
        case .arrange: "Arrange cards"
        case .answer: "Answer a request"
        case .spawn: "Start a console"
        case .resume: "Pick up where you left off"
        }
    }

    public var instructions: String {
        switch self {
        case .moveAround: "Drag the empty board, or swipe with two fingers, to pan. Pinch, or press ⌘+ and ⌘−, to zoom. Press ⌘1 to fit everything."
        case .talk: "Click inside practice-claude, type anything, press Return."
        case .arrange: "Drag a card by its title bar to move it. Drag a corner to resize it."
        case .answer: "practice-codex needs you. Click it and press 1 to allow."
        case .spawn: "Press ⌘N, or use the new-console button in the left rail."
        case .resume: "Hektro offers to resume your conversations when you come back. Click Yes on “Continue every conversation?”."
        }
    }

    /// Exercises done by ticking boxes; the others finish on one event.
    public var ticks: [PracticeTick] {
        switch self {
        case .moveAround: [.pan, .zoom, .fit]
        case .arrange: [.move, .resize]
        default: []
        }
    }
}

/// Which exercise is on, and when it is done. Pure; the app performs each exercise's side effect
/// (the Codex request, the relaunch) when `current` changes.
public struct PracticeCoach: Equatable, Sendable {
    public let roles: PracticeRoles
    public private(set) var current: PracticeExercise?
    public private(set) var ticks: Set<PracticeTick> = []
    public private(set) var skipped: Set<PracticeExercise> = []
    /// Exercise 4: the Codex card asked first; a ready before that is just its idle state.
    private var sawRequest = false
    /// Exercise 4: Codex went to work after the request. Denying also ends in `ready`, so only
    /// needsYou → working → ready means the user allowed it.
    private var sawWorking = false

    public init(roles: PracticeRoles) {
        self.roles = roles
        current = PracticeExercise.allCases.first
    }

    public var isFinished: Bool { current == nil }

    /// True when this signal finished the current exercise.
    @discardableResult
    public mutating func handle(_ signal: BoardSignal) -> Bool {
        guard let exercise = current else { return false }
        switch (exercise, signal) {
        case (.moveAround, .panned): ticks.insert(.pan)
        case (.moveAround, .zoomed): ticks.insert(.zoom)
        case (.moveAround, .fitAll): ticks.insert(.fit)
        case (.arrange, .moved): ticks.insert(.move)
        case (.arrange, .resized): ticks.insert(.resize)
        case (.talk, .submitted(let id)) where id == roles.claude:
            return advance()
        case (.answer, .status(let id, .needsYou)) where id == roles.codex:
            sawRequest = true
        case (.answer, .status(let id, .working)) where id == roles.codex && sawRequest:
            sawWorking = true
        case (.answer, .status(let id, .ready)) where id == roles.codex && sawWorking:
            return advance()
        case (.spawn, .spawned):
            return advance()
        case (.resume, .resumedAll):
            return advance()
        default:
            return false
        }
        if !exercise.ticks.isEmpty && Set(exercise.ticks).isSubset(of: ticks) { return advance() }
        return false
    }

    public mutating func skip() {
        guard let exercise = current else { return }
        skipped.insert(exercise)
        advance()
    }

    @discardableResult
    private mutating func advance() -> Bool {
        guard let exercise = current else { return false }
        ticks = []
        sawRequest = false
        sawWorking = false
        current = PracticeExercise(rawValue: exercise.rawValue + 1)
        return true
    }
}
