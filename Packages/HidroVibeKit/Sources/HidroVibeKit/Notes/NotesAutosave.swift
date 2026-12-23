import Foundation

/// Saves the note shortly after every edit, off the main thread. The first unsaved edit starts the clock and later
/// edits ride along, so typing without a pause still saves every `delay` and a crash loses at most that much.
/// Every store call runs on one private serial queue (the store is not thread-safe); `flush()` hands over what is
/// pending and waits for the queue to finish, so closing the panel and quitting still save.
@MainActor
public final class NotesAutosave {
    public let store: NotesStore
    public let delay: Duration
    /// Edits not yet handed to the queue (waiting for the timer).
    public private(set) var pending: String?
    /// After every save attempt, on the main actor: what the save did, or why it failed.
    public var onResult: ((Result<NotesStore.SaveOutcome, Error>) -> Void)?

    /// What `refreshFromDisk` found.
    public enum Refresh: Equatable, Sendable {
        case unchanged
        /// Nothing was waiting to be saved: the panel takes the file's new text.
        case reloaded(String, keptAt: URL?)
        /// The file changed into something that cannot be read.
        case unreadable(String, keptAt: URL?)
        /// Edits were waiting: they were saved now, after the outside version went to history (see `onResult`).
        case savedOver
    }

    private var task: Task<Void, Never>?
    private let queue = DispatchQueue(label: "com.hidrogenone.hektro.notes", qos: .userInitiated)
    private let writer: Writer
    /// Each save gets a number; an answer older than the last one reported is dropped (a stale failure must not
    /// show after a later save worked).
    private var issued = 0
    private var reported = 0

    public init(store: NotesStore, delay: Duration = .milliseconds(500)) {
        self.store = store
        self.delay = delay
        writer = Writer(store: store)
    }

    /// Reads the note on the queue (after any save already handed to it).
    public func load() -> NotesStore.LoadResult {
        let store = self.store
        return queue.sync { store.load() }
    }

    /// True while some text is not on disk: waiting for the timer, being written, or kept after a failed save.
    public var hasUnsavedText: Bool {
        let writer = self.writer
        return pending != nil || queue.sync { writer.unsaved != nil }
    }

    public func edited(_ text: String) {
        pending = text
        guard task == nil else { return }
        task = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.submit()
        }
    }

    /// The timer fired: the queue writes the pending text while the editor keeps typing.
    private func submit() {
        task = nil
        guard let text = pending else { return }
        pending = nil
        issued += 1
        let id = issued
        queue.async { [weak self, writer] in
            guard let result = writer.save(text) else { return }
            Task { @MainActor in self?.report(result, id: id) }
        }
    }

    /// Writes what is pending now, and retries a save that failed earlier. Returns the error when the text is still
    /// not on disk.
    @discardableResult
    public func flush() -> Error? {
        task?.cancel()
        task = nil
        let text = pending
        pending = nil
        issued += 1
        let id = issued
        let writer = self.writer
        guard let result = queue.sync(execute: { writer.save(text) }) else { return nil }
        report(result, id: id)
        if case .failure(let error) = result { return error }
        return nil
    }

    /// notes.txt may have changed outside Hektro (an agent, another editor). With nothing waiting to be saved the
    /// store reads it again (keeping Hektro's version in history first if the change removed any of it); with edits
    /// waiting they are saved now, which keeps the outside version in history first.
    public func refreshFromDisk() throws -> Refresh {
        let store = self.store, writer = self.writer
        let waiting = pending != nil
        let (unsaved, changed) = queue.sync { (waiting || writer.unsaved != nil, store.changedOutside()) }
        guard changed else { return .unchanged }
        if unsaved {
            if let error = flush() { throw error }
            return .savedOver
        }
        switch try queue.sync(execute: { try store.reloadIfChangedOutside() }) {
        case .unchanged: return .unchanged
        case .reloaded(let text, let keptAt): return .reloaded(text, keptAt: keptAt)
        case .unreadable(let message, let keptAt): return .unreadable(message, keptAt: keptAt)
        }
    }

    private func report(_ result: Result<NotesStore.SaveOutcome, Error>, id: Int) {
        guard id > reported else { return }
        reported = id
        onResult?(result)
    }

    /// The queue's side: used only on `queue`.
    private final class Writer: @unchecked Sendable {
        let store: NotesStore
        /// The newest text not on disk yet; a failed save keeps it here for the next flush.
        var unsaved: String?

        init(store: NotesStore) { self.store = store }

        /// Saves `text` (or, with nil, retries what an earlier save left unsaved). Nil when there was nothing to save.
        func save(_ text: String?) -> Result<NotesStore.SaveOutcome, Error>? {
            if let text { unsaved = text }
            guard let text = unsaved else { return nil }
            do {
                let outcome = try store.save(text)
                unsaved = nil
                return .success(outcome)
            } catch {
                return .failure(error)
            }
        }
    }
}
