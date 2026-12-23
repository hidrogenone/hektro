import Foundation

/// Decides which Codex console owns a new rollout file. Shared by every tail of the app, so all
/// tails reach the same decision whichever of them polls first.
///
/// The first non-nil verdict for a path is final: it is recorded and only the assigned console may
/// bind that path, however the consoles' Enter histories change afterwards.
public final class RolloutMatcher: @unchecked Sendable {
    private struct Pending {
        let cwd: String
        let spawnedAt: Date
        let enterTimes: @Sendable () -> [Date]
    }

    /// A console that pressed Enter at least once in a file's window, with those Enters.
    private struct Eligible {
        let id: UUID
        let spawnedAt: Date
        let enters: [Date]
    }

    /// A console's Enter can belong to a file created up to 30 s later or 2 s earlier.
    private static let windowBefore: TimeInterval = 30
    private static let windowAfter: TimeInterval = 2
    /// Slack between the Enter that started a turn and the `task_started` line it produced.
    private static let taskStartSlack: TimeInterval = 0.5
    /// A lone console's Enter must come at most this long before the file's first `task_started`
    /// (the first prompt creates the file at once; the slack covers a prompt typed while Codex boots).
    private static let loneLead: TimeInterval = 3

    private let lock = NSLock()
    private var pending: [UUID: Pending] = [:]
    private var claimed: Set<String> = []
    private var assigned: [String: UUID] = [:]

    public init() {}

    /// `enterTimes` returns the console's recent Enter presses, newest last, at most 16. It runs under the
    /// matcher's lock: it must be quick and must not call back into the matcher.
    public func register(_ id: UUID, cwd: String, spawnedAt: Date, enterTimes: @escaping @Sendable () -> [Date]) {
        lock.withLock { pending[id] = Pending(cwd: cwd, spawnedAt: spawnedAt, enterTimes: enterTimes) }
    }

    public func unregister(_ id: UUID) {
        lock.withLock { _ = pending.removeValue(forKey: id) }
    }

    public func isClaimed(_ path: String) -> Bool {
        lock.withLock { claimed.contains(path) }
    }

    /// True when the file's first `task_started` timestamp is needed to decide: the path has no verdict
    /// yet and at least one console could own it. With no candidate the timestamp is never read.
    public func needsTaskStart(ofRolloutAt path: String, cwd: String, createdAt: Date) -> Bool {
        lock.withLock {
            !claimed.contains(path) && assigned[path] == nil && !eligibleConsoles(cwd: cwd, createdAt: createdAt).isEmpty
        }
    }

    /// nil means "not decided yet, look again later" (or: this file is not any console's).
    public func owner(ofRolloutAt path: String, cwd: String, createdAt: Date, firstTaskStartedAt: Date?) -> UUID? {
        lock.withLock {
            guard !claimed.contains(path) else { return nil }
            if let existing = assigned[path] { return pending[existing] != nil ? existing : nil }
            let candidates = eligibleConsoles(cwd: cwd, createdAt: createdAt)
            var winner: UUID?
            if candidates.count == 1 {
                // Lone console: an Enter anywhere in the 30 s window is not enough (a dialog or slash-command
                // Enter, then another session's turn in the same cwd). It must have pressed Enter just before
                // this file's first task_started. Until that line is written there is no verdict: retry.
                if let started = firstTaskStartedAt {
                    let earliest = started.addingTimeInterval(-Self.loneLead)
                    let latest = started.addingTimeInterval(Self.taskStartSlack)
                    if candidates[0].enters.contains(where: { $0 >= earliest && $0 <= latest }) { winner = candidates[0].id }
                }
            } else if candidates.count > 1, let started = firstTaskStartedAt {
                // The Enter that started this turn is the latest one at or just before task_started.
                // If every Enter came after it, the turn began before any of them: the file is foreign.
                let cutoff = started.addingTimeInterval(Self.taskStartSlack)
                let ranked = candidates.compactMap { candidate -> (id: UUID, spawnedAt: Date, enter: Date)? in
                    guard let enter = candidate.enters.filter({ $0 <= cutoff }).max() else { return nil }
                    return (candidate.id, candidate.spawnedAt, enter)
                }
                winner = ranked.min { left, right in
                    if left.enter != right.enter { return left.enter > right.enter }
                    if left.spawnedAt != right.spawnedAt { return left.spawnedAt < right.spawnedAt }
                    return left.id.uuidString < right.id.uuidString
                }?.id
            }
            if let winner { assigned[path] = winner }
            return winner
        }
    }

    /// Only the console that `owner(...)` assigned the path to can bind it, and only once.
    public func bind(_ id: UUID, path: String) -> Bool {
        lock.withLock {
            guard pending[id] != nil, assigned[path] == id, claimed.insert(path).inserted else { return false }
            pending[id] = nil
            return true
        }
    }

    /// Forgets both the claim and the verdict, so the path can be decided afresh.
    public func release(path: String) {
        lock.withLock {
            _ = claimed.remove(path)
            _ = assigned.removeValue(forKey: path)
        }
    }

    /// Must be called with `lock` held.
    private func eligibleConsoles(cwd: String, createdAt: Date) -> [Eligible] {
        let earliest = createdAt.addingTimeInterval(-Self.windowBefore)
        let latest = createdAt.addingTimeInterval(Self.windowAfter)
        return pending.compactMap { id, entry in
            guard entry.cwd == cwd else { return nil }
            let inWindow = entry.enterTimes().filter { $0 >= earliest && $0 <= latest }
            return inWindow.isEmpty ? nil : Eligible(id: id, spawnedAt: entry.spawnedAt, enters: inWindow)
        }
    }
}
