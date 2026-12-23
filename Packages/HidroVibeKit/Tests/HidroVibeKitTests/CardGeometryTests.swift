import CoreGraphics
import Testing
@testable import HidroVibeKit

@Suite("CardGeometry")
struct CardGeometryTests {
    let frame = CGRect(x: 100, y: 100, width: 640, height: 420)

    @Test func bottomRightGrowsSize() {
        #expect(CardGeometry.resized(frame, handle: .bottomRight, by: CGVector(dx: 50, dy: 30))
                == CGRect(x: 100, y: 100, width: 690, height: 450))
    }

    @Test func topLeftKeepsBottomRightCornerFixed() {
        #expect(CardGeometry.resized(frame, handle: .topLeft, by: CGVector(dx: 40, dy: 20))
                == CGRect(x: 140, y: 120, width: 600, height: 400))
    }

    @Test func clampsToMinimumWithOppositeCornerFixed() {
        let shrunk = CardGeometry.resized(frame, handle: .topLeft, by: CGVector(dx: 1000, dy: 1000))
        #expect(shrunk.size == CardGeometry.minimumSize)
        #expect(shrunk.maxX == frame.maxX)
        #expect(shrunk.maxY == frame.maxY)
    }

    @Test func topRightAndBottomLeft() {
        #expect(CardGeometry.resized(frame, handle: .topRight, by: CGVector(dx: 10, dy: 10))
                == CGRect(x: 100, y: 110, width: 650, height: 410))
        #expect(CardGeometry.resized(frame, handle: .bottomLeft, by: CGVector(dx: 10, dy: 10))
                == CGRect(x: 110, y: 100, width: 630, height: 430))
    }

    @Test func placementCentresWhenFree() {
        let placed = CardGeometry.placement(for: CGSize(width: 600, height: 400), around: .zero, avoiding: [])
        #expect(placed == CGRect(x: -300, y: -200, width: 600, height: 400))
    }

    @Test func placementAvoidsOverlap() {
        let existing = [CGRect(x: -300, y: -200, width: 600, height: 400)]
        let placed = CardGeometry.placement(for: CGSize(width: 600, height: 400), around: .zero, avoiding: existing)
        #expect(!existing.contains { $0.intersects(placed) })
    }

    @Test func snappedOriginMovesOnlyTheOrigin() {
        #expect(CardGeometry.snappedOrigin(CGRect(x: 109, y: -31, width: 640, height: 420), grid: 20)
                == CGRect(x: 100, y: -40, width: 640, height: 420))
    }

    @Test func snappedPutsEveryEdgeOnTheGrid() {
        #expect(CardGeometry.snapped(CGRect(x: 109, y: 11, width: 333, height: 207), grid: 20)
                == CGRect(x: 100, y: 20, width: 340, height: 200))
    }

    @Test func snappedNeverGoesBelowTheMinimumSize() {
        let snapped = CardGeometry.snapped(CGRect(x: 10, y: 10, width: 320, height: 200), grid: 20)
        #expect(snapped.width >= CardGeometry.minimumSize.width)
        #expect(snapped.height >= CardGeometry.minimumSize.height)
        #expect(snapped.minX.truncatingRemainder(dividingBy: 20) == 0)
        #expect(snapped.maxY.truncatingRemainder(dividingBy: 20) == 0)
    }
}

@Suite("TypingFilter")
struct TypingFilterTests {
    @Test func printableKeysReturnAndBackspaceAreTyping() {
        #expect(TypingFilter.isTyping(characters: "a", command: false, control: false))
        #expect(TypingFilter.isTyping(characters: "ă", command: false, control: false))
        #expect(TypingFilter.isTyping(characters: "\r", command: false, control: false))
        #expect(TypingFilter.isTyping(characters: "\u{7F}", command: false, control: false))
    }

    // P3: keypad Enter (fn+Return) arrives as U+0003 and SwiftTerm sends it as Return, so it submits.
    @Test func keypadEnterIsTypingLikeReturn() {
        #expect(TypingFilter.isTyping(characters: "\u{3}", command: false, control: false))
        #expect(!TypingFilter.isTyping(characters: "\u{3}", command: true, control: false))   // ⌘ chord stays a shortcut
    }

    @Test func shortcutsEscapeAndNavigationAreNot() {
        #expect(!TypingFilter.isTyping(characters: "=", command: true, control: false))   // ⌘=
        #expect(!TypingFilter.isTyping(characters: "c", command: true, control: false))   // ⌘C
        #expect(!TypingFilter.isTyping(characters: "c", command: false, control: true))   // ⌃C
        #expect(!TypingFilter.isTyping(characters: "\u{1B}", command: false, control: false)) // Esc
        #expect(!TypingFilter.isTyping(characters: "\u{F700}", command: false, control: false)) // up arrow
        #expect(!TypingFilter.isTyping(characters: nil, command: false, control: false))
    }
}
