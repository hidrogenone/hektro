import AppKit
import Testing
@testable import HidroVibeKit

/// Feeds a scroll sequence to the latch; `decisions` is what `decide` answers on each call.
private struct Driver {
    var latch = WheelGestureLatch<String>()
    var decisions: [String]
    var decideCalls = 0

    mutating func send(_ phase: NSEvent.Phase, momentum: NSEvent.Phase = []) -> String {
        var answers = decisions
        var calls = decideCalls
        let target = latch.target(phase: phase, momentumPhase: momentum) {
            calls += 1
            return answers.removeFirst()
        }
        decisions = answers
        decideCalls = calls
        return target
    }
}

@Suite("WheelGestureLatch")
struct WheelGestureLatchTests {
    @Test func wheelMouseDecidesEveryEvent() {
        var driver = Driver(decisions: ["board", "terminal", "board"])
        #expect(driver.send([]) == "board")
        #expect(driver.send([]) == "terminal")
        #expect(driver.send([]) == "board")
        #expect(driver.decideCalls == 3)
    }

    /// Card 7 focused, a flick starts over unfocused card 6: the board pans card 7 under the
    /// pointer, but the rest of the gesture and its momentum must keep panning the board.
    @Test func gestureKeepsItsFirstDecisionThroughMomentum() {
        var driver = Driver(decisions: ["board", "terminal", "terminal", "terminal", "terminal", "terminal"])
        #expect(driver.send(.began) == "board")
        #expect(driver.send(.changed) == "board")
        #expect(driver.send(.ended) == "board")
        #expect(driver.send([], momentum: .began) == "board")
        #expect(driver.send([], momentum: .changed) == "board")
        #expect(driver.send([], momentum: .ended) == "board")
        #expect(driver.decideCalls == 1)
    }

    @Test func mayBeginThenBeganDecidesOnce() {
        var driver = Driver(decisions: ["board", "terminal"])
        #expect(driver.send(.mayBegin) == "board")
        #expect(driver.send(.began) == "board")
        #expect(driver.send(.changed) == "board")
        #expect(driver.decideCalls == 1)
    }

    @Test func cancelledTouchLetsTheNextGestureDecide() {
        var driver = Driver(decisions: ["board", "terminal"])
        #expect(driver.send(.mayBegin) == "board")
        #expect(driver.send(.cancelled) == "board")
        #expect(driver.send(.began) == "terminal")
        #expect(driver.send(.changed) == "terminal")
        #expect(driver.decideCalls == 2)
    }

    @Test func nextGestureDecidesAgain() {
        var driver = Driver(decisions: ["board", "terminal"])
        #expect(driver.send(.began) == "board")
        #expect(driver.send(.ended) == "board")
        #expect(driver.send([], momentum: .ended) == "board")
        #expect(driver.send(.began) == "terminal")
        #expect(driver.send([], momentum: .changed) == "terminal")
        #expect(driver.decideCalls == 2)
    }

    @Test func momentumWithoutASeenStartDecidesAndLatches() {
        var driver = Driver(decisions: ["board", "terminal"])
        #expect(driver.send([], momentum: .changed) == "board")
        #expect(driver.send([], momentum: .changed) == "board")
        #expect(driver.decideCalls == 1)
    }

    @Test func resetDropsTheHeldDecision() {
        var driver = Driver(decisions: ["terminal", "board"])
        #expect(driver.latch.held == nil)
        #expect(driver.send(.began) == "terminal")
        #expect(driver.latch.held == "terminal")
        driver.latch.reset()
        #expect(driver.latch.held == nil)
        #expect(driver.send(.changed) == "board")
        #expect(driver.decideCalls == 2)
    }

    /// A gesture whose end never reached us (no `ended`): the next `began` is a new touch.
    @Test func beganWithoutEndedDecidesAgain() {
        var driver = Driver(decisions: ["board", "terminal"])
        #expect(driver.send(.began) == "board")
        #expect(driver.send(.changed) == "board")
        #expect(driver.send(.began) == "terminal")
        #expect(driver.send(.changed) == "terminal")
        #expect(driver.decideCalls == 2)
    }

    /// A touch latched on `mayBegin` whose `cancelled` went elsewhere: without a reset the next
    /// `began` would count as the same touch and inherit the stale decision.
    @Test func resetClearsAStaleMayBegin() {
        var driver = Driver(decisions: ["terminal", "board"])
        #expect(driver.send(.mayBegin) == "terminal")
        driver.latch.reset()
        #expect(driver.send(.began) == "board")
        #expect(driver.send(.changed) == "board")
        #expect(driver.decideCalls == 2)
    }
}
