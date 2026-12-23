import CoreGraphics
import Testing
@testable import HidroVibeKit

/// Settings ▸ Board ▸ "Snap cards to grid" gates BoardGrid's live snapping: ConsoleCardView passes
/// the setting as `snapping` to `BoardGrid.moved` and `BoardGrid.resized` on every drag event.
@Suite("Snap cards to grid setting")
struct SnapSettingTests {
    let start = CGRect(x: 103, y: 97, width: 640, height: 420)

    @Test func onByDefaultBecauseTheAppAlwaysSnapped() {
        #expect(BoardPrefs().snapToGrid)
    }

    @Test func onMovesAndResizesLandOnTheGrid() {
        #expect(BoardGrid.moved(start, by: CGVector(dx: 9, dy: 11), snapping: true) == CGRect(x: 120, y: 100, width: 640, height: 420))
        #expect(BoardGrid.moved(start, by: CGVector(dx: 9, dy: 11), snapping: true) == BoardGrid.moved(start, by: CGVector(dx: 9, dy: 11)))
        #expect(BoardGrid.resized(start, handle: .bottomRight, by: CGVector(dx: 13, dy: 27), snapping: true)
                == BoardGrid.resized(start, handle: .bottomRight, by: CGVector(dx: 13, dy: 27)))
    }

    @Test func offTheCardFollowsThePointerExactly() {
        #expect(BoardGrid.moved(start, by: CGVector(dx: 9, dy: 11), snapping: false) == CGRect(x: 112, y: 108, width: 640, height: 420))
        // Many tiny deltas add up to the same free position.
        var total = CGVector.zero
        var frame = start
        for _ in 0..<4 {
            total.dx += 6
            frame = BoardGrid.moved(start, by: total, snapping: false)
        }
        #expect(frame.minX == 127)
    }

    @Test func offResizeFollowsThePointerAndKeepsTheOppositeCorner() {
        #expect(BoardGrid.resized(start, handle: .bottomRight, by: CGVector(dx: 13, dy: 27), snapping: false)
                == CGRect(x: 103, y: 97, width: 653, height: 447))
        let fromTopLeft = BoardGrid.resized(start, handle: .topLeft, by: CGVector(dx: 13, dy: 27), snapping: false)
        #expect(fromTopLeft == CGRect(x: 116, y: 124, width: 627, height: 393))
        #expect(fromTopLeft.maxX == start.maxX && fromTopLeft.maxY == start.maxY)
    }

    @Test func offResizeStillStopsAtTheMinimumSize() {
        let shrunk = BoardGrid.resized(start, handle: .topLeft, by: CGVector(dx: 1000, dy: 1000), snapping: false)
        #expect(shrunk.size == CardGeometry.minimumSize)
        #expect(shrunk.maxX == start.maxX && shrunk.maxY == start.maxY)
    }

    @Test func newCardPresetsSitOnTheGrid() {
        for preset in CardSizePreset.allCases {
            let size = preset.size
            #expect(size.width.truncatingRemainder(dividingBy: BoardGrid.step) == 0, "\(preset) width")
            #expect(size.height.truncatingRemainder(dividingBy: BoardGrid.step) == 0, "\(preset) height")
        }
    }
}
