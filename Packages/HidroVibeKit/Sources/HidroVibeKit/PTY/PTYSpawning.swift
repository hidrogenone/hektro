import Darwin

/// A running console process as seen by its user.
public protocol PTYHandle: AnyObject, Sendable {
    var pid: pid_t { get }
    var isRunning: Bool { get }
    func write(_ bytes: [UInt8])
    func resize(_ size: PTYSize)
    /// SIGHUP, then SIGTERM after 2 s, then SIGKILL after 5 s.
    func terminate()
    /// SIGKILL now (quit path: the escalation timers die with the app).
    func kill9()
    /// Sends `signal` to the child's process group and the child (SIGSTOP / SIGCONT for Pause).
    /// Does nothing once the child was reaped.
    func sendSignal(_ signal: Int32)
}

/// Starts console processes. Tests inject a fake.
public protocol PTYSpawning: Sendable {
    func spawn(_ spec: LaunchSpec, size: PTYSize,
               onOutput: @escaping @Sendable (ArraySlice<UInt8>) -> Void,
               onExit: @escaping @Sendable (Int32) -> Void) throws -> any PTYHandle
}

public struct RealPTYSpawner: PTYSpawning {
    public init() {}

    public func spawn(_ spec: LaunchSpec, size: PTYSize,
                      onOutput: @escaping @Sendable (ArraySlice<UInt8>) -> Void,
                      onExit: @escaping @Sendable (Int32) -> Void) throws -> any PTYHandle {
        try PTYProcess.spawn(spec, size: size, onOutput: onOutput, onExit: onExit)
    }
}
