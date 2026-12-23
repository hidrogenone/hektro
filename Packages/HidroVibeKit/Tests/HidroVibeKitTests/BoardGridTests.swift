import CoreGraphics
import Testing
@testable import HidroVibeKit

@Suite("BoardGrid")
struct BoardGridTests {
    func onGrid(_ rect: CGRect) -> Bool {
        [rect.minX, rect.minY, rect.width, rect.height].allSatisfy { $0.truncatingRemainder(dividingBy: BoardGrid.step) == 0 }
    }

    // MARK: Move

    @Test func disablingSnapPreservesPreciseDragDeltas() {
        let start = CGRect(x: 103.5, y: -47, width: 640, height: 420)
        let moved = BoardGrid.moved(start, by: CGVector(dx: 7.25, dy: 11), snapping: false)
        #expect(moved == CGRect(x: 110.75, y: -36, width: 640, height: 420))
    }

    @Test func disablingSnapResizesPreciselyAndKeepsMinimumBounds() {
        let start = CGRect(x: 100, y: 100, width: 640, height: 420)
        let resized = BoardGrid.resized(start, handle: .topLeft, by: CGVector(dx: 13, dy: 27), snapping: false)
        #expect(resized == CGRect(x: 113, y: 127, width: 627, height: 393))
        let shrunk = BoardGrid.resized(start, handle: .topLeft, by: CGVector(dx: 1000, dy: 1000), snapping: false)
        #expect(shrunk.size == CardGeometry.minimumSize)
        #expect(shrunk.maxX == start.maxX)
        #expect(shrunk.maxY == start.maxY)
    }

    @Test func moveLandsTopLeftOnGridAndKeepsSize() {
        let start = CGRect(x: 100, y: 100, width: 640, height: 420)
        #expect(BoardGrid.moved(start, by: CGVector(dx: 9, dy: 11)) == CGRect(x: 100, y: 120, width: 640, height: 420))
        #expect(BoardGrid.moved(start, by: CGVector(dx: -31, dy: 0)) == CGRect(x: 60, y: 100, width: 640, height: 420))
    }

    @Test func smallMovesAddUpFromTheDragStart() {
        // A drag is many tiny deltas: each event re-snaps from the start, so 4 × 6 pt moves the card one step.
        let start = CGRect(x: 0, y: 0, width: 640, height: 420)
        var total = CGVector.zero
        var frame = start
        for _ in 0..<4 {
            total.dx += 6
            frame = BoardGrid.moved(start, by: total)
        }
        #expect(frame.minX == 20)
    }

    @Test func moveAlignsACardSavedOffTheGrid() {
        let old = CGRect(x: 103.5, y: -47, width: 640, height: 420)
        let moved = BoardGrid.moved(old, by: CGVector(dx: 1, dy: 1))
        #expect(moved.origin == CGPoint(x: 100, y: -40))
    }

    // MARK: Resize

    @Test func resizeLandsTheDraggedCornerOnGrid() {
        let start = CGRect(x: 100, y: 100, width: 640, height: 420)
        #expect(BoardGrid.resized(start, handle: .bottomRight, by: CGVector(dx: 13, dy: 27))
                == CGRect(x: 100, y: 100, width: 660, height: 440))
        #expect(BoardGrid.resized(start, handle: .topLeft, by: CGVector(dx: 13, dy: 27))
                == CGRect(x: 120, y: 120, width: 620, height: 400))
        #expect(BoardGrid.resized(start, handle: .topRight, by: CGVector(dx: -9, dy: -9))
                == CGRect(x: 100, y: 100, width: 640, height: 420))
        #expect(BoardGrid.resized(start, handle: .bottomLeft, by: CGVector(dx: -11, dy: 31))
                == CGRect(x: 80, y: 100, width: 660, height: 460))
    }

    @Test func twoCardsResizedByHandReachTheSameSize() {
        // The point of the grid: sizes come in 20 pt steps, so a near miss becomes an exact match.
        let a = BoardGrid.resized(CGRect(x: 0, y: 0, width: 640, height: 420), handle: .bottomRight, by: CGVector(dx: 57, dy: 33))
        let b = BoardGrid.resized(CGRect(x: 800, y: 0, width: 640, height: 420), handle: .bottomRight, by: CGVector(dx: 63, dy: 38))
        #expect(a.size == b.size)
    }

    @Test func resizeNeverGoesUnderTheMinimumAndKeepsTheOppositeCorner() {
        let start = CGRect(x: 100, y: 100, width: 640, height: 420)
        let shrunk = BoardGrid.resized(start, handle: .topLeft, by: CGVector(dx: 1000, dy: 1000))
        #expect(shrunk.size == CardGeometry.minimumSize)
        #expect(shrunk.maxX == start.maxX && shrunk.maxY == start.maxY)
        let shrunkRight = BoardGrid.resized(start, handle: .bottomRight, by: CGVector(dx: -1000, dy: -1000))
        #expect(shrunkRight == CGRect(x: 100, y: 100, width: 320, height: 200))
    }

    @Test func minimumOnAnOffGridCardStaysOnGrid() {
        // Opposite corner off the grid: the dragged edge stops on the last grid line that keeps the minimum.
        let start = CGRect(x: 105, y: 105, width: 640, height: 420)
        let shrunk = BoardGrid.resized(start, handle: .bottomRight, by: CGVector(dx: -1000, dy: -1000))
        #expect(shrunk.maxX == 440 && shrunk.maxY == 320)
        #expect(shrunk.width >= CardGeometry.minimumSize.width && shrunk.height >= CardGeometry.minimumSize.height)
    }

    // MARK: Reading order

    @Test func readingOrderIsRowsTopToBottomThenLeftToRight() {
        let frames = [
            CGRect(x: 700, y: 10, width: 640, height: 420),   // row 1, right (a bit lower than its neighbour)
            CGRect(x: 0, y: 500, width: 640, height: 420),    // row 2, left
            CGRect(x: 0, y: 0, width: 640, height: 420),      // row 1, left
            CGRect(x: 700, y: 480, width: 640, height: 420),  // row 2, right (a bit higher)
        ]
        #expect(BoardGrid.readingOrder(frames) == [2, 0, 1, 3])
    }

    @Test func readingOrderOfNothingIsEmpty() {
        #expect(BoardGrid.readingOrder([]).isEmpty)
    }

    // MARK: Arrange

    // MacBook-sized view at 100 %, after the chrome is taken out.
    let clear = CGRect(x: -700, y: -440, width: 1400, height: 880)

    @Test func arrangeMakesEveryCardTheSameSizeOnTheGrid() {
        for count in 1...16 {
            let cells = BoardGrid.arranged(count: count, in: clear)
            #expect(cells.count == count)
            #expect(Set(cells.map { "\($0.size)" }).count == 1, "count \(count): sizes differ")
            #expect(cells.allSatisfy(onGrid), "count \(count): off the grid")
            for (i, a) in cells.enumerated() {
                for b in cells[(i + 1)...] { #expect(!a.intersects(b), "count \(count): overlap") }
            }
        }
    }

    @Test func fourCardsAreTwoByTwoFillingTheView() {
        let cells = BoardGrid.arranged(count: 4, in: clear)
        #expect(Set(cells.map(\.minX)).count == 2)
        #expect(Set(cells.map(\.minY)).count == 2)
        let union = cells.dropFirst().reduce(cells[0]) { $0.union($1) }
        #expect(clear.contains(union))
        // Filling: less than one step plus the gaps is left over on each axis.
        #expect(clear.width - union.width <= 2 * BoardGrid.gap + 2 * BoardGrid.step)
        #expect(clear.height - union.height <= 2 * BoardGrid.gap + 2 * BoardGrid.step)
    }

    @Test func gapsBetweenNeighboursAreEqual() {
        let cells = BoardGrid.arranged(count: 4, in: clear)
        let xs = Set(cells.map(\.minX)).sorted(), ys = Set(cells.map(\.minY)).sorted()
        #expect(xs[1] - (xs[0] + cells[0].width) == BoardGrid.gap)
        #expect(ys[1] - (ys[0] + cells[0].height) == BoardGrid.gap)
    }

    @Test func twoCardsSitSideBySideOnAWideView() {
        let cells = BoardGrid.arranged(count: 2, in: clear)
        #expect(cells[0].minY == cells[1].minY)
        #expect(cells[1].minX > cells[0].maxX)
    }

    @Test func nineCardsAreThreeByThree() {
        let cells = BoardGrid.arranged(count: 9, in: clear)
        #expect(Set(cells.map(\.minX)).count == 3)
        #expect(Set(cells.map(\.minY)).count == 3)
    }

    @Test func cellsGoInReadingOrder() {
        let cells = BoardGrid.arranged(count: 4, in: clear)
        #expect(cells[0].minY == cells[1].minY && cells[0].minX < cells[1].minX)
        #expect(cells[2].minY > cells[0].minY && cells[2].minX == cells[0].minX)
    }

    @Test func tooManyForTheViewKeepTheMinimumSize() {
        let cells = BoardGrid.arranged(count: 40, in: clear)
        #expect(cells.count == 40)
        #expect(cells[0].size == CardGeometry.minimumSize)
    }

    @Test func aTinyViewStillGivesMinimumSizedCells() {
        let cells = BoardGrid.arranged(count: 3, in: CGRect(x: 0, y: 0, width: 0, height: 0))
        #expect(cells.count == 3)
        #expect(cells.allSatisfy { $0.size == CardGeometry.minimumSize })
    }

    @Test func aCollapsedViewGivesASquareGridNotOneColumn() {
        let cells = BoardGrid.arranged(count: 9, in: CGRect(x: 0, y: 0, width: 0, height: 600))
        #expect(Set(cells.map(\.minX)).count == 3)
        #expect(Set(cells.map(\.minY)).count == 3)
    }

    @Test func arrangeOfNothingIsEmpty() {
        #expect(BoardGrid.arranged(count: 0, in: clear).isEmpty)
    }

    @Test func arrangementNearTheBoardEdgeStaysOnTheBoard() {
        let edge = CGRect(x: BoardBounds.halfExtent - 300, y: BoardBounds.halfExtent - 200, width: 1400, height: 880)
        let cells = BoardGrid.arranged(count: 4, in: edge)
        #expect(cells.allSatisfy { BoardBounds.rect.contains($0) })
        #expect(cells.allSatisfy(onGrid))
    }

    // MARK: Arrange with a card selected

    @Test func arrangeGivesEveryCardTheSelectedSizeNotASmallCell() {
        let big = CGSize(width: 900, height: 600)
        for count in 1...12 {
            let cells = BoardGrid.arranged(count: count, cell: big, in: clear)
            #expect(cells.count == count)
            #expect(cells.allSatisfy { $0.size == big }, "count \(count): not the selected size")
            #expect(cells.allSatisfy(onGrid), "count \(count): off the grid")
            for (i, a) in cells.enumerated() {
                for b in cells[(i + 1)...] { #expect(!a.intersects(b), "count \(count): overlap") }
            }
        }
    }

    @Test func arrangeWithASelectedCardCentresTheGridOnTheView() {
        let cells = BoardGrid.arranged(count: 4, cell: CGSize(width: 640, height: 420), in: clear)
        let union = cells.dropFirst().reduce(cells[0]) { $0.union($1) }
        #expect(abs(union.midX - clear.midX) <= BoardGrid.step)
        #expect(abs(union.midY - clear.midY) <= BoardGrid.step)
        #expect(Set(cells.map(\.minX)).count == 2 && Set(cells.map(\.minY)).count == 2)
        #expect(cells[1].minX == cells[0].maxX + BoardGrid.gap && cells[2].minY == cells[0].maxY + BoardGrid.gap)
    }

    @Test func arrangeWithASelectedCardSnapsItsSizeAndKeepsTheMinimum() {
        #expect(BoardGrid.arranged(count: 2, cell: CGSize(width: 643, height: 417.5), in: clear)[0].size == CGSize(width: 640, height: 420))
        #expect(BoardGrid.arranged(count: 2, cell: CGSize(width: 100, height: 50), in: clear)[0].size == CardGeometry.minimumSize)
    }

    @Test func arrangeWithASelectedCardNearTheBoardEdgeStaysOnTheBoard() {
        let edge = CGRect(x: BoardBounds.halfExtent - 300, y: BoardBounds.halfExtent - 200, width: 1400, height: 880)
        let cells = BoardGrid.arranged(count: 4, cell: CGSize(width: 640, height: 420), in: edge)
        #expect(cells.allSatisfy { BoardBounds.rect.contains($0) })
        #expect(cells.allSatisfy(onGrid))
    }

    @Test func arrangeWithASelectedCardOfNothingIsEmpty() {
        #expect(BoardGrid.arranged(count: 0, cell: CGSize(width: 640, height: 420), in: clear).isEmpty)
    }

    // MARK: Match selected size

    let view = CGSize(width: 1400, height: 880)

    @Test func matchGivesEveryCardTheSelectedSizeOnTheGrid() {
        for count in 1...12 {
            let cells = BoardGrid.tiled(count: count, cell: CGSize(width: 640, height: 420), from: CGPoint(x: -700, y: -400), view: view)
            #expect(cells.count == count)
            #expect(cells.allSatisfy { $0.size == CGSize(width: 640, height: 420) })
            #expect(cells.allSatisfy(onGrid), "count \(count): off the grid")
            for (i, a) in cells.enumerated() {
                for b in cells[(i + 1)...] { #expect(!a.intersects(b), "count \(count): overlap") }
            }
        }
    }

    @Test func matchStartsAtTheFirstCardsCornerOnTheGrid() {
        let cells = BoardGrid.tiled(count: 3, cell: CGSize(width: 640, height: 420), from: CGPoint(x: -693.4, y: 128.9), view: view)
        #expect(cells[0].origin == CGPoint(x: -700, y: 120))
    }

    @Test func matchSnapsTheSelectedSizeAndKeepsTheMinimum() {
        let snapped = BoardGrid.tiled(count: 2, cell: CGSize(width: 643, height: 417.5), from: .zero, view: view)
        #expect(snapped[0].size == CGSize(width: 640, height: 420))
        let tiny = BoardGrid.tiled(count: 2, cell: CGSize(width: 100, height: 50), from: .zero, view: view)
        #expect(tiny[0].size == CardGeometry.minimumSize)
    }

    @Test func matchPicksTheGridShapeClosestToTheView() {
        let cell = CGSize(width: 640, height: 420)
        let four = BoardGrid.tiled(count: 4, cell: cell, from: .zero, view: view)
        #expect(Set(four.map(\.minX)).count == 2 && Set(four.map(\.minY)).count == 2)
        let wide = BoardGrid.tiled(count: 3, cell: cell, from: .zero, view: CGSize(width: 3000, height: 500))
        #expect(Set(wide.map(\.minY)).count == 1)
        let tall = BoardGrid.tiled(count: 3, cell: cell, from: .zero, view: CGSize(width: 700, height: 2000))
        #expect(Set(tall.map(\.minX)).count == 1)
    }

    @Test func matchCellsGoInReadingOrderWithTheGap() {
        let cells = BoardGrid.tiled(count: 4, cell: CGSize(width: 640, height: 420), from: .zero, view: view)
        #expect(cells[1].minY == cells[0].minY && cells[1].minX == cells[0].maxX + BoardGrid.gap)
        #expect(cells[2].minX == cells[0].minX && cells[2].minY == cells[0].maxY + BoardGrid.gap)
    }

    @Test func matchOnACollapsedViewIsSquarish() {
        let cells = BoardGrid.tiled(count: 9, cell: CGSize(width: 640, height: 420), from: .zero, view: .zero)
        #expect(Set(cells.map(\.minX)).count == 3)
    }

    @Test func matchNearTheBoardEdgeStaysOnTheBoard() {
        let anchor = CGPoint(x: BoardBounds.halfExtent - 500, y: BoardBounds.halfExtent - 300)
        let cells = BoardGrid.tiled(count: 4, cell: CGSize(width: 640, height: 420), from: anchor, view: view)
        #expect(cells.allSatisfy { BoardBounds.rect.contains($0) })
        #expect(cells.allSatisfy(onGrid))
    }

    @Test func matchWithAHugeSelectedCardKeepsEveryCardOnTheBoard() {
        // One column of three 15000-tall cards would be 45040 tall on a 40000 board.
        let cells = BoardGrid.tiled(count: 3, cell: CGSize(width: 15000, height: 15000), from: .zero, view: CGSize(width: 700, height: 2000))
        #expect(cells.allSatisfy { BoardBounds.rect.contains($0) })
    }

    @Test func matchOfNothingIsEmpty() {
        #expect(BoardGrid.tiled(count: 0, cell: CGSize(width: 640, height: 420), from: .zero, view: view).isEmpty)
    }

    // MARK: New cards

    @Test func newCardPlacementIsOnTheGrid() {
        let placed = CardGeometry.placement(for: CardGeometry.defaultSize, around: CGPoint(x: 13, y: -7), avoiding: [])
        #expect(onGrid(placed))
        let clearPlaced = CardGeometry.placement(for: CardGeometry.defaultSize, around: CGPoint(x: 13, y: -7), avoiding: [],
                                                 clear: CGRect(x: -693, y: -431, width: 1400, height: 880))
        #expect(onGrid(clearPlaced))
        #expect(clearPlaced.minX >= -693 && clearPlaced.minY >= -431)
    }

    @Test func busyBoardPlacementIsOnTheGrid() {
        let existing = [CGRect(x: -320, y: -210, width: 640, height: 420)]
        let placed = CardGeometry.placement(for: CardGeometry.defaultSize, around: .zero, avoiding: existing,
                                            clear: CGRect(x: -693, y: -431, width: 1400, height: 880))
        #expect(onGrid(placed))
        #expect(!placed.intersects(existing[0]))
    }
}
