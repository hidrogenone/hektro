import Foundation

/// Collects workspace changes and writes each workspace once per quiet period.
@MainActor
public final class DebouncedSaver {
    private let delay: Duration
    private let save: (Workspace) -> Void
    private var pending: [UUID: Workspace] = [:]
    private var task: Task<Void, Never>?

    public init(delay: Duration = .milliseconds(500), save: @escaping (Workspace) -> Void) {
        self.delay = delay
        self.save = save
    }

    public func schedule(_ workspace: Workspace) {
        pending[workspace.id] = workspace
        task?.cancel()
        task = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Drops a pending write (the workspace was just deleted; a late flush must not resurrect it).
    public func discard(_ id: UUID) {
        pending[id] = nil
        if pending.isEmpty { task?.cancel(); task = nil }
    }

    /// Writes everything pending now (used on quit and before switching projects).
    public func flush() {
        task?.cancel()
        task = nil
        let items = pending
        pending = [:]
        for workspace in items.values { save(workspace) }
    }
}
