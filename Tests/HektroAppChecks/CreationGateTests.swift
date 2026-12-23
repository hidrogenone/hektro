import AppKit
import Foundation
import HidroVibeKit
import Testing
@testable import HektroAppCore

private final class RecordingSpawner: PTYSpawning, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var calls: Int { lock.withLock { count } }
    struct Refused: Error {}
    func spawn(_ spec: LaunchSpec, size: PTYSize,
               onOutput: @escaping @Sendable (ArraySlice<UInt8>) -> Void,
               onExit: @escaping @Sendable (Int32) -> Void) throws -> any PTYHandle {
        lock.withLock { count += 1 }
        throw Refused()
    }
}

@MainActor
@Suite("App console creation", .serialized)
struct CreationGateTests {
    @Test func aTeamDeploysAndStartsItsConsoles() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-app-check-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let spawner = RecordingSpawner()
        let model = AppModel(store: WorkspaceStore(root: root), spawner: spawner)
        model.useSearchPath("/usr/bin:/bin")
        model.openProject(root.path)
        defer { model.stopLoops() }
        let request = TeamRequest(name: "Review", role: .review, seats: [.init(agent: .zsh, permissionMode: nil)])
        #expect(model.spawnTeam(request) != nil)
        for _ in 0..<200 where spawner.calls == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.activeWorkspace?.teams.count == 1)
        #expect(model.activeWorkspace?.consoles.count == 1)
        #expect(spawner.calls == 1)
    }
}
