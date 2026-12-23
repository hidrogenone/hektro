import Foundation
import Testing
@testable import HidroVibeKit

@Suite("PracticeCoach and TipBook")
struct PracticeCoachTests {
    let roles = PracticeRoles(claude: UUID(), codex: UUID(), zsh: UUID())

    @Test func moveAroundNeedsPanZoomAndFit() {
        var coach = PracticeCoach(roles: roles)
        #expect(coach.current == .moveAround)
        let handled1 = coach.handle(.panned)
        #expect(!handled1)
        let handled2 = coach.handle(.panned)
        #expect(!handled2)
        let handled3 = coach.handle(.zoomed)
        #expect(!handled3)
        #expect(coach.ticks == [.pan, .zoom])
        let handled4 = coach.handle(.fitAll)
        #expect(handled4)
        #expect(coach.current == .talk)
        #expect(coach.ticks.isEmpty)
    }

    @Test func talkNeedsReturnInTheClaudeConsole() {
        var coach = PracticeCoach(roles: roles)
        coach.skip()
        let handled5 = coach.handle(.submitted(roles.codex))
        #expect(!handled5)
        let handled6 = coach.handle(.submitted(roles.zsh))
        #expect(!handled6)
        let handled7 = coach.handle(.submitted(roles.claude))
        #expect(handled7)
        #expect(coach.current == .arrange)
    }

    @Test func arrangeNeedsAMoveAndAResize() {
        var coach = PracticeCoach(roles: roles)
        coach.skip(); coach.skip()
        let handled8 = coach.handle(.moved(roles.zsh))
        #expect(!handled8)
        let handled9 = coach.handle(.moved(roles.claude))
        #expect(!handled9)
        let handled10 = coach.handle(.resized(roles.codex))
        #expect(handled10)
        #expect(coach.current == .answer)
    }

    @Test func answerNeedsTheCodexRequestThenReady() {
        var coach = PracticeCoach(roles: roles)
        for _ in 0..<3 { coach.skip() }
        #expect(coach.current == .answer)
        let handled11 = coach.handle(.status(roles.codex, .ready))     // ready before any request is not an answer
        #expect(!handled11)
        let handled12 = coach.handle(.status(roles.claude, .needsYou))
        #expect(!handled12)
        let handled13 = coach.handle(.status(roles.codex, .needsYou))
        #expect(!handled13)
        let handled14 = coach.handle(.status(roles.codex, .working))
        #expect(!handled14)
        let handled15 = coach.handle(.status(roles.codex, .ready))
        #expect(handled15)
        #expect(coach.current == .spawn)
    }

    @Test func readyWithoutWorkingAfterTheRequestDoesNotAdvance() {
        var coach = PracticeCoach(roles: roles)
        for _ in 0..<3 { coach.skip() }
        _ = coach.handle(.status(roles.codex, .needsYou))
        let handled = coach.handle(.status(roles.codex, .ready))      // a denied request goes idle, not done
        #expect(!handled)
        #expect(coach.current == .answer)
    }

    @Test func denyThenAllowAdvancesOnlyAtTheEnd() {
        var coach = PracticeCoach(roles: roles)
        for _ in 0..<3 { coach.skip() }
        _ = coach.handle(.status(roles.codex, .needsYou))
        let a = coach.handle(.status(roles.codex, .ready))             // deny
        let b = coach.handle(.status(roles.codex, .needsYou))          // asked again
        let c = coach.handle(.status(roles.codex, .working))           // allow
        #expect(!a && !b && !c)
        #expect(coach.current == .answer)
        let d = coach.handle(.status(roles.codex, .ready))
        #expect(d)
        #expect(coach.current == .spawn)
    }

    @Test func spawnThenResumeFinishes() {
        var coach = PracticeCoach(roles: roles)
        for _ in 0..<4 { coach.skip() }
        let handled16 = coach.handle(.spawned(UUID(), .claude, cardsOnBoard: 4))
        #expect(handled16)
        #expect(coach.current == .resume)
        let handled17 = coach.handle(.resumeOffered(count: 2))
        #expect(!handled17)
        let handled18 = coach.handle(.resumedAll)
        #expect(handled18)
        #expect(coach.isFinished)
        let handled19 = coach.handle(.panned)
        #expect(!handled19)
    }

    @Test func signalsForAnotherExerciseDoNothing() {
        var coach = PracticeCoach(roles: roles)
        let handled20 = coach.handle(.submitted(roles.claude))
        #expect(!handled20)
        let handled21 = coach.handle(.resumedAll)
        #expect(!handled21)
        #expect(coach.current == .moveAround)
        #expect(coach.ticks.isEmpty)
    }

    @Test func skipRecordsAndAdvances() {
        var coach = PracticeCoach(roles: roles)
        coach.skip()
        #expect(coach.skipped == [.moveAround])
        for _ in 0..<5 { coach.skip() }
        #expect(coach.isFinished)
        coach.skip()
        #expect(coach.isFinished)
    }

    @Test func exercisesAreNumberedOneToSix() {
        #expect(PracticeExercise.allCases.map(\.number) == [1, 2, 3, 4, 5, 6])
        #expect(PracticeExercise.moveAround.ticks == [.pan, .zoom, .fit])
        #expect(PracticeExercise.arrange.ticks == [.move, .resize])
        #expect(PracticeExercise.answer.ticks.isEmpty)
    }

    // MARK: Tips

    let fresh = OnboardingState(welcomeDone: true)

    @Test func firstConsoleGetsTheFocusTipThenTheThirdCardTheFitTip() {
        let id = UUID()
        #expect(TipBook.tip(for: .spawned(id, .zsh, cardsOnBoard: 1), state: fresh) == .focusEsc)
        let afterFocus = TipBook.marking(.focusEsc, in: fresh)
        #expect(TipBook.tip(for: .spawned(id, .zsh, cardsOnBoard: 2), state: afterFocus) == nil)
        #expect(TipBook.tip(for: .spawned(id, .zsh, cardsOnBoard: 3), state: afterFocus) == .fitAll)
        let afterFit = TipBook.marking(.fitAll, in: afterFocus)
        #expect(TipBook.tip(for: .spawned(id, .zsh, cardsOnBoard: 5), state: afterFit) == nil)
    }

    @Test func needsYouAndResumeTips() {
        #expect(TipBook.tip(for: .status(UUID(), .needsYou), state: fresh) == .needsYou)
        #expect(TipBook.tip(for: .status(UUID(), .working), state: fresh) == nil)
        #expect(TipBook.tip(for: .resumeOffered(count: 2), state: fresh) == .resume)
        #expect(TipBook.tip(for: .resumeOffered(count: 0), state: fresh) == nil)
    }

    @Test func noTipsWhenOffOrAllShown() {
        var off = fresh
        off.tipsEnabled = false
        #expect(TipBook.tip(for: .status(UUID(), .needsYou), state: off) == nil)
        #expect(TipBook.tip(for: .status(UUID(), .needsYou), state: .existingUser) == nil)
    }

    @Test func markingIsIdempotent() {
        let once = TipBook.marking(.resume, in: fresh)
        #expect(TipBook.marking(.resume, in: once) == once)
        #expect(once.tipsShown == ["resume"])
    }
}
