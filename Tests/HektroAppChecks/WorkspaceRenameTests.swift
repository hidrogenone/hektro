import AppKit
import Foundation
import HidroVibeKit
import Testing
@testable import HektroAppCore

private struct RefusingSpawner: PTYSpawning {
    struct Refused: Error {}
    func spawn(_ spec: LaunchSpec, size: PTYSize,
               onOutput: @escaping @Sendable (ArraySlice<UInt8>) -> Void,
               onExit: @escaping @Sendable (Int32) -> Void) throws -> any PTYHandle {
        throw Refused()
    }
}

/// Renaming a workspace tab (double-click or right-click ▸ Rename…) on a real AppModel and store.
@MainActor
@Suite("Workspace rename", .serialized)
struct WorkspaceRenameTests {
    private func project() throws -> (model: AppModel, root: URL) {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-rename-check-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let model = AppModel(store: WorkspaceStore(root: root), spawner: RefusingSpawner())
        model.useSearchPath("/usr/bin:/bin")
        model.openProject(root.path)
        return (model, root)
    }

    private func close(_ setup: (model: AppModel, root: URL)) {
        setup.model.stopLoops()
        try? FileManager.default.removeItem(at: setup.root)
    }

    @Test func theNewNameSurvivesReopeningTheProject() throws {
        let setup = try project()
        defer { close(setup) }
        let model = setup.model
        // The first tab of a fresh project is not on disk until something changes it: the rename must write it.
        let first = try #require(model.workspaces.first?.id)
        model.renameWorkspace(first, to: "Main")
        model.newWorkspace()
        let second = try #require(model.workspaces.last?.id)
        model.renameWorkspace(second, to: "  API refactor  ")
        #expect(model.workspaces.map(\.name) == ["Main", "API refactor"])

        #expect(model.closeProject())
        model.openProject(setup.root.path)
        #expect(Set(model.workspaces.map(\.name)) == ["Main", "API refactor"])
        #expect(model.workspaces.first { $0.id == second }?.name == "API refactor")
    }

    @Test func aNewTabAfterARenameStillGetsTheNextFreeNumber() throws {
        let setup = try project()
        defer { close(setup) }
        let model = setup.model
        model.newWorkspace() // Workspace 2
        let first = try #require(model.workspaces.first?.id)
        model.renameWorkspace(first, to: "Main")
        model.newWorkspace()
        #expect(model.workspaces.map(\.name) == ["Main", "Workspace 2", "Workspace 3"])
    }

    @Test func aBlankNameKeepsTheOldOne() throws {
        let setup = try project()
        defer { close(setup) }
        let model = setup.model
        let id = try #require(model.workspaces.first?.id)
        model.renameWorkspace(id, to: "   ")
        #expect(model.workspaces.first?.name == "Workspace 1")
    }

    @Test func anUnknownTabChangesNothing() throws {
        let setup = try project()
        defer { close(setup) }
        let model = setup.model
        model.renameWorkspace(UUID(), to: "Ghost")
        #expect(model.workspaces.map(\.name) == ["Workspace 1"])
    }
}
