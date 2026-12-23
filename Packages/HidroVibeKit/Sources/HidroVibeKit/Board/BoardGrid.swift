import CoreGraphics

/// The board's snap grid (board points, y grows downward). Card edges land on multiples of `step`,
/// so two cards sized by hand reach the same size instead of a near miss. Every second grid line
/// is a canvas dot (the dots are 40 pt apart at 100 %).
public enum BoardGrid {
    public static let step: CGFloat = 20
    /// Space between cells, and around them, in "Arrange in Grid".
    public static let gap: CGFloat = 20

    public static func snap(_ value: CGFloat) -> CGFloat { (value / step).rounded() * step }
    static func snapDown(_ value: CGFloat) -> CGFloat { (value / step).rounded(.down) * step }
    static func snapUp(_ value: CGFloat) -> CGFloat { (value / step).rounded(.up) * step }

    /// A card dragged by its title bar `total` points since the drag began: same size, top-left
    /// corner on the grid. Snapping from the drag start (not per event) lets tiny deltas add up.
    /// `snapping` false (Settings ▸ Board ▸ "Snap cards to grid" off): the card follows the pointer.
    public static func moved(_ start: CGRect, by total: CGVector, snapping: Bool = true) -> CGRect {
        guard snapping else { return start.offsetBy(dx: total.dx, dy: total.dy) }
        return CGRect(x: snap(start.minX + total.dx), y: snap(start.minY + total.dy), width: start.width, height: start.height)
    }

    /// A card resized from `handle` by `total` points since the drag began: the dragged edges land
    /// on the grid, the opposite corner stays where it was, and the size never goes under
    /// `CardGeometry.minimumSize` (the dragged edge stops on the last grid line that keeps it).
    /// `snapping` false: the dragged edges follow the pointer (`CardGeometry.resized`, same minimum).
    public static func resized(_ start: CGRect, handle: ResizeHandle, by total: CGVector, snapping: Bool = true) -> CGRect {
        guard snapping else { return CardGeometry.resized(start, handle: handle, by: total) }
        let minimum = CardGeometry.minimumSize
        var minX = start.minX, minY = start.minY, maxX = start.maxX, maxY = start.maxY
        func low(_ proposed: CGFloat, opposite: CGFloat, length: CGFloat) -> CGFloat {
            min(snap(proposed), snapDown(opposite - length))
        }
        func high(_ proposed: CGFloat, opposite: CGFloat, length: CGFloat) -> CGFloat {
            max(snap(proposed), snapUp(opposite + length))
        }
        switch handle {
        case .topLeft:
            minX = low(minX + total.dx, opposite: maxX, length: minimum.width)
            minY = low(minY + total.dy, opposite: maxY, length: minimum.height)
        case .topRight:
            maxX = high(maxX + total.dx, opposite: minX, length: minimum.width)
            minY = low(minY + total.dy, opposite: maxY, length: minimum.height)
        case .bottomLeft:
            minX = low(minX + total.dx, opposite: maxX, length: minimum.width)
            maxY = high(maxY + total.dy, opposite: minY, length: minimum.height)
        case .bottomRight:
            maxX = high(maxX + total.dx, opposite: minX, length: minimum.width)
            maxY = high(maxY + total.dy, opposite: minY, length: minimum.height)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Indices of `frames` in reading order: rows top to bottom, each row left to right. A card
    /// joins the row above while its top is within half a minimum card height of that row's top,
    /// so cards placed by hand a few points apart still read as one row.
    public static func readingOrder(_ frames: [CGRect]) -> [Int] {
        let tolerance = CardGeometry.minimumSize.height / 2
        let byTop = frames.indices.sorted { (frames[$0].minY, frames[$0].minX) < (frames[$1].minY, frames[$1].minX) }
        var rows: [[Int]] = []
        var rowTop: CGFloat = 0
        for index in byTop {
            if !rows.isEmpty, frames[index].minY - rowTop < tolerance {
                rows[rows.count - 1].append(index)
            } else {
                rows.append([index])
                rowTop = frames[index].minY
            }
        }
        return rows.flatMap { row in row.sorted { frames[$0].minX < frames[$1].minX } }
    }

    /// "Arrange in Grid": `count` equal cells in reading order (row by row, left to right), on the
    /// grid, filling `clear` (the part of the view no chrome covers, at 100 %) with `gap` between
    /// and around them. The column count is the one that shows each cell biggest on screen,
    /// measured against a new card's shape (`CardGeometry.defaultSize`), so cells stay wide enough
    /// for a terminal. Cells never go under `CardGeometry.minimumSize`: when that many do not fit,
    /// the grid is centred on `clear` and overflows it (the caller zooms out to show it).
    public static func arranged(count: Int, in clear: CGRect) -> [CGRect] {
        guard count > 0 else { return [] }
        let minimum = CardGeometry.minimumSize, ideal = CardGeometry.defaultSize
        var best: (score: CGFloat, cols: Int, cell: CGSize)?
        for cols in 1...count {
            let rows = (count + cols - 1) / cols
            let raw = CGSize(width: (clear.width - gap * CGFloat(cols + 1)) / CGFloat(cols),
                             height: (clear.height - gap * CGFloat(rows + 1)) / CGFloat(rows))
            let cell = CGSize(width: max(snapDown(raw.width), minimum.width), height: max(snapDown(raw.height), minimum.height))
            let gridWidth: CGFloat = CGFloat(cols) * cell.width + gap * CGFloat(cols + 1)
            let gridHeight: CGFloat = CGFloat(rows) * cell.height + gap * CGFloat(rows + 1)
            // Zoom needed to show the whole grid (1 when it fits), times the cell's size against a new card's.
            let fit: CGFloat = min(1, clear.width / gridWidth, clear.height / gridHeight)
            let score = fit * min(cell.width / ideal.width, cell.height / ideal.height)
            if best == nil || score > best!.score || (score == best!.score && squarer(cols, than: best!.cols, count: count)) {
                best = (score, cols, cell)
            }
        }
        guard let best else { return [] }
        let rows = (count + best.cols - 1) / best.cols
        let size = CGSize(width: CGFloat(best.cols) * best.cell.width + gap * CGFloat(best.cols - 1),
                          height: CGFloat(rows) * best.cell.height + gap * CGFloat(rows - 1))
        let origin = CGPoint(x: snap(clear.midX - size.width / 2), y: snap(clear.midY - size.height / 2))
        return cells(count: count, columns: best.cols, cell: best.cell, origin: origin)
    }

    /// "Arrange in Grid" with a card selected: `count` cells of that card's size (on the grid, never
    /// under `CardGeometry.minimumSize`) in reading order, `gap` apart, the grid centred on `clear`
    /// (the part of the view no chrome covers, at 100 %). The column count is the one `tiled` picks,
    /// so the grid's shape is closest to the view's. When it does not fit, it overflows `clear`
    /// (the caller zooms out to show it).
    public static func arranged(count: Int, cell: CGSize, in clear: CGRect) -> [CGRect] {
        guard count > 0 else { return [] }
        let cell = sized(cell)
        let cols = columns(count: count, cell: cell, view: clear.size)
        let rows = (count + cols - 1) / cols
        let size = CGSize(width: CGFloat(cols) * cell.width + gap * CGFloat(cols - 1),
                          height: CGFloat(rows) * cell.height + gap * CGFloat(rows - 1))
        let origin = CGPoint(x: snap(clear.midX - size.width / 2), y: snap(clear.midY - size.height / 2))
        return cells(count: count, columns: cols, cell: cell, origin: origin)
    }

    /// "Match Selected Size": `count` cells of the selected card's size (on the grid, never under
    /// `CardGeometry.minimumSize`) in reading order from `anchor` (the first card's top-left,
    /// snapped), `gap` apart. The column count makes the grid's shape closest to `view` (the clear
    /// area's size), so fitting it shows the cells biggest.
    public static func tiled(count: Int, cell: CGSize, from anchor: CGPoint, view: CGSize) -> [CGRect] {
        guard count > 0 else { return [] }
        let cell = sized(cell)
        return cells(count: count, columns: columns(count: count, cell: cell, view: view),
                     cell: cell, origin: CGPoint(x: snap(anchor.x), y: snap(anchor.y)))
    }

    /// A selected card's size as a cell: on the grid, never under `CardGeometry.minimumSize`.
    static func sized(_ cell: CGSize) -> CGSize {
        let minimum = CardGeometry.minimumSize
        return CGSize(width: max(snap(cell.width), minimum.width), height: max(snap(cell.height), minimum.height))
    }

    /// The column count for `count` cells of `cell` size whose grid's shape is closest to `view`,
    /// so fitting it shows the cells biggest.
    static func columns(count: Int, cell: CGSize, view: CGSize) -> Int {
        var best: (onBoard: Bool, fit: CGFloat, cols: Int)?
        for cols in 1...count {
            let rows = (count + cols - 1) / cols
            let gridWidth: CGFloat = CGFloat(cols) * cell.width + gap * CGFloat(cols - 1)
            let gridHeight: CGFloat = CGFloat(rows) * cell.height + gap * CGFloat(rows - 1)
            // A huge selected card: a shape the board cannot hold would push cards off it, so any
            // shape that fits on the board beats every shape that does not.
            let onBoard = gridWidth <= BoardBounds.rect.width && gridHeight <= BoardBounds.rect.height
            let fit: CGFloat = min(view.width / gridWidth, view.height / gridHeight)
            if let current = best, current.onBoard && !onBoard { continue }
            if best == nil || (onBoard && !best!.onBoard) || fit > best!.fit
                || (fit == best!.fit && squarer(cols, than: best!.cols, count: count)) {
                best = (onBoard, fit, cols)
            }
        }
        return best?.cols ?? 1
    }

    /// Equal scores (a collapsed view scores every layout 0): the squarest grid wins.
    static func squarer(_ cols: Int, than other: Int, count: Int) -> Bool {
        let root = CGFloat(count).squareRoot()
        return abs(CGFloat(cols) - root) < abs(CGFloat(other) - root)
    }

    /// `count` cells row by row from `origin`, `gap` apart, the whole grid kept on the board (the
    /// board's edges are on the grid, so the shift is too).
    static func cells(count: Int, columns: Int, cell: CGSize, origin: CGPoint) -> [CGRect] {
        let rows = (count + columns - 1) / columns
        let size = CGSize(width: CGFloat(columns) * cell.width + gap * CGFloat(columns - 1),
                          height: CGFloat(rows) * cell.height + gap * CGFloat(rows - 1))
        let origin = BoardBounds.clamp(card: CGRect(origin: origin, size: size)).origin
        return (0..<count).map { index in
            CGRect(x: origin.x + CGFloat(index % columns) * (cell.width + gap),
                   y: origin.y + CGFloat(index / columns) * (cell.height + gap),
                   width: cell.width, height: cell.height)
        }
    }
}
