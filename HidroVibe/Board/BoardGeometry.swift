import CoreGraphics
import HidroVibeKit

/// The board is an infinite plane; the canvas view is a large finite document whose centre is
/// board (0, 0). Board rects can have negative coordinates.
enum BoardGeometry {
    static let canvasSize: CGFloat = BoardBounds.rect.width
    static let origin: CGFloat = canvasSize / 2

    static func canvasRect(forBoard rect: CGRect) -> CGRect {
        rect.offsetBy(dx: origin, dy: origin)
    }

    static func boardRect(forCanvas rect: CGRect) -> CGRect {
        rect.offsetBy(dx: -origin, dy: -origin)
    }

    static func canvasPoint(forBoard point: CGPoint) -> CGPoint {
        CGPoint(x: point.x + origin, y: point.y + origin)
    }

    static func boardPoint(forCanvas point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - origin, y: point.y - origin)
    }
}
