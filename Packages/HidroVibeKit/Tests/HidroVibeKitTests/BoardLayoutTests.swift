import CoreGraphics
import Testing
@testable import HidroVibeKit

/// K4 + board/F1: the camera and every card stay on the finite 40 000 pt canvas.
@Suite("BoardBounds")
struct BoardBoundsTests {
    @Test func boardRectIsTheCanvasAroundTheOrigin() {
        #expect(BoardBounds.rect == CGRect(x: -20_000, y: -20_000, width: 40_000, height: 40_000))
    }

    @Test func cardInsideTheBoardIsUnchanged() {
        let frame = CGRect(x: 100, y: -300, width: 640, height: 420)
        #expect(BoardBounds.clamp(card: frame) == frame)
    }

    @Test func cardPastTheRightAndBottomEdgeIsPulledBackWhole() {
        let clamped = BoardBounds.clamp(card: CGRect(x: 29_000, y: 19_900, width: 640, height: 420))
        #expect(clamped == CGRect(x: 20_000 - 640, y: 20_000 - 420, width: 640, height: 420))
    }

    @Test func cardPastTheLeftAndTopEdgeIsPulledBackWhole() {
        let clamped = BoardBounds.clamp(card: CGRect(x: -25_000, y: -20_100, width: 640, height: 420))
        #expect(clamped == CGRect(x: -20_000, y: -20_000, width: 640, height: 420))
    }

    @Test func cardLargerThanTheBoardIsShrunkToIt() {
        let clamped = BoardBounds.clamp(card: CGRect(x: -30_000, y: 0, width: 50_000, height: 420))
        #expect(clamped == CGRect(x: -20_000, y: 0, width: 40_000, height: 420))
    }
}

@Suite("BoardCamera")
struct BoardCameraTests {
    /// Window y grows upwards, the flipped clip's downwards; a drag moves the board with the pointer.
    @Test func panMovesTheOriginAgainstThePointerInBoardPoints() {
        let origin = BoardCamera.pannedOrigin(CGPoint(x: 1000, y: 1000), windowDelta: CGVector(dx: 100, dy: 50), magnification: 0.5)
        #expect(origin == CGPoint(x: 800, y: 1100))
    }

    @Test func panAtTenPercentMovesTenTimesTheScreenDistance() {
        let origin = BoardCamera.pannedOrigin(.zero, windowDelta: CGVector(dx: -1400, dy: 0), magnification: 0.1)
        #expect(abs(origin.x - 14_000) < 0.001)
        #expect(origin.y == 0)
    }

    @Test func clearRectRemovesChromeScaledByZoom() {
        let visible = CGRect(x: -500, y: -400, width: 1000, height: 800)
        let insets = ChromeInsets(top: 70, left: 60, bottom: 50, right: 10)
        #expect(BoardCamera.clearRect(visible: visible, insets: insets, zoom: 2)
                == CGRect(x: -470, y: -365, width: 1000 - 35, height: 800 - 60))
    }

    @Test func clearRectNeverGoesNegative() {
        let visible = CGRect(x: 0, y: 0, width: 50, height: 50)
        let rect = BoardCamera.clearRect(visible: visible, insets: ChromeInsets(top: 70, left: 60, bottom: 50, right: 10), zoom: 1)
        #expect(rect.width >= 0 && rect.height >= 0)
    }

    /// K3: every fitted card's title bar lands below the top bar and right of the rail.
    @Test func fitAllKeepsEveryCardClearOfTheChrome() throws {
        let cards = [CGRect(x: -400, y: -300, width: 640, height: 420),
                     CGRect(x: 300, y: -250, width: 640, height: 420),
                     CGRect(x: -100, y: 200, width: 640, height: 420)]
        let viewport = CGSize(width: 1100, height: 700)
        let insets = ChromeInsets(top: 70, left: 64, bottom: 56, right: 0)
        let fit = try #require(BoardCamera.fit(cards, viewport: viewport, insets: insets, minZoom: 0.1, maxZoom: 1.5))
        for card in cards {
            // Board → screen (flipped, origin top-left): screen = (board - center) * zoom + viewport / 2.
            let screenMinX = (card.minX - fit.center.x) * fit.zoom + viewport.width / 2
            let screenMinY = (card.minY - fit.center.y) * fit.zoom + viewport.height / 2
            let screenMaxX = (card.maxX - fit.center.x) * fit.zoom + viewport.width / 2
            let screenMaxY = (card.maxY - fit.center.y) * fit.zoom + viewport.height / 2
            #expect(screenMinY >= insets.top, "title bar under the top bar: \(screenMinY)")
            #expect(screenMinX >= insets.left, "card under the left rail: \(screenMinX)")
            #expect(screenMaxY <= viewport.height - insets.bottom)
            #expect(screenMaxX <= viewport.width - insets.right)
        }
    }

    @Test func fitWithoutInsetsCentresTheUnion() throws {
        let card = CGRect(x: 0, y: 0, width: 640, height: 420)
        let fit = try #require(BoardCamera.fit([card], viewport: CGSize(width: 1000, height: 800), insets: .zero, minZoom: 0.1, maxZoom: 1.5))
        #expect(fit.center == CGPoint(x: 320, y: 210))
        #expect(abs(fit.zoom - 1000 / 760) < 0.0001) // (640 + 2 × 60 margin) wide
    }

    @Test func fitClampsZoomAndHandlesNoCards() throws {
        #expect(BoardCamera.fit([], viewport: CGSize(width: 1000, height: 800), insets: .zero, minZoom: 0.1, maxZoom: 1.5) == nil)
        let tiny = try #require(BoardCamera.fit([CGRect(x: 0, y: 0, width: 10, height: 10)], viewport: CGSize(width: 1000, height: 800),
                                                insets: .zero, minZoom: 0.1, maxZoom: 1.5))
        #expect(tiny.zoom == 1.5)
    }
}

/// K3: a new card's title bar never sits under the top bar, the rail or the bottom row.
@Suite("CardPlacementClearOfChrome")
struct CardPlacementClearOfChromeTests {
    let size = CardGeometry.defaultSize

    func titleBarIsClear(_ rect: CGRect, of clear: CGRect) -> Bool {
        rect.minY >= clear.minY && rect.minY + CardGeometry.titleBarHeight <= clear.maxY
            && rect.minX >= clear.minX && rect.minX < clear.maxX
    }

    @Test func centresInTheClearAreaWhenFree() {
        let clear = CGRect(x: -400, y: -300, width: 1000, height: 700)
        let placed = CardGeometry.placement(for: size, around: .zero, avoiding: [], clear: clear)
        #expect(placed == CGRect(x: clear.midX - size.width / 2, y: clear.midY - size.height / 2, width: size.width, height: size.height))
    }

    /// Zoomed in: the card is taller than the clear area, so centring would push its title bar up
    /// under the top bar. It is pinned to the first board-grid line inside the clear area's top instead.
    @Test func cardTallerThanTheClearAreaKeepsItsTitleBarVisible() {
        let clear = CGRect(x: -200, y: -150, width: 400, height: 300)
        let placed = CardGeometry.placement(for: size, around: .zero, avoiding: [], clear: clear)
        #expect(placed.minY == -140) // -150 is between grid lines; -140 is the next one down
        #expect(placed.minX == clear.minX) // -200 is a grid line
    }

    /// The board is busy: the outward walk would take the first free slot above the centre, under
    /// the top bar. With the clear area given it never goes above or left of it.
    @Test func busyBoardNeverPlacesATitleBarUnderTheTopBar() {
        let clear = CGRect(x: -700, y: -400, width: 1400, height: 800)
        var existing: [CGRect] = []
        for _ in 0..<6 {
            let placed = CardGeometry.placement(for: size, around: .zero, avoiding: existing, clear: clear)
            #expect(placed.minY >= clear.minY, "title bar above the clear area: \(placed)")
            #expect(placed.minX >= clear.minX, "card under the rail: \(placed)")
            #expect(!existing.contains { $0.intersects(placed) })
            existing.append(placed)
        }
        // The first ones still fit fully in view.
        #expect(titleBarIsClear(existing[0], of: clear))
        #expect(titleBarIsClear(existing[1], of: clear))
    }

    @Test func withoutAClearAreaPlacementIsUnchanged() {
        let existing = [CGRect(x: -320, y: -210, width: 640, height: 420)]
        #expect(CardGeometry.placement(for: size, around: .zero, avoiding: existing, clear: nil)
                == CardGeometry.placement(for: size, around: .zero, avoiding: existing))
    }
}

/// board/F5: handles and the title-bar drag band keep a usable on-screen size when zoomed out.
@Suite("CardHitGeometry")
struct CardHitGeometryTests {
    @Test func atFullZoomTheVisualSizeIsUsed() {
        #expect(CardHitGeometry.handleHitRect(center: CGPoint(x: 0, y: 0), magnification: 1)
                == CGRect(x: -6, y: -6, width: 12, height: 12))
        #expect(CardHitGeometry.titleBandHeight(magnification: 1) == CardGeometry.titleBarHeight)
    }

    @Test func atTenPercentTheHitAreaKeepsItsOnScreenMinimum() {
        let rect = CardHitGeometry.handleHitRect(center: CGPoint(x: 640, y: 420), magnification: 0.1)
        #expect(abs(rect.width * 0.1 - CardHitGeometry.minimumHandleOnScreen) < 0.0001)
        #expect(abs(rect.midX - 640) < 0.0001 && abs(rect.midY - 420) < 0.0001)
        #expect(abs(CardHitGeometry.titleBandHeight(magnification: 0.1) * 0.1 - CardHitGeometry.minimumTitleBandOnScreen) < 0.0001)
    }

    @Test func atTwentyFivePercentTheBandGrowsOnlyAsNeeded() {
        // 30 pt × 0.25 = 7.5 pt on screen, under the minimum: the band grows to the minimum.
        #expect(CardHitGeometry.titleBandHeight(magnification: 0.25) * 0.25 >= CardHitGeometry.minimumTitleBandOnScreen - 0.0001)
        // At 200 % it stays the real title bar.
        #expect(CardHitGeometry.titleBandHeight(magnification: 2) == CardGeometry.titleBarHeight)
    }
}

/// Residual (a): at low zoom the widened handle and title-band slop must not steal clicks from the
/// card's real controls (title-bar buttons, resume toast, notice).
@Suite("CardHitPriority")
struct CardHitPriorityTests {
    let size = CardGeometry.defaultSize // 640 × 420
    var corners: [CGPoint] { [.zero, CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height)] }
    // CardTitleBar.layout at 640 pt: close, duplicate, restart from the right, 18 pt squares at y 6.
    let close = CGRect(x: 614, y: 6, width: 18, height: 18)
    let duplicate = CGRect(x: 592, y: 6, width: 18, height: 18)
    let restart = CGRect(x: 570, y: 6, width: 18, height: 18)
    let chevron = CGRect(x: 25, y: 10, width: 10, height: 10)
    // ConsoleCardView.layout: the resume toast is centred 10 pt under the title bar.
    let toast = CGRect(x: (640 - 284) / 2, y: 40, width: 284, height: 38)

    func target(_ point: CGPoint, zoom: CGFloat, controls: [CGRect]) -> CardHitGeometry.Target {
        CardHitGeometry.target(at: point, cardSize: size, magnification: zoom, handleCenters: corners, controls: controls)
    }

    @Test(arguments: [0.25, 0.1] as [CGFloat])
    func titleBarButtonsWinOverTheCornerHandle(zoom: CGFloat) {
        let controls = [chevron, restart, duplicate, close]
        #expect(target(CGPoint(x: close.midX, y: close.midY), zoom: zoom, controls: controls) == .control)
        #expect(target(CGPoint(x: duplicate.midX, y: duplicate.midY), zoom: zoom, controls: controls) == .control)
        #expect(target(CGPoint(x: chevron.midX, y: chevron.midY), zoom: zoom, controls: controls) == .control)
    }

    @Test(arguments: [0.25, 0.1] as [CGFloat])
    func toastWinsOverTheWidenedTitleBand(zoom: CGFloat) {
        let controls = [close, toast]
        #expect(target(CGPoint(x: 320, y: 45), zoom: zoom, controls: controls) == .control)
        // Without the toast the same point is the widened drag band.
        #expect(target(CGPoint(x: 320, y: 45), zoom: zoom, controls: [close]) == .titleBand)
    }

    @Test(arguments: [0.25, 0.1] as [CGFloat])
    func emptySlopStillHitsTheHandle(zoom: CGFloat) {
        let controls = [restart, duplicate, close, toast]
        // Outside the card, beside the top-right corner, and in the title bar right of Close.
        #expect(target(CGPoint(x: 650, y: -12), zoom: zoom, controls: controls) == .handle(1))
        #expect(target(CGPoint(x: 637, y: 16), zoom: zoom, controls: controls) == .handle(1))
        #expect(target(CGPoint(x: 8, y: size.height - 8), zoom: zoom, controls: controls) == .handle(2))
    }

    @Test func unselectedCardHasNoHandleSlop() {
        #expect(CardHitGeometry.target(at: CGPoint(x: 650, y: -12), cardSize: size, magnification: 0.25,
                                       handleCenters: [], controls: [close]) == .none)
    }

    @Test func atFullZoomTheBandIsOnlyTheTitleBar() {
        #expect(target(CGPoint(x: 320, y: 45), zoom: 1, controls: [close]) == .none)
        #expect(target(CGPoint(x: close.midX, y: close.midY), zoom: 1, controls: [close]) == .control)
    }
}

/// Residual (b): a card placed where its title bar is not in the clear area brings the camera to it.
@Suite("BoardCameraReveal")
struct BoardCameraRevealTests {
    let viewport = CGSize(width: 1400, height: 900)
    let insets = ChromeInsets(top: 100, left: 68, bottom: 56, right: 0)

    func clear(center: CGPoint, zoom: CGFloat) -> CGRect {
        let visible = CGRect(x: center.x - viewport.width / zoom / 2, y: center.y - viewport.height / zoom / 2,
                             width: viewport.width / zoom, height: viewport.height / zoom)
        return BoardCamera.clearRect(visible: visible, insets: insets, zoom: zoom)
    }

    /// The card in screen points after the camera moved to `center` at `zoom`.
    func onScreen(_ card: CGRect, center: CGPoint, zoom: CGFloat) -> CGRect {
        CGRect(x: (card.minX - center.x) * zoom + viewport.width / 2, y: (card.minY - center.y) * zoom + viewport.height / 2,
               width: card.width * zoom, height: card.height * zoom)
    }

    func expectFullyClear(_ screen: CGRect) {
        #expect(screen.minY >= insets.top - 0.001, "title bar under the top bar: \(screen)")
        #expect(screen.minX >= insets.left - 0.001, "card under the rail: \(screen)")
        #expect(screen.maxY <= viewport.height - insets.bottom + 0.001, "card under the bottom row: \(screen)")
        #expect(screen.maxX <= viewport.width - insets.right + 0.001, "card off the right edge: \(screen)")
    }

    @Test func aCardWhoseTitleBarIsClearLeavesTheCameraAlone() {
        let area = clear(center: .zero, zoom: 1)
        let card = CGRect(x: area.minX + 20, y: area.minY + 20, width: 640, height: 420)
        #expect(BoardCamera.reveal(card, clear: area, viewport: viewport, insets: insets, zoom: 1, minZoom: 0.1) == nil)
    }

    @Test func anOffScreenCardIsCentredInTheClearAreaAtTheSameZoomWhenItFits() throws {
        let area = clear(center: .zero, zoom: 1)
        let card = CGRect(x: area.maxX + 300, y: area.maxY + 200, width: 640, height: 420)
        let move = try #require(BoardCamera.reveal(card, clear: area, viewport: viewport, insets: insets, zoom: 1, minZoom: 0.1))
        #expect(move.zoom == 1)
        let screen = onScreen(card, center: move.center, zoom: move.zoom)
        expectFullyClear(screen)
        // Centred in the clear area (screen).
        #expect(abs(screen.midX - (insets.left + (viewport.width - insets.left - insets.right) / 2)) < 0.001)
        #expect(abs(screen.midY - (insets.top + (viewport.height - insets.top - insets.bottom) / 2)) < 0.001)
    }

    /// The by-effect case: 195 %, the view full of cards, ⌘N. The placement's fallback is off-screen;
    /// the camera then zooms out just enough to show the whole new card.
    @Test func atHighZoomWithAFullViewTheNewCardEndsUpFullyVisible() throws {
        let zoom: CGFloat = 1.95
        let area = clear(center: .zero, zoom: zoom)
        let size = CardGeometry.defaultSize
        var existing: [CGRect] = []
        var placed = CGRect.zero
        for _ in 0..<4 {
            placed = CardGeometry.placement(for: size, around: .zero, avoiding: existing, clear: area)
            existing.append(placed)
        }
        let titleBar = CGRect(x: placed.minX, y: placed.minY, width: placed.width, height: CardGeometry.titleBarHeight)
        #expect(!area.contains(titleBar), "precondition: the 4th card is placed off-screen")
        let move = try #require(BoardCamera.reveal(placed, clear: area, viewport: viewport, insets: insets, zoom: zoom, minZoom: 0.1))
        #expect(move.zoom <= zoom)
        expectFullyClear(onScreen(placed, center: move.center, zoom: move.zoom))
    }
}

/// board/F3: ⌘+ (⌘⇧= on a US layout, or an unshifted + key) zooms in like ⌘=.
@Suite("BoardShortcut")
struct BoardShortcutTests {
    @Test func commandPlusIsZoomIn() {
        #expect(BoardShortcut.isZoomIn(charactersIgnoringModifiers: "+", command: true, control: false, option: false))
    }

    @Test func otherChordsAreNot() {
        #expect(!BoardShortcut.isZoomIn(charactersIgnoringModifiers: "+", command: false, control: false, option: false)) // typing +
        #expect(!BoardShortcut.isZoomIn(charactersIgnoringModifiers: "=", command: true, control: false, option: false))  // the menu's own ⌘=
        #expect(!BoardShortcut.isZoomIn(charactersIgnoringModifiers: "+", command: true, control: true, option: false))
        #expect(!BoardShortcut.isZoomIn(charactersIgnoringModifiers: "+", command: true, control: false, option: true))
        #expect(!BoardShortcut.isZoomIn(charactersIgnoringModifiers: nil, command: true, control: false, option: false))
    }
}

/// Control + scroll zooms the board about the pointer.
@Suite("BoardWheelZoom")
struct BoardWheelZoomTests {
    @Test func wheelAwayZoomsInAndTowardsYouZoomsOut() {
        #expect(BoardCamera.wheelZoomFactor(deltaY: 1, precise: false, invertedFromDevice: false) > 1)
        #expect(BoardCamera.wheelZoomFactor(deltaY: -1, precise: false, invertedFromDevice: false) < 1)
    }

    @Test func naturalScrollingDoesNotFlipTheZoom() {
        // Natural scrolling reports the same wheel roll with the opposite sign and the inverted flag.
        let classic = BoardCamera.wheelZoomFactor(deltaY: 3, precise: false, invertedFromDevice: false)
        let natural = BoardCamera.wheelZoomFactor(deltaY: -3, precise: false, invertedFromDevice: true)
        #expect(classic == natural)
        #expect(BoardCamera.wheelZoomFactor(deltaY: 20, precise: true, invertedFromDevice: false)
                == BoardCamera.wheelZoomFactor(deltaY: -20, precise: true, invertedFromDevice: true))
    }

    @Test func oneNotchIsAboutTenPercentAndATrackpadPointAboutOne() {
        #expect(abs(BoardCamera.wheelZoomFactor(deltaY: 1, precise: false, invertedFromDevice: false) - 1.105) < 0.01)
        #expect(abs(BoardCamera.wheelZoomFactor(deltaY: 1, precise: true, invertedFromDevice: false) - 1.01) < 0.001)
    }

    @Test func oneEventNeverZoomsMoreThanTwice() {
        #expect(BoardCamera.wheelZoomFactor(deltaY: 500, precise: true, invertedFromDevice: false) == 2)
        #expect(BoardCamera.wheelZoomFactor(deltaY: -500, precise: false, invertedFromDevice: false) == 0.5)
    }

    @Test func noScrollNoZoom() {
        #expect(BoardCamera.wheelZoomFactor(deltaY: 0, precise: true, invertedFromDevice: true) == 1)
    }

    @Test func thePointUnderThePointerStaysPut() {
        let center = CGPoint(x: 100, y: -50), anchor = CGPoint(x: 400, y: 250)
        for (old, new) in [(1.0, 2.0), (1.0, 0.5), (0.3, 0.33), (4.0, 0.1)] as [(CGFloat, CGFloat)] {
            let moved = BoardCamera.zoomedCenter(center, anchor: anchor, from: old, to: new)
            // Screen offset of the anchor from the viewport centre, before and after.
            #expect(abs((anchor.x - center.x) * old - (anchor.x - moved.x) * new) < 0.0001)
            #expect(abs((anchor.y - center.y) * old - (anchor.y - moved.y) * new) < 0.0001)
        }
    }

    @Test func zoomingAboutTheCentreKeepsTheCentre() {
        let center = CGPoint(x: 100, y: -50)
        #expect(BoardCamera.zoomedCenter(center, anchor: center, from: 1, to: 3) == center)
    }
}
