import Foundation

/// Console processes that were sent SIGHUP (Close, Restart, closing a workspace, switching project)
/// and have not exited yet (process/F2).
///
/// `PTYProcess.terminate()` escalates to SIGTERM at +2 s and SIGKILL at +5 s on its own queue, but
/// those timers die with the app. A child that ignores SIGHUP (`nohup`, `trap '' HUP`) and is
/// retired just before ⌘Q would outlive Hektro. The app keeps one set for every console, so a
/// handle stays tracked after its card (and controller) are gone, and the quit path kills it.
///
/// Thread-safe: exits are reported on the PTY's own queue, and `killAll` can run off the main thread.
public final class RetiringProcesses: @unchecked Sendable {
    private let lock = NSLock()
    private var handles: [ObjectIdentifier: any PTYHandle] = [:] // guarded by lock

    public init() {}

    /// Tracks a handle that was just sent SIGHUP. One that already exited is not kept.
    public func add(_ handle: any PTYHandle) {
        lock.withLock {
            handles = handles.filter { $0.value.isRunning }
            if handle.isRunning { handles[ObjectIdentifier(handle)] = handle }
        }
    }

    /// Drops every handle whose process has exited. Called on each console exit, so the set never
    /// grows by one dead handle per Close.
    public func prune() {
        lock.withLock { handles = handles.filter { $0.value.isRunning } }
    }

    /// Handles whose process is still running.
    public var running: [any PTYHandle] { lock.withLock { Array(handles.values) }.filter(\.isRunning) }

    /// Number of handles still tracked (exited ones disappear on the next prune).
    public var count: Int { lock.withLock { handles.count } }

    /// Quit path: waits up to `grace` for every tracked process together, then SIGKILLs the survivors.
    /// The caller stops its live consoles first, so they are in the set too. Blocks the calling thread
    /// (on the main thread it keeps the run loop turning, as the quit path always did).
    public func killAll(grace: TimeInterval) {
        let survivors = running
        guard !survivors.isEmpty else { return }
        let deadline = Date().addingTimeInterval(grace)
        while Date() < deadline && survivors.contains(where: \.isRunning) {
            if Thread.isMainThread {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            } else {
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        survivors.filter(\.isRunning).forEach { $0.kill9() }
    }
}
