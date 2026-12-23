import Foundation

/// What the user just did on a board, as the coach and the tips need it.
/// Pan and zoom come only from the user's own gestures and commands; a fit, a reveal or a camera
/// restore never counts as one.
public enum BoardSignal: Equatable, Sendable {
    case panned
    case zoomed
    case fitAll
    /// Return typed into this console.
    case submitted(UUID)
    case moved(UUID)
    case resized(UUID)
    case spawned(UUID, AgentKind, cardsOnBoard: Int)
    /// The console's state changed to this one.
    case status(UUID, ConsoleState)
    case resumeOffered(count: Int)
    /// "Yes" on "Continue every conversation?".
    case resumedAll
}
