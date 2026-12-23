import Foundation

/// Finds the rollout file of one Codex console and streams its events.
///
/// A tail is single-use: `stop()` is final, and `Mode.discoverNew` carries the spawn time of one launch.
public final class CodexLogTail: @unchecked Sendable {
    public enum Mode: Sendable {
        case discoverNew(cwd: String, spawnedAt: Date)
        case followExisting(sessionId: String)
    }

    /// How much of the file one read takes; a backlog is delivered chunk by chunk.
    private static let readChunk = 1 << 20

    private let id = UUID()
    private let sessionsRoot: URL
    private let mode: Mode
    private let matcher: RolloutMatcher
    private let enterTimes: @Sendable () -> [Date]
    private let pollInterval: TimeInterval
    private let armWindow: TimeInterval
    private let onEvent: @Sendable (CodexLogEvent) -> Void
    private let queue = DispatchQueue(label: "hidrovibe.codex-tail")
    private let queueKey = DispatchSpecificKey<UUID>()

    // Read from any thread, so guarded by `stateLock`, never by the queue.
    private let stateLock = NSLock()
    private var bound = false
    private var stopped = false

    // Touched only on `queue`.
    private var timer: DispatchSourceTimer?
    private var file: URL?
    private var offset: UInt64 = 0
    private var partial = Data()
    private var armedUntil = Date.distantPast
    private var taskStartCache: [String: Date] = [:]
    private var notOurs: Set<String> = []

    /// - Parameters:
    ///   - enterTimes: the console's recent Enter presses, newest last, at most 16 (see `RolloutMatcher.register`).
    ///   - onEvent: called on the tail's own serial queue, one event at a time, in file order. It may call
    ///     `isBound` and `stop()` (after `stop()` no further event is delivered) but must not block on a
    ///     thread that is itself waiting in `stop()`; hop to another actor for anything slow.
    public init(sessionsRoot: URL = CodexRollout.defaultSessionsRoot, mode: Mode, matcher: RolloutMatcher,
                enterTimes: @escaping @Sendable () -> [Date] = { [] }, pollInterval: TimeInterval = 0.25,
                armWindow: TimeInterval = 20, onEvent: @escaping @Sendable (CodexLogEvent) -> Void) {
        self.sessionsRoot = sessionsRoot; self.mode = mode; self.matcher = matcher; self.enterTimes = enterTimes
        self.pollInterval = pollInterval; self.armWindow = armWindow; self.onEvent = onEvent
        queue.setSpecific(key: queueKey, value: id)
    }

    deinit {
        timer?.cancel()
        matcher.unregister(id)
    }

    /// Whether a rollout file has been found. Never blocks, so it is safe from any thread, `onEvent` included.
    public var isBound: Bool { stateLock.withLock { bound } }

    private var isStopped: Bool { stateLock.withLock { stopped } }

    public func start() {
        queue.async { [self] in
            guard !isStopped, timer == nil else { return }
            if case .discoverNew(let cwd, let spawnedAt) = mode {
                matcher.register(id, cwd: Self.resolved(cwd), spawnedAt: spawnedAt, enterTimes: enterTimes)
            }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: pollInterval)
            timer.setEventHandler { [weak self] in self?.tick() }
            self.timer = timer
            timer.resume()
        }
    }

    /// The user pressed Enter in this console: Codex may create the rollout now.
    public func promptSubmitted(at date: Date = Date()) {
        queue.async { [self] in armedUntil = max(armedUntil, date.addingTimeInterval(armWindow)) }
    }

    /// Final. When it returns no `onEvent` is running and none will be delivered again. Safe to call from
    /// `onEvent` itself (it then takes effect inline, before the next event of the same batch).
    public func stop() {
        if DispatchQueue.getSpecific(key: queueKey) == id {
            halt()
        } else {
            queue.sync { halt() }
        }
    }

    /// Runs on `queue`. The claimed path is kept on purpose: nothing may adopt this console's file again.
    private func halt() {
        stateLock.withLock { stopped = true }
        timer?.cancel()
        timer = nil
        matcher.unregister(id)
    }

    static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    private func tick() {
        guard !isStopped else { return }
        if file == nil { discover() }
        if file != nil { readNewLines() }
    }

    private func bind(to url: URL, offset start: UInt64) {
        file = url
        offset = start
        stateLock.withLock { bound = true }
    }

    private func discover() {
        switch mode {
        case .followExisting(let sessionId):
            guard let url = CodexRollout.file(forSessionId: sessionId, sessionsRoot: sessionsRoot) else { return }
            bind(to: url, offset: (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? 0)
        case .discoverNew(let cwd, let spawnedAt):
            guard Date() < armedUntil else { return } // idle until the next Enter
            let wanted = Self.resolved(cwd)
            let candidates = CodexRollout.recentFiles(sessionsRoot: sessionsRoot)
                .filter { !notOurs.contains($0.path) && !matcher.isClaimed($0.path) }
                .map { ($0, CodexRollout.creationDate($0)) }
                .filter { $0.1 >= spawnedAt.addingTimeInterval(-2) }
                .sorted { $0.1 < $1.1 }
            for (url, created) in candidates {
                guard let line = CodexRollout.firstLine(url) else { continue } // not fully written yet
                guard let meta = CodexRollout.meta(fromLine: line) else { notOurs.insert(url.path); continue }
                guard meta.isCli, !meta.isSubagent, Self.resolved(meta.cwd) == wanted else { notOurs.insert(url.path); continue }
                // The first task_started decides ownership whenever a console is eligible: several
                // consoles compete by it, and a lone console must have pressed Enter just before it.
                let started = matcher.needsTaskStart(ofRolloutAt: url.path, cwd: wanted, createdAt: created)
                    ? firstTaskStartedAt(url) : nil
                let owner = matcher.owner(ofRolloutAt: url.path, cwd: wanted, createdAt: created, firstTaskStartedAt: started)
                if owner == id, matcher.bind(id, path: url.path) {
                    bind(to: url, offset: 0) // a new file: every line is new, including session_meta
                    return
                }
            }
        }
    }

    /// Cached once found: it never changes, and the file can be large.
    private func firstTaskStartedAt(_ url: URL) -> Date? {
        if let cached = taskStartCache[url.path] { return cached }
        guard let found = CodexRollout.firstTaskStartedAt(url) else { return nil }
        taskStartCache[url.path] = found
        return found
    }

    private func readNewLines() {
        guard let file, let handle = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? handle.close() }
        try? handle.seek(toOffset: offset)
        while !isStopped {
            guard let chunk = try? handle.read(upToCount: Self.readChunk), !chunk.isEmpty else { break }
            offset += UInt64(chunk.count)
            partial.append(chunk)
            deliverCompleteLines()
        }
    }

    private func deliverCompleteLines() {
        var start = partial.startIndex
        while let newline = partial[start...].firstIndex(of: 10) {
            let line = Data(partial[start..<newline])
            start = partial.index(after: newline)
            guard !isStopped else { break } // stop() may have been called from onEvent
            if let event = CodexRollout.event(fromLine: line) { onEvent(event) }
        }
        if start == partial.endIndex {
            partial = Data() // drained: also drops a big buffer's capacity
        } else {
            partial.removeSubrange(partial.startIndex..<start)
        }
    }
}
