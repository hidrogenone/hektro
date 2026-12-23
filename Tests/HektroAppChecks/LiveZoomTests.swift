import AppKit
import Foundation
import HidroVibeKit
import Testing
@testable import HektroAppCore

/// The "N live" pill: the list of running consoles, and the zoom on one terminal alone with its caption.
/// A real AppModel board in an off-screen window; the consoles are scripted, so they really run.
@MainActor
@Suite("Live list and zoom", .serialized)
struct LiveZoomTests {
    private func board() throws -> (model: AppModel, window: NSWindow, root: URL) {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-live-check-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let model = AppModel(store: WorkspaceStore(root: root), spawner: ScriptedPTYSpawner(timing: .normal))
        model.useSearchPath("/usr/bin:/bin")
        model.installBoardCallbacks() // bootstrap() does this in the app; it also starts the hook relay, which a check must not
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1512, height: 945), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = model.board.scrollView
        window.layoutIfNeeded()
        model.openProject(root.path)
        return (model, window, root)
    }

    private func close(_ setup: (model: AppModel, window: NSWindow, root: URL)) {
        for id in Array(setup.model.slots.keys) { setup.model.closeConfirmed(id) }
        setup.model.stopLoops()
        setup.window.close()
        try? FileManager.default.removeItem(at: setup.root)
    }

    @Test func theListShowsEveryRunningConsoleOfEveryWorkspace() throws {
        let setup = try board()
        defer { close(setup) }
        let model = setup.model
        let first = try #require(model.spawn(.zsh, permission: nil))
        model.newWorkspace()
        let second = try #require(model.spawn(.zsh, permission: nil))
        let rows = model.liveRows()
        #expect(Set(rows.map(\.id)) == [first, second])
        #expect(Set(rows.map(\.workspaceName)) == ["Workspace 1", "Workspace 2"])
        #expect(rows.allSatisfy { $0.taskText == "Shell" })
        #expect(model.liveCount == 2)
    }

    @Test func aClickZoomsOnThatTerminalAloneAndShowsItsCaption() throws {
        let setup = try board()
        defer { close(setup) }
        let model = setup.model
        let target = try #require(model.spawn(.zsh, permission: nil))
        let targetWorkspace = try #require(model.activeWorkspaceId)
        for _ in 0..<3 { #expect(model.spawn(.zsh, permission: nil) != nil) }
        model.newWorkspace()
        #expect(model.spawn(.zsh, permission: nil) != nil)
        model.fleet.liveTasks[target] = "add the tests"
        model.setLiveOpen(true)

        model.zoomToConsole(target)

        #expect(model.activeWorkspaceId == targetWorkspace)
        #expect(!model.fleet.liveOpen)
        let slot = try #require(model.slots[target])
        let scroll = model.board.scrollView
        let clear = scroll.clearBoardRect
        // The whole terminal is in the clear area, and it fills it: no other card fits beside it whole.
        #expect(clear.insetBy(dx: -1, dy: -1).contains(slot.card.boardFrame))
        #expect(slot.card.boardFrame.width > clear.width * 0.5 || slot.card.boardFrame.height > clear.height * 0.5)
        #expect(abs(scroll.boardCenter.x - slot.card.boardFrame.midX) < clear.width * 0.25)
        #expect(model.board.selectedCard === slot.card)
        let caption = try #require(model.liveFocusRow)
        #expect(caption.id == target)
        #expect(caption.taskText == "add the tests")
    }

    @Test func aPanOrZoomByHandOrClosingTheCardEndsTheCaption() async throws {
        let setup = try board()
        defer { close(setup) }
        let model = setup.model
        let target = try #require(model.spawn(.zsh, permission: nil))
        model.zoomToConsole(target)
        #expect(model.liveFocusRow != nil)
        model.board.scrollView.onUserGesture?(.pan)
        #expect(model.liveFocusRow == nil)

        model.zoomToConsole(target)
        model.zoom(by: 1.2)
        #expect(model.liveFocusRow == nil)

        model.zoomToConsole(target)
        model.closeConfirmed(target)
        #expect(model.liveFocusRow == nil) // nothing to caption once the card is gone
        await model.refreshLiveTasks()
        #expect(model.fleet.liveFocus == nil)
    }

    @Test func fitAllAndResetZoomEndTheCaptionAndTheCloseButtonGoesBack() throws {
        let setup = try board()
        defer { close(setup) }
        let model = setup.model
        let target = try #require(model.spawn(.zsh, permission: nil))
        for _ in 0..<3 { #expect(model.spawn(.zsh, permission: nil) != nil) }
        model.fitAll()
        let before = (zoom: model.board.scrollView.zoom, center: model.board.scrollView.boardCenter)

        model.zoomToConsole(target)
        #expect(model.board.scrollView.zoom != before.zoom)
        model.dismissLiveFocus()
        #expect(model.liveFocusRow == nil)
        #expect(abs(model.board.scrollView.zoom - before.zoom) < 0.001)
        #expect(abs(model.board.scrollView.boardCenter.x - before.center.x) < 1)
        #expect(abs(model.board.scrollView.boardCenter.y - before.center.y) < 1)

        model.zoomToConsole(target)
        model.fitAll()
        #expect(model.liveFocusRow == nil)
        model.zoomToConsole(target)
        model.resetZoom()
        #expect(model.liveFocusRow == nil)
    }

    @Test func aConsoleThatExitsKeepsItsLastTask() async throws {
        let setup = try board()
        defer { close(setup) }
        let model = setup.model
        let target = try #require(model.spawn(.zsh, permission: nil))
        model.zoomToConsole(target)
        model.fleet.liveTasks[target] = "the task it had"
        model.slots[target]?.controller.stop()
        #expect(model.liveFocusRow?.taskText == "the task it had")
        #expect(!model.liveRows().contains { $0.id == target } || model.slots[target]?.controller.isRunning == true)
    }

    @Test func switchingWorkspaceEndsTheCaption() throws {
        let setup = try board()
        defer { close(setup) }
        let model = setup.model
        let target = try #require(model.spawn(.zsh, permission: nil))
        model.zoomToConsole(target)
        model.newWorkspace()
        #expect(model.fleet.liveFocus == nil)
    }
}
