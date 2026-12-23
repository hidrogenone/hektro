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

/// Control + scroll on a real AppModel board in an off-screen window: the wheel event goes through
/// the board's own routing (BoardController.routeWheel), as the app's local monitor would pass it.
/// An NSEvent made from a CGEvent has no window, so its `locationInWindow` is its screen point: the
/// window sits at the screen origin, where the two are the same.
@MainActor
@Suite("Control + scroll zoom", .serialized)
struct ControlScrollZoomTests {
    private func board(cards count: Int) throws -> (model: AppModel, window: NSWindow, root: URL) {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-zoom-check-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let model = AppModel(store: WorkspaceStore(root: root), spawner: RefusingSpawner())
        model.useSearchPath("/usr/bin:/bin")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1512, height: 945), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = model.board.scrollView
        window.setFrameOrigin(.zero)
        window.layoutIfNeeded()
        model.openProject(root.path)
        for _ in 0..<count { #expect(model.spawn(.zsh, permission: nil) != nil) }
        return (model, window, root)
    }

    private func close(_ setup: (model: AppModel, window: NSWindow, root: URL)) {
        setup.model.stopLoops()
        setup.window.close()
        try? FileManager.default.removeItem(at: setup.root)
    }

    /// A mouse-wheel event (line steps, no phase) at `point` in `window`, `lines` up, with `control` held or not.
    private func wheel(_ lines: Int32, at point: NSPoint, in window: NSWindow, control: Bool) throws -> NSEvent {
        let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0))
        cg.flags = control ? .maskControl : []
        let height = NSScreen.screens.first?.frame.height ?? 0
        cg.location = CGPoint(x: point.x, y: height - point.y)
        let event = try #require(NSEvent(cgEvent: cg))
        #expect(abs(event.locationInWindow.x - point.x) < 0.5 && abs(event.locationInWindow.y - point.y) < 0.5,
                "event at \(event.locationInWindow), wanted \(point)")
        return event
    }

    /// A window point over empty board, clear of the chrome.
    private func emptyBoardPoint(_ model: AppModel) -> NSPoint {
        let cards = model.slots.values.map { $0.card.convert($0.card.bounds, to: nil) }
        let candidates = stride(from: 200.0, to: 1400.0, by: 40.0).flatMap { x in stride(from: 100.0, to: 800.0, by: 40.0).map { NSPoint(x: x, y: $0) } }
        return candidates.first { point in !cards.contains { $0.insetBy(dx: -10, dy: -10).contains(point) } } ?? NSPoint(x: 1300, y: 150)
    }

    private func boardPoint(_ model: AppModel, under windowPoint: NSPoint) -> CGPoint {
        BoardGeometry.boardPoint(forCanvas: model.board.scrollView.canvas.convert(windowPoint, from: nil))
    }

    @Test func controlScrollZoomsInAboutThePointer() throws {
        let setup = try board(cards: 2)
        defer { close(setup) }
        let model = setup.model, scroll = model.board.scrollView
        let point = emptyBoardPoint(model)
        let event = try wheel(3, at: point, in: setup.window, control: true)
        let before = scroll.zoom, anchor = boardPoint(model, under: point)
        #expect(model.board.routeWheel(event, in: setup.window) == nil, "Control + scroll on the board is consumed")
        let expected = min(max(before * BoardCamera.wheelZoomFactor(deltaY: event.scrollingDeltaY, precise: false,
                                                                     invertedFromDevice: event.isDirectionInvertedFromDevice),
                               scroll.minMagnification), scroll.maxMagnification)
        #expect(scroll.zoom != before)
        #expect(abs(scroll.zoom - expected) < 0.0001, "zoom \(scroll.zoom), expected \(expected)")
        let after = boardPoint(model, under: point)
        #expect(abs(after.x - anchor.x) < 1 && abs(after.y - anchor.y) < 1, "pointer moved from \(anchor) to \(after)")
    }

    @Test func controlScrollOverTheFocusedTerminalZoomsTheBoard() throws {
        let setup = try board(cards: 1)
        defer { close(setup) }
        let model = setup.model, scroll = model.board.scrollView
        let card = try #require(model.slots.values.first?.card)
        setup.window.makeFirstResponder(card.host.view)
        #expect(card.terminalIsFocused)
        let frame = card.convert(card.bounds, to: nil)
        let event = try wheel(-3, at: NSPoint(x: frame.midX, y: frame.midY), in: setup.window, control: true)
        let before = scroll.zoom
        #expect(model.board.routeWheel(event, in: setup.window) == nil)
        #expect(scroll.zoom != before, "Control + scroll over a terminal must zoom the board, not scroll the terminal")
    }

    @Test func plainScrollStillPansAndDoesNotZoom() throws {
        let setup = try board(cards: 1)
        defer { close(setup) }
        let model = setup.model, scroll = model.board.scrollView
        let point = emptyBoardPoint(model)
        let before = scroll.zoom
        // Consumed: routed to the board's pan (an event the board does not take comes back). An
        // off-screen NSScrollView does not move for a windowless wheel event, so the pan itself is
        // not measured here; its path is the one plain scrolling always took.
        #expect(model.board.routeWheel(try wheel(3, at: point, in: setup.window, control: false), in: setup.window) == nil)
        #expect(scroll.zoom == before)
    }

    @Test func momentumAfterTheFingersLiftDoesNotZoom() throws {
        let setup = try board(cards: 1)
        defer { close(setup) }
        let model = setup.model, scroll = model.board.scrollView
        let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 40, wheel2: 0, wheel3: 0))
        cg.flags = .maskControl
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2) // kCGMomentumScrollPhaseContinue
        let point = emptyBoardPoint(model)
        cg.location = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.height ?? 0) - point.y)
        let event = try #require(NSEvent(cgEvent: cg))
        #expect(!event.momentumPhase.isEmpty)
        let before = scroll.zoom
        #expect(model.board.routeWheel(event, in: setup.window) == nil)
        #expect(scroll.zoom == before)
    }

    @Test func atTheZoomLimitNothingMovesAndNoGestureIsReported() throws {
        let setup = try board(cards: 1)
        defer { close(setup) }
        let scroll = setup.model.board.scrollView
        scroll.zoom = scroll.maxMagnification
        let center = scroll.boardCenter
        var gestures = 0
        let previous = scroll.onUserGesture
        scroll.onUserGesture = { gestures += 1; previous?($0) }
        scroll.userZoom(by: 1.5, at: emptyBoardPoint(setup.model))
        #expect(scroll.zoom == scroll.maxMagnification)
        #expect(scroll.boardCenter == center)
        #expect(gestures == 0)
    }
}
