import Darwin
import Foundation
import Testing
@testable import HidroVibeKit

/// Runs every console as a real child that ignores SIGHUP, whatever the launch spec says.
final class HangupIgnoringSpawner: PTYSpawning, @unchecked Sendable {
    let output = OutputCollector()
    private let lock = NSLock()
    private var _exits: [pid_t: Int32] = [:]
    private var _pids: [pid_t] = []
    var exits: [pid_t: Int32] { lock.withLock { _exits } }
    var pids: [pid_t] { lock.withLock { _pids } }

    func spawn(_ spec: LaunchSpec, size: PTYSize, onOutput: @escaping @Sendable (ArraySlice<UInt8>) -> Void,
               onExit: @escaping @Sendable (Int32) -> Void) throws -> any PTYHandle {
        let collect = output.append
        let box = Box<pid_t>(0)
        let process = try PTYProcess.spawn(
            LaunchSpec(executable: "/bin/sh", arguments: ["-c", "trap '' HUP; echo ready-$$; while :; do sleep 1; done"],
                       environment: ["PATH": "/usr/bin:/bin"], cwd: "/tmp"),
            size: size, onOutput: { bytes in collect(bytes); onOutput(bytes) },
            onExit: { [self] code in lock.withLock { _exits[box.value] = code }; onExit(code) })
        box.value = process.pid
        lock.withLock { _pids.append(process.pid) }
        return process
    }
}

@MainActor
@Suite("Retiring processes (process/F2)", .serialized)
struct RetiringProcessesTests {
    func record() -> ConsoleRecord {
        ConsoleRecord(id: UUID(), agent: .zsh, name: "Ren", colorDot: "#e8a33c", frame: BoardRect(x: 0, y: 0, w: 640, h: 420),
                      cwd: "/tmp", sessionId: nil, permissionMode: nil, createdAt: Date(), lastState: .ready)
    }

    func environment() -> ConsoleEnvironment {
        ConsoleEnvironment(socketPath: "", claudeSettingsPath: "/tmp/hv-claude-settings.json",
                           baseEnvironment: ["PATH": "/usr/bin:/bin"], searchPath: "/usr/bin:/bin")
    }

    // The finding's scenario: Close sends SIGHUP to a child that ignores it, then ⌘Q comes before
    // the +2 s SIGTERM. The quit path must SIGKILL it although its card is gone.
    @Test func closedConsoleThatIgnoresHangupIsKilledByTheQuitPath() async throws {
        let retiring = RetiringProcesses()
        let spawner = HangupIgnoringSpawner()
        var controller: ConsoleController? = ConsoleController(record: record(), environment: environment(), spawner: spawner,
                                                               output: FakeOutput(), matcher: RolloutMatcher(), retiring: retiring)
        controller?.start(.fresh)
        try await eventuallyMain { spawner.output.string.contains("ready-") } // the trap is installed
        let pid = try #require(spawner.pids.first)
        controller?.stop() // Close: SIGHUP, ignored
        controller = nil   // the card and its controller are gone
        #expect(retiring.running.count == 1)

        let quitAt = Date()
        await Self.killAllOffMain(retiring)
        try await eventuallyMain(timeout: 1.5) { spawner.exits[pid] != nil }
        #expect(Date().timeIntervalSince(quitAt) < 1.5) // well before PTYProcess's own SIGTERM at +2 s
        #expect(spawner.exits[pid] == 128 + SIGKILL)
        #expect(kill(pid, 0) != 0) // reaped, no zombie
    }

    @Test func restartKeepsTheOldProcessTrackedUntilQuit() async throws {
        let retiring = RetiringProcesses()
        let spawner = HangupIgnoringSpawner()
        let controller = ConsoleController(record: record(), environment: environment(), spawner: spawner,
                                           output: FakeOutput(), matcher: RolloutMatcher(), retiring: retiring)
        controller.start(.fresh)
        try await eventuallyMain { spawner.output.string.components(separatedBy: "ready-").count == 2 }
        controller.start(.fresh) // Restart: the first process got SIGHUP and ignores it
        try await eventuallyMain { spawner.output.string.components(separatedBy: "ready-").count == 3 }
        #expect(retiring.running.count == 1)
        #expect(controller.isRunning)

        controller.stop() // the quit path stops every live console first
        #expect(retiring.running.count == 2)
        await Self.killAllOffMain(retiring)
        try await eventuallyMain(timeout: 1.5) { spawner.exits.count == 2 }
        #expect(spawner.exits.values.allSatisfy { $0 == 128 + SIGKILL })
    }

    @Test func exitedProcessesLeaveTheSet() async throws {
        let retiring = RetiringProcesses()
        let spawner = FakeSpawner()
        spawner.ignoresHangup = true
        let controller = ConsoleController(record: record(), environment: environment(), spawner: spawner,
                                           output: FakeOutput(), matcher: RolloutMatcher(), retiring: retiring)
        controller.start(.fresh)
        controller.stop()
        #expect(retiring.count == 1)
        spawner.ptys[0].finish(129) // it did exit after all (SIGTERM, say)
        try await eventuallyMain { retiring.count == 0 }
    }

    /// The quit path's wait, run off the main actor so it does not stall other main-actor tests.
    nonisolated static func killAllOffMain(_ retiring: RetiringProcesses) async {
        await Task.detached { retiring.killAll(grace: 0.3) }.value
    }

    @Test func aProcessThatEndsOnHangupIsNotKept() throws {
        let retiring = RetiringProcesses()
        let spawner = FakeSpawner() // FakePTY stops running on terminate()
        let controller = ConsoleController(record: record(), environment: environment(), spawner: spawner,
                                           output: FakeOutput(), matcher: RolloutMatcher(), retiring: retiring)
        controller.start(.fresh)
        controller.stop()
        #expect(retiring.count == 0)
    }

    @Test func killAllReturnsAtOnceWhenEverythingExited() {
        let retiring = RetiringProcesses()
        let start = Date()
        retiring.killAll(grace: 1.5)
        #expect(Date().timeIntervalSince(start) < 0.2)
    }
}

@Suite("Hook startup and single instance (process/F3, S3, P4)", .serialized)
struct HookStartupTests {
    /// sun_path holds 104 bytes: the data folder lives directly under /tmp.
    func store() throws -> WorkspaceStore {
        let root = URL(fileURLWithPath: "/tmp/hv-st-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return WorkspaceStore(root: root)
    }

    func settingsText(_ store: WorkspaceStore) throws -> String {
        try String(contentsOf: store.claudeSettingsURL, encoding: .utf8)
    }

    @Test func secondInstanceLeavesTheSettingsFileAlone() throws {
        let store = try store()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let first = HookStartup.start(store: store, hookBinaryPath: "/Apps/A.app/Contents/Helpers/hv-hook") { _ in }
        guard case .running(let relay) = first.outcome else { Issue.record("first instance did not get the relay"); return }
        defer { relay.stop() }
        let written = try settingsText(store)
        #expect(written.contains("A.app"))

        let second = HookStartup.start(store: store, hookBinaryPath: "/dev/build/B.app/Contents/Helpers/hv-hook") { _ in }
        guard case .alreadyRunning = second.outcome else { Issue.record("expected alreadyRunning, got \(second.outcome)"); return }
        #expect(try settingsText(store) == written)
        #expect(!(try settingsText(store)).contains("B.app"))
    }

    @Test func theSocketOwnerWritesTheSettings() throws {
        let store = try store()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let result = HookStartup.start(store: store, hookBinaryPath: "/Apps/A.app/Contents/Helpers/hv-hook") { _ in }
        guard case .running(let relay) = result.outcome else { Issue.record("no relay"); return }
        defer { relay.stop() }
        #expect(result.settingsError == nil)
        #expect(try settingsText(store).contains("A.app"))
    }

    @Test func socketOwnerIsTheServingProcess() throws {
        let store = try store()
        defer { try? FileManager.default.removeItem(at: store.root) }
        #expect(HookRelayServer.ownerPid(socketPath: store.socketURL.path) == nil) // nothing listens
        let relay = HookRelayServer(socketPath: store.socketURL.path) { _ in }
        try relay.start()
        defer { relay.stop() }
        #expect(HookRelayServer.ownerPid(socketPath: store.socketURL.path) == getpid())
    }

    @Test func theSocketOwnerIsActivated() {
        #expect(InstanceGuard.appToActivate(socketOwner: 500, sameBundle: [400, 500, 600], me: 600) == 500)
    }

    @Test func withoutAKnownOwnerAnotherCopyIsActivated() {
        #expect(InstanceGuard.appToActivate(socketOwner: nil, sameBundle: [600, 400], me: 600) == 400)
    }

    @Test func neverItself() {
        #expect(InstanceGuard.appToActivate(socketOwner: 600, sameBundle: [600], me: 600) == nil)
        #expect(InstanceGuard.appToActivate(socketOwner: nil, sameBundle: [], me: 600) == nil)
    }
}

@Suite("Auto-approve opt-in (P1)")
struct AutoApproveTests {
    @Test func gatedOnlyWhileTheOptInIsOff() {
        #expect(AutoApprove.effective(.bypassPermissions, allowed: true) == (.bypassPermissions, false))
        // Residual (d): downgraded to an explicit `default`, never nil: nil would let Claude fall back
        // to the user's own defaultMode, which may itself be bypassPermissions.
        #expect(AutoApprove.effective(.bypassPermissions, allowed: false) == (.default, true))
    }

    @Test func otherModesAreNotGated() {
        for mode: PermissionMode? in [nil, .default, .acceptEdits, .plan, .auto] {
            #expect(AutoApprove.effective(mode, allowed: false) == (mode, false))
        }
    }
}

@Suite("Active workspace on open")
struct WorkspaceSelectionTests {
    let one = Workspace.new(name: "Workspace 1", projectPath: "/p")
    let two = Workspace.new(name: "Workspace 2", projectPath: "/p")

    @Test func rememberedTabIsSelected() {
        #expect(WorkspaceSelection.initial([one, two], remembered: two.id) == two.id)
    }

    @Test func goneOrUnknownFallsBackToTheFirst() {
        #expect(WorkspaceSelection.initial([one, two], remembered: UUID()) == one.id)
        #expect(WorkspaceSelection.initial([one, two], remembered: nil) == one.id)
        #expect(WorkspaceSelection.initial([], remembered: two.id) == nil)
    }

    /// Residual (e): a duplicate joins its source card's workspace, not whichever tab is active.
    @Test func duplicateJoinsTheSourceWorkspace() {
        #expect(WorkspaceSelection.forDuplicate(sourceWorkspace: one.id, active: two.id, workspaces: [one, two]) == one.id)
        #expect(WorkspaceSelection.forDuplicate(sourceWorkspace: two.id, active: two.id, workspaces: [one, two]) == two.id)
    }

    @Test func duplicateOfAClosedWorkspaceGoesNowhere() {
        #expect(WorkspaceSelection.forDuplicate(sourceWorkspace: UUID(), active: one.id, workspaces: [one, two]) == nil)
    }
}
