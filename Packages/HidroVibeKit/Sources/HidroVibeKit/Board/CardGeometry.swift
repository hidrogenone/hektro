import CoreGraphics

public enum ResizeHandle: CaseIterable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight
}

/// Card frame math in board coordinates (y grows downward).
public enum CardGeometry {
    public static let minimumSize = CGSize(width: 320, height: 200)
    public static let defaultSize = CGSize(width: 640, height: 420)
    /// Height of the card's title bar (the drag strip at the top of every card).
    public static let titleBarHeight: CGFloat = 30

    public static func resized(_ frame: CGRect, handle: ResizeHandle, by delta: CGVector) -> CGRect {
        var minX = frame.minX, minY = frame.minY, maxX = frame.maxX, maxY = frame.maxY
        switch handle {
        case .topLeft: minX += delta.dx; minY += delta.dy
        case .topRight: maxX += delta.dx; minY += delta.dy
        case .bottomLeft: minX += delta.dx; maxY += delta.dy
        case .bottomRight: maxX += delta.dx; maxY += delta.dy
        }
        // Clamp while keeping the opposite corner where it was.
        if maxX - minX < minimumSize.width {
            if handle == .topLeft || handle == .bottomLeft { minX = maxX - minimumSize.width } else { maxX = minX + minimumSize.width }
        }
        if maxY - minY < minimumSize.height {
            if handle == .topLeft || handle == .topRight { minY = maxY - minimumSize.height } else { maxY = minY + minimumSize.height }
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Like `placement(for:around:avoiding:)`, but kept clear of the chrome floating over the board.
    /// `clear` is the board rect no chrome covers (`BoardCamera.clearRect`). The card is centred in
    /// it and pinned to its top-left when larger than it, so the title bar is never under the top
    /// bar or the rail. If the board is busy, the first free slot whose title bar is fully in the
    /// clear area wins; then any free slot not above or left of it (off-screen below or right is
    /// still reachable by panning, under the top bar is not).
    public static func placement(for size: CGSize, around center: CGPoint, avoiding existing: [CGRect], clear: CGRect?) -> CGRect {
        guard let clear else { return placement(for: size, around: center, avoiding: existing) }
        // On the board grid; pinned to the first grid line inside the clear area, never under the chrome.
        var base = CGRect(x: BoardGrid.snap(clear.midX - size.width / 2), y: BoardGrid.snap(clear.midY - size.height / 2),
                          width: size.width, height: size.height)
        if base.minX < clear.minX { base.origin.x = BoardGrid.snapUp(clear.minX) }
        if base.minY < clear.minY { base.origin.y = BoardGrid.snapUp(clear.minY) }
        func free(_ rect: CGRect) -> Bool { !existing.contains { $0.insetBy(dx: -10, dy: -10).intersects(rect) } }
        func notUnderChrome(_ rect: CGRect) -> Bool { rect.minY >= clear.minY && rect.minX >= clear.minX }
        func titleBarVisible(_ rect: CGRect) -> Bool {
            notUnderChrome(rect) && rect.minY + titleBarHeight <= clear.maxY && rect.minX < clear.maxX
        }
        var fallback: CGRect?
        for candidate in candidates(around: base) where free(candidate) && notUnderChrome(candidate) {
            if titleBarVisible(candidate) { return candidate }
            if fallback == nil { fallback = candidate }
        }
        return fallback ?? base.offsetBy(dx: CGFloat(existing.count) * 40, dy: CGFloat(existing.count) * 40)
    }

    /// `base`, then a square grid walked outward ring by ring in 40 pt steps (60 rings).
    private static func candidates(around base: CGRect) -> [CGRect] {
        var result = [base]
        let step: CGFloat = 40
        for ring in 1...60 {
            let reach = CGFloat(ring) * step
            for dx in stride(from: -reach, through: reach, by: step) {
                for dy in [-reach, reach] { result.append(base.offsetBy(dx: dx, dy: dy)) }
            }
            for dy in stride(from: -reach + step, through: reach - step, by: step) {
                for dx in [-reach, reach] { result.append(base.offsetBy(dx: dx, dy: dy)) }
            }
        }
        return result
    }

    /// Centred on `center` (top-left on the board grid); if that overlaps, walks a grid outward in 40 pt steps.
    public static func placement(for size: CGSize, around center: CGPoint, avoiding existing: [CGRect]) -> CGRect {
        let base = CGRect(x: BoardGrid.snap(center.x - size.width / 2), y: BoardGrid.snap(center.y - size.height / 2),
                          width: size.width, height: size.height)
        func free(_ rect: CGRect) -> Bool { !existing.contains { $0.insetBy(dx: -10, dy: -10).intersects(rect) } }
        return candidates(around: base).first(where: free)
            ?? base.offsetBy(dx: CGFloat(existing.count) * 40, dy: CGFloat(existing.count) * 40)
    }

    /// `frame` with its origin on the `grid` (board points); size unchanged. For a dropped card.
    public static func snappedOrigin(_ frame: CGRect, grid: CGFloat) -> CGRect {
        CGRect(x: (frame.minX / grid).rounded() * grid, y: (frame.minY / grid).rounded() * grid,
               width: frame.width, height: frame.height)
    }

    /// Every edge on the `grid`, never smaller than `minimumSize`. For a resized card.
    public static func snapped(_ frame: CGRect, grid: CGFloat) -> CGRect {
        func snap(_ value: CGFloat) -> CGFloat { (value / grid).rounded() * grid }
        let minX = snap(frame.minX), minY = snap(frame.minY)
        let maxX = max(snap(frame.maxX), minX + (minimumSize.width / grid).rounded(.up) * grid)
        let maxY = max(snap(frame.maxY), minY + (minimumSize.height / grid).rounded(.up) * grid)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
