import CoreGraphics

/// Screen-point space that floating chrome takes from each edge of the board's viewport: the top
/// bar, the left rail, and the bottom row (zoom pill, global resume toast).
public struct ChromeInsets: Equatable, Sendable {
    public var top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat

    public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {
        self.top = top; self.left = left; self.bottom = bottom; self.right = right
    }

    public static let zero = ChromeInsets(top: 0, left: 0, bottom: 0, right: 0)
}

/// The board is drawn on a finite canvas centred on board (0, 0). Nothing may leave it: the canvas
/// view's hit test refuses points outside its frame, so a card out there can never be clicked.
public enum BoardBounds {
    public static let halfExtent: CGFloat = 20_000
    public static let rect = CGRect(x: -halfExtent, y: -halfExtent, width: 2 * halfExtent, height: 2 * halfExtent)

    /// Moves a card frame (shrinking it only if it is larger than the board) so all of it is on the board.
    public static func clamp(card frame: CGRect, to bounds: CGRect = rect) -> CGRect {
        let width = min(frame.width, bounds.width), height = min(frame.height, bounds.height)
        let x = min(max(frame.minX, bounds.minX), bounds.maxX - width)
        let y = min(max(frame.minY, bounds.minY), bounds.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

/// Camera maths in board points (y grows downward) and screen points.
public enum BoardCamera {
    /// Clip origin after the pointer moved by `windowDelta`. Window y grows upwards, the flipped
    /// clip's downwards; the board follows the pointer, so the origin moves against it.
    public static func pannedOrigin(_ origin: CGPoint, windowDelta: CGVector, magnification: CGFloat) -> CGPoint {
        CGPoint(x: origin.x - windowDelta.dx / magnification, y: origin.y + windowDelta.dy / magnification)
    }

    /// Control + scroll: the zoom factor of one wheel event. The scroll is read in the device's own
    /// direction (natural scrolling undone), so rolling the wheel away from you or pushing two
    /// fingers up zooms in. A wheel notch (line steps) zooms about 10 %, a trackpad point (pixel
    /// steps) about 1 %; one event never zooms more than ×2 or ÷2.
    public static func wheelZoomFactor(deltaY: CGFloat, precise: Bool, invertedFromDevice: Bool) -> CGFloat {
        let device = invertedFromDevice ? -deltaY : deltaY
        return min(max(exp(device * (precise ? 0.01 : 0.1)), 0.5), 2)
    }

    /// Board centre after zooming from `oldZoom` to `newZoom` about `anchor` (the board point under
    /// the pointer), so that point stays where it is on screen.
    public static func zoomedCenter(_ center: CGPoint, anchor: CGPoint, from oldZoom: CGFloat, to newZoom: CGFloat) -> CGPoint {
        let scale = oldZoom / max(newZoom, .ulpOfOne)
        return CGPoint(x: anchor.x + (center.x - anchor.x) * scale, y: anchor.y + (center.y - anchor.y) * scale)
    }

    /// The part of the `visible` board rect that no chrome covers, at `zoom`.
    public static func clearRect(visible: CGRect, insets: ChromeInsets, zoom: CGFloat) -> CGRect {
        let zoom = max(zoom, .ulpOfOne)
        let minX = visible.minX + insets.left / zoom, minY = visible.minY + insets.top / zoom
        let width = max(0, visible.width - (insets.left + insets.right) / zoom)
        let height = max(0, visible.height - (insets.top + insets.bottom) / zoom)
        return CGRect(x: minX, y: minY, width: width, height: height)
    }

    /// Zoom and board centre that show every rect, with `margin` board points around their union,
    /// inside the viewport minus the chrome. Nil when there is nothing to fit.
    public static func fit(_ rects: [CGRect], viewport: CGSize, insets: ChromeInsets, margin: CGFloat = 60,
                           minZoom: CGFloat, maxZoom: CGFloat) -> (zoom: CGFloat, center: CGPoint)? {
        guard let first = rects.first else { return nil }
        let union = rects.dropFirst().reduce(first) { $0.union($1) }.insetBy(dx: -margin, dy: -margin)
        let usable = CGSize(width: max(1, viewport.width - insets.left - insets.right),
                            height: max(1, viewport.height - insets.top - insets.bottom))
        let zoom = min(max(min(usable.width / union.width, usable.height / union.height), minZoom), maxZoom)
        // The union's centre goes to the centre of the clear area, which sits off the viewport
        // centre by half the inset difference (screen points → board points at this zoom).
        let shift = CGVector(dx: (insets.left - insets.right) / 2 / zoom, dy: (insets.top - insets.bottom) / 2 / zoom)
        return (zoom, CGPoint(x: union.midX - shift.dx, y: union.midY - shift.dy))
    }

    /// Where the camera goes after a new card was placed (`CardGeometry.placement`): nil while the
    /// card's whole title bar is in the `clear` board rect; otherwise the card centred in the clear
    /// area, fully visible, at the current `zoom` or zoomed out just enough. The placement falls
    /// back to a slot off-screen when the view is full, and the new card takes the keyboard.
    public static func reveal(_ card: CGRect, clear: CGRect, viewport: CGSize, insets: ChromeInsets,
                              zoom: CGFloat, minZoom: CGFloat) -> (zoom: CGFloat, center: CGPoint)? {
        let titleBar = CGRect(x: card.minX, y: card.minY, width: card.width, height: CardGeometry.titleBarHeight)
        if clear.contains(titleBar) { return nil }
        return fit([card], viewport: viewport, insets: insets, margin: 20, minZoom: min(minZoom, zoom), maxZoom: zoom)
    }
}

/// Hit areas on a card that must stay usable when the board is zoomed out (10–25 %): they get a
/// minimum on-screen size, while the card's visual layout keeps its board-point sizes.
public enum CardHitGeometry {
    /// Visual side of a resize handle, in board points.
    public static let handleSide: CGFloat = 12
    public static let minimumHandleOnScreen: CGFloat = 10
    public static let minimumTitleBandOnScreen: CGFloat = 12

    /// Hit square of a resize handle centred on a card corner (card coordinates).
    public static func handleHitRect(center: CGPoint, magnification: CGFloat) -> CGRect {
        let side = max(handleSide, minimumHandleOnScreen / max(magnification, .ulpOfOne))
        return CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }

    /// Height of the band at the top of a card that starts a title-bar drag (card coordinates).
    public static func titleBandHeight(magnification: CGFloat) -> CGFloat {
        max(CardGeometry.titleBarHeight, minimumTitleBandOnScreen / max(magnification, .ulpOfOne))
    }

    /// What a click on a card reaches, after the views' own frames are set aside.
    public enum Target: Equatable, Sendable {
        /// A real interactive subview (title-bar button, resume toast, notice): the normal hit test.
        case control
        /// The resize handle at `handleCenters[index]`.
        case handle(Int)
        /// The widened title-bar drag band below the real title bar.
        case titleBand
        /// Nothing special: the normal hit test.
        case none
    }

    /// Hit priority at low zoom (point and rects in card coordinates). Real controls come first: at
    /// 25 % a corner handle's hit square is 40 pt wide and covers Close, and at 25 % and below the
    /// widened title band covers the top of the resume toast. Only the empty slop is left to the
    /// handles, then to the band. `handleCenters` is empty when the card is not selected.
    public static func target(at point: CGPoint, cardSize: CGSize, magnification: CGFloat,
                              handleCenters: [CGPoint], controls: [CGRect]) -> Target {
        if controls.contains(where: { $0.contains(point) }) { return .control }
        if let index = handleCenters.firstIndex(where: { handleHitRect(center: $0, magnification: magnification).contains(point) }) {
            return .handle(index)
        }
        if point.y >= CardGeometry.titleBarHeight, point.y < titleBandHeight(magnification: magnification),
           CGRect(origin: .zero, size: cardSize).contains(point) {
            return .titleBand
        }
        return .none
    }
}

/// Board shortcuts the menu bar cannot express on its own.
public enum BoardShortcut {
    /// ⌘+ : Command-Shift-= on a US layout, or an unshifted + key (keypad, other layouts). The
    /// Board menu's Zoom In item is ⌘=, which a "+" event does not match.
    public static func isZoomIn(charactersIgnoringModifiers: String?, command: Bool, control: Bool, option: Bool) -> Bool {
        command && !control && !option && charactersIgnoringModifiers == "+"
    }
}
