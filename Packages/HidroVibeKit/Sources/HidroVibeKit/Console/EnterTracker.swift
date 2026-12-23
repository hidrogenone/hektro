import Foundation

/// When the user pressed Enter in a console: the recent presses, read by the Codex rollout matcher.
///
/// `reader` runs under `RolloutMatcher`'s lock, so it takes only this class's own leaf lock and
/// never blocks on the main actor or on any other lock.
public final class EnterTracker: @unchecked Sendable {
    /// How many presses are kept (the matcher's contract: at most 16).
    public static let capacity = 16

    private let lock = NSLock()
    private var presses: [Date] = []

    public init() {}

    /// Records one press; only the newest `capacity` presses are kept.
    public func press(_ date: Date = Date()) {
        lock.withLock {
            presses.append(date)
            if presses.count > Self.capacity { presses.removeFirst(presses.count - Self.capacity) }
        }
    }

    /// The newest press.
    public var last: Date? { lock.withLock { presses.last } }

    /// The recent presses, newest last, at most `capacity`.
    public var reader: @Sendable () -> [Date] { { [self] in lock.withLock { presses } } }
}
