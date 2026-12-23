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

/// "Arrange in Grid" (⌘2, the rail's grid button) on a real AppModel board in an off-screen window.
@MainActor
@Suite("Arrange in Grid", .serialized)
struct ArrangeInGridTests {
    private let selectedSize = CGSize(width: 900, height: 600)

    /// A board in a MacBook-sized off-screen window with `count` zsh cards (their PTYs refused, the cards stay).
    private func board(cards count: Int) throws -> (model: AppModel, window: NSWindow, root: URL) {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-arrange-check-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let model = AppModel(store: WorkspaceStore(root: root), spawner: RefusingSpawner())
        model.useSearchPath("/usr/bin:/bin")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1512, height: 945), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = model.board.scrollView
        window.layoutIfNeeded()
        model.openProject(root.path)
        for _ in 0..<count { #expect(model.spawn(.zsh, permission: nil) != nil) }
        return (model, window, root)
    }

    private func shownFrames(_ model: AppModel) -> [CGRect] {
        model.slots.values.map(\.card).filter { $0.superview != nil }.map(\.boardFrame)
    }

    private func close(_ setup: (model: AppModel, window: NSWindow, root: URL)) {
        setup.model.stopLoops()
        setup.window.close()
        try? FileManager.default.removeItem(at: setup.root)
    }

    private func noOverlap(_ frames: [CGRect]) -> Bool {
        frames.indices.allSatisfy { i in frames.indices.allSatisfy { j in i == j || !frames[i].intersects(frames[j]) } }
    }

    @Test func everyCardTakesTheSelectedCardsSize() throws {
        let setup = try board(cards: 6)
        defer { close(setup) }
        let model = setup.model
        let selected = try #require(model.slots.values.map(\.card).first)
        selected.boardFrame = CGRect(origin: selected.boardFrame.origin, size: selectedSize)
        model.board.select(selected)
        model.arrangeInGrid()
        let frames = shownFrames(model)
        #expect(frames.count == 6)
        #expect(frames.allSatisfy { $0.size == selectedSize }, "sizes after Arrange: \(frames.map(\.size))")
        #expect(noOverlap(frames))
    }

    @Test func theCardWhoseTerminalHasTheKeyboardCountsAsSelected() throws {
        let setup = try board(cards: 4)
        defer { close(setup) }
        let model = setup.model
        let typing = try #require(model.slots.values.map(\.card).first)
        typing.boardFrame = CGRect(origin: typing.boardFrame.origin, size: selectedSize)
        model.board.select(nil)
        setup.window.makeFirstResponder(typing.host.view)
        model.arrangeInGrid()
        let frames = shownFrames(model)
        #expect(frames.allSatisfy { $0.size == selectedSize }, "sizes after Arrange: \(frames.map(\.size))")
    }

    @Test func withNoCardChosenTheCardsFillTheView() throws {
        let setup = try board(cards: 4)
        defer { close(setup) }
        let model = setup.model
        let first = try #require(model.slots.values.map(\.card).first)
        first.boardFrame = CGRect(origin: first.boardFrame.origin, size: selectedSize)
        model.board.select(nil)
        setup.window.makeFirstResponder(model.board.scrollView.canvas)
        model.arrangeInGrid()
        let frames = shownFrames(model)
        let expected = BoardGrid.arranged(count: 4, in: model.board.scrollView.clearBoardRect)
        #expect(Set(frames.map { "\($0.size)" }) == ["\(expected[0].size)"])
        #expect(frames[0].size != selectedSize)
    }
}
