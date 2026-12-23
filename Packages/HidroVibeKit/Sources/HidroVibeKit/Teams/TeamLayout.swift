import CoreGraphics
import Foundation

public extension BoardRect {
    init(_ rect: CGRect) { self.init(x: rect.minX, y: rect.minY, w: rect.width, h: rect.height) }
    var cgRect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    /// New geometry, same unknown fields (a newer Hektro's keys survive a move).
    func moved(to rect: CGRect) -> BoardRect {
        var copy = self
        copy.x = rect.minX; copy.y = rect.minY; copy.w = rect.width; copy.h = rect.height
        return copy
    }
}

/// Geometry of team frames on the board.
public enum TeamLayout {
    public static let maxSeats = 12
    public static let gap: CGFloat = 24
    public static let padding: CGFloat = 20
    /// Band at the top of the frame that holds the header chip.
    public static let headerHeight: CGFloat = 34

    /// Cards per row: 4 = 2×2, 5 = 3+2, 7 = 3+3+1, 10 = 4+3+3, 12 = 4×3.
    public static func rows(for count: Int) -> [Int] {
        switch min(max(count, 1), maxSeats) {
        case 1: [1]
        case 2: [2]
        case 3: [3]
        case 4: [2, 2]
        case 5: [3, 2]
        case 6: [3, 3]
        case 7: [3, 3, 1]
        case 8: [3, 3, 2]
        case 9: [3, 3, 3]
        case 10: [4, 3, 3]
        case 11: [4, 4, 3]
        default: [4, 4, 4]
        }
    }

    /// Size of the cards block (no padding, no header).
    public static func blockSize(count: Int, cardSize: CGSize) -> CGSize {
        let rows = rows(for: count)
        let widest = CGFloat(rows.max() ?? 1)
        return CGSize(width: widest * cardSize.width + (widest - 1) * gap,
                      height: CGFloat(rows.count) * cardSize.height + CGFloat(rows.count - 1) * gap)
    }

    /// Card frames, row by row; a short row is centred under the widest one. `origin` = block top-left.
    public static func cardFrames(count: Int, cardSize: CGSize, origin: CGPoint) -> [CGRect] {
        let rows = rows(for: count)
        let block = blockSize(count: count, cardSize: cardSize)
        var frames: [CGRect] = []
        for (rowIndex, columns) in rows.enumerated() {
            let rowWidth = CGFloat(columns) * cardSize.width + CGFloat(columns - 1) * gap
            let left = origin.x + (block.width - rowWidth) / 2
            let top = origin.y + CGFloat(rowIndex) * (cardSize.height + gap)
            for column in 0..<columns {
                frames.append(CGRect(x: left + CGFloat(column) * (cardSize.width + gap), y: top,
                                     width: cardSize.width, height: cardSize.height))
            }
        }
        return frames
    }

    /// The frame drawn around members: their union, `padding` on every side, `headerHeight` on top.
    public static func frame(around members: [CGRect]) -> CGRect? {
        guard let first = members.first else { return nil }
        let union = members.dropFirst().reduce(first) { $0.union($1) }
        return CGRect(x: union.minX - padding, y: union.minY - padding - headerHeight,
                      width: union.width + 2 * padding, height: union.height + 2 * padding + headerHeight)
    }

    /// The team a card belongs to after a drag: the last (topmost) frame containing its centre.
    public static func team(containing card: CGRect, frames: [(id: UUID, frame: CGRect)]) -> UUID? {
        let center = CGPoint(x: card.midX, y: card.midY)
        return frames.last { $0.frame.contains(center) }?.id
    }

    /// "BACKEND · 2 working · 1 waiting · 1 idle". Paused members count as paused, not by state.
    public static func chipText(name: String, states: [ConsoleState], paused: Int) -> String {
        var parts = [name.uppercased()]
        let working = states.filter { $0 == .working }.count
        let waiting = states.filter { $0 == .needsYou || $0 == .error }.count
        let idle = states.filter { $0 == .ready }.count - paused
        let stopped = states.filter { $0 == .exited }.count
        if working > 0 { parts.append("\(working) working") }
        if waiting > 0 { parts.append("\(waiting) waiting") }
        if idle > 0 { parts.append("\(idle) idle") }
        if paused > 0 { parts.append("\(paused) paused") }
        if stopped > 0 { parts.append("\(stopped) stopped") }
        return parts.joined(separator: " · ")
    }
}
