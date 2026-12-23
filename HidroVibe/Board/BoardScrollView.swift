import AppKit
import HidroVibeKit

/// Document view: holds card views at canvas coordinates. Draws nothing itself.
@MainActor
final class BoardCanvasView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    var onEmptyClick: (() -> Void)?
    /// Window point of the previous mouse-down/drag event of a canvas drag.
    private var lastDragPoint: NSPoint?

    override func mouseDown(with event: NSEvent) {
        lastDragPoint = event.locationInWindow
        onEmptyClick?()
        window?.makeFirstResponder(self)
    }

    /// Drag on empty canvas pans the board. The step comes from successive pointer locations, not
    /// `event.deltaX/Y`: posted events (UI tests, accessibility tools) carry zero deltas, so a
    /// delta-based pan never moved under them. Window y grows upwards, the flipped clip's downwards.
    override func mouseDragged(with event: NSEvent) {
        let point = event.locationInWindow
        defer { lastDragPoint = point }
        guard let last = lastDragPoint, let board = enclosingScrollView as? BoardScrollView else { return }
        board.pan(byWindowDelta: CGVector(dx: point.x - last.x, dy: point.y - last.y))
        NSCursor.closedHand.set()
    }

    override func mouseUp(with event: NSEvent) {
        lastDragPoint = nil
        NSCursor.arrow.set()
    }

    override var acceptsFirstResponder: Bool { true }
}

/// Clip view that paints the canvas colour and a dot grid for what is visible.
@MainActor
final class BoardClipView: NSClipView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
        ThemeStore.shared.registerCanvas(self) // repainted alone when only Window transparency changes
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ dirtyRect: NSRect) {
        // The only place the board's canvas colour is painted (RootView paints it only where there is no
        // board). `.copy` replaces the pixels, so the alpha (1 - Window transparency) never stacks on
        // an earlier draw.
        Theme.boardCanvas.setFill()
        dirtyRect.fill(using: .copy)
        let background = ThemeStore.shared.prefs.board.background
        guard background != .plain else { return }
        let magnification = (superview as? NSScrollView)?.magnification ?? 1
        // Keep on-screen spacing between 20 and 80 pt at any zoom.
        var spacing: CGFloat = 40
        while spacing * magnification < 20 { spacing *= 2 }
        Theme.gridDot.setFill()
        let firstX = (dirtyRect.minX / spacing).rounded(.down) * spacing
        let firstY = (dirtyRect.minY / spacing).rounded(.down) * spacing
        switch background {
        case .dots:
            let dot = max(1.5 / magnification, 1)
            var y = firstY
            while y <= dirtyRect.maxY {
                var x = firstX
                while x <= dirtyRect.maxX {
                    NSRect(x: x - dot / 2, y: y - dot / 2, width: dot, height: dot).fill()
                    x += spacing
                }
                y += spacing
            }
        case .grid:
            let line = max(1 / magnification, 0.5)
            var x = firstX
            while x <= dirtyRect.maxX {
                NSRect(x: x - line / 2, y: dirtyRect.minY, width: line, height: dirtyRect.height).fill()
                x += spacing
            }
            var y = firstY
            while y <= dirtyRect.maxY {
                NSRect(x: dirtyRect.minX, y: y - line / 2, width: dirtyRect.width, height: line).fill()
                y += spacing
            }
        case .plain:
            break
        }
    }
}

/// A camera change the user made. Fit, reveal and restores are not gestures.
enum BoardGesture { case pan, zoom }

@MainActor
final class BoardScrollView: NSScrollView {
    /// Screen points the floating chrome takes from the board's edges. The board ignores the safe
    /// area, the chrome does not: the top bar sits below the hidden title bar's ~28 pt safe area,
    /// then 30 pt top padding, a 27 pt pill and 8 pt bottom padding (measured: pills end 89 pt
    /// below the window top, TopBarView). Left rail: 14 pt leading padding + 46 pt (LeftRailView).
    /// Bottom row: 14 pt padding + the zoom pill (RootView). Each with a few points of slack. New
    /// cards and Fit All keep title bars out of these bands.
    static let chromeInsets = ChromeInsets(top: 100, left: 68, bottom: 56, right: 0)

    let canvas = BoardCanvasView(frame: NSRect(x: 0, y: 0, width: BoardGeometry.canvasSize, height: BoardGeometry.canvasSize))
    var onCameraChange: (() -> Void)?
    /// The user panned or zoomed (canvas drag, Space-drag, two-finger scroll, pinch, zoom commands).
    var onUserGesture: ((BoardGesture) -> Void)?
    /// The board joined, left or changed window (input state tied to the old one is stale).
    var onWindowChange: (() -> Void)?
    /// Called before the board leaves or joins a window; `nil` means it is leaving.
    var onWindowWillChange: ((NSWindow?) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        contentView = BoardClipView(frame: frame)
        documentView = canvas
        hasVerticalScroller = false
        hasHorizontalScroller = false
        drawsBackground = false
        allowsMagnification = true
        // The board runs under the hidden title bar on purpose (chrome floats over it). Left on,
        // AppKit gives it a 32 pt top inset when it joins the window, which moves the clip origin
        // and drifts the restored camera up by 32 / zoom board points on every launch.
        automaticallyAdjustsContentInsets = false
        minMagnification = 0.1
        maxMagnification = 4.0
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.contentView.needsDisplay = true
                self?.onCameraChange?()
            }
        }
        boardCenter = .zero
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        onWindowWillChange?(newWindow)
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?()
    }

    /// Keep the board point at the viewport centre when the view is resized (SwiftUI sizing the
    /// board after a camera restore, or the user resizing the window). Without this the clip
    /// origin is kept and the centre drifts by half the size change on every reopen. This includes
    /// SwiftUI's first 0×0 → real size pass: at 0×0 the clip origin is the centre itself.
    override func setFrameSize(_ newSize: NSSize) {
        guard documentView != nil, newSize != frame.size else {
            super.setFrameSize(newSize)
            return
        }
        let center = boardCenter
        super.setFrameSize(newSize)
        boardCenter = center
    }

    var zoom: CGFloat {
        get { magnification }
        set {
            let center = boardCenter
            magnification = min(max(newValue, minMagnification), maxMagnification)
            boardCenter = center
            contentView.needsDisplay = true
            onCameraChange?()
        }
    }

    /// Board point at the centre of the viewport.
    var boardCenter: CGPoint {
        get {
            let visible = contentView.bounds
            return BoardGeometry.boardPoint(forCanvas: CGPoint(x: visible.midX, y: visible.midY))
        }
        set {
            let visible = contentView.bounds
            let canvasCenter = BoardGeometry.canvasPoint(forBoard: newValue)
            scrollClamped(to: CGPoint(x: canvasCenter.x - visible.width / 2, y: canvasCenter.y - visible.height / 2))
        }
    }

    /// The one pan used by a drag on empty canvas and by Space + drag: the board follows the
    /// pointer's movement in window points, whatever the zoom. Posted events carry zero deltaX/Y,
    /// so callers pass the change in `locationInWindow`.
    func pan(byWindowDelta delta: CGVector) {
        scrollClamped(to: BoardCamera.pannedOrigin(contentView.bounds.origin, windowDelta: delta, magnification: magnification))
        onUserGesture?(.pan)
    }

    /// ⌘+ / ⌘− / the zoom pill: a zoom the user asked for, unlike `zoom` set by a restore.
    func userZoom(by factor: CGFloat) {
        zoom *= factor
        onUserGesture?(.zoom)
    }

    /// Control + scroll: zooms by `factor` (within the zoom limits) about the board point under
    /// `windowPoint`, so what is under the pointer stays under it. Already at the limit: nothing
    /// moves and no gesture is reported.
    func userZoom(by factor: CGFloat, at windowPoint: NSPoint) {
        let anchor = BoardGeometry.boardPoint(forCanvas: canvas.convert(windowPoint, from: nil))
        let oldZoom = magnification, center = boardCenter
        let newZoom = min(max(oldZoom * factor, minMagnification), maxMagnification)
        guard newZoom != oldZoom else { return }
        magnification = newZoom
        boardCenter = BoardCamera.zoomedCenter(center, anchor: anchor, from: oldZoom, to: magnification)
        contentView.needsDisplay = true
        onCameraChange?()
        onUserGesture?(.zoom)
    }

    /// `NSClipView.scroll(to:)` does not clamp: an unclamped origin takes the camera past the
    /// canvas edge, where cards spawned or dragged can never be clicked (board/F1). Every
    /// programmatic camera move goes through the clip view's own constraint first.
    private func scrollClamped(to origin: CGPoint) {
        let constrained = contentView.constrainBoundsRect(NSRect(origin: origin, size: contentView.bounds.size)).origin
        contentView.scroll(to: constrained)
        reflectScrolledClipView(contentView)
    }

    /// The board rect currently visible and not covered by chrome.
    var clearBoardRect: CGRect {
        BoardCamera.clearRect(visible: BoardGeometry.boardRect(forCanvas: contentView.bounds), insets: Self.chromeInsets, zoom: magnification)
    }

    /// Brings a newly placed card into view when its title bar is not in the clear area: centred
    /// there, zoomed out only if it does not fit (`BoardCamera.reveal`).
    func reveal(boardRect: CGRect) {
        guard let move = BoardCamera.reveal(boardRect, clear: clearBoardRect, viewport: bounds.size, insets: Self.chromeInsets,
                                            zoom: magnification, minZoom: minMagnification) else { return }
        magnification = move.zoom
        boardCenter = move.center
        onCameraChange?()
    }

    /// Zooms and centres so every rect is visible with a margin, clear of the chrome.
    func fitAll(boardRects: [CGRect]) {
        guard let fit = BoardCamera.fit(boardRects, viewport: bounds.size, insets: Self.chromeInsets,
                                        minZoom: minMagnification, maxZoom: 1.5) else { zoom = 1; boardCenter = .zero; return }
        magnification = fit.zoom
        boardCenter = fit.center
        onCameraChange?()
    }
}
