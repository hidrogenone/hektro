// Packages/HidroVibeKit/Tests/HidroVibeKitTests/SendTests.swift
import Darwin
import Foundation
import Testing
@testable import HidroVibeKit

@MainActor
@Suite("Sending, pause and eligibility", .serialized)
struct SendTests {
    let helpers = ConsoleControllerTests()

    @Test func pasteBytesWrapTextAndNormaliseNewlines() {
        let bytes = PromptSender.pasteBytes("line one\r\nline two\rthree")
        #expect(Array(bytes.prefix(6)) == Array("\u{1b}[200~".utf8))
        #expect(Array(bytes.suffix(6)) == Array("\u{1b}[201~".utf8))
        let body = String(decoding: bytes.dropFirst(6).dropLast(6), as: UTF8.self)
        #expect(body == "line one\nline two\nthree")
        #expect(!bytes.contains(0x0D))
    }

    // a pasted end marker or ESC must not end the paste early.
    @Test func pasteBytesDropEscapesAndControlCharacters() {
        let bytes = PromptSender.pasteBytes("a\u{1b}[201~b\u{07}c\td")
        let body = String(decoding: bytes.dropFirst(6).dropLast(6), as: UTF8.self)
        #expect(body == "a[201~bc\td")
        #expect(bytes.filter { $0 == 0x1B }.count == 2) // only our own two markers
    }

    @Test func sendPromptPastesThenPressesEnterOnce() async throws {
        let (controller, spawner, _) = try helpers.make(helpers.record(.claude))
        controller.start(.fresh)
        #expect(controller.sendPrompt("fix it\nplease", submit: true, submitDelay: .milliseconds(10)))
        try await eventuallyMain { spawner.ptys[0].written.count == 2 }
        #expect(spawner.ptys[0].written[0] == PromptSender.pasteBytes("fix it\nplease"))
        #expect(spawner.ptys[0].written[1] == [0x0D])
        #expect(controller.lastPromptSentAt != nil)
        controller.stop()
    }

    @Test func sendPromptWithoutSubmitNeverPressesEnter() async throws {
        let (controller, spawner, _) = try helpers.make(helpers.record(.claude))
        controller.start(.fresh)
        controller.sendPrompt("brief", submit: false, submitDelay: .milliseconds(5))
        try await Task.sleep(for: .milliseconds(60))
        #expect(spawner.ptys[0].written == [PromptSender.pasteBytes("brief")])
        controller.stop()
    }

    @Test func enterIsNotSentIfTheConsoleRestartedMeanwhile() async throws {
        let (controller, spawner, _) = try helpers.make(helpers.record(.claude))
        controller.start(.fresh)
        controller.sendPrompt("x", submit: true, submitDelay: .milliseconds(30))
        controller.start(.fresh) // new generation
        try await Task.sleep(for: .milliseconds(80))
        #expect(!spawner.ptys[1].written.contains([0x0D]))
        #expect(!spawner.ptys[0].written.contains([0x0D]))
        controller.stop()
    }

    @Test func sendPromptFailsWithoutAProcess() throws {
        let (controller, _, _) = try helpers.make(helpers.record(.claude))
        #expect(!controller.sendPrompt("x", submit: true))
    }

    @Test func pauseAndUnpauseSignalTheProcessGroup() throws {
        let (controller, spawner, _) = try helpers.make(helpers.record(.claude))
        controller.start(.fresh)
        controller.pause()
        #expect(controller.isPaused)
        controller.pause() // twice: one SIGSTOP
        controller.unpause()
        #expect(!controller.isPaused)
        #expect(spawner.ptys[0].signals == [SIGSTOP, SIGCONT])
        controller.stop()
    }

    @Test func stoppingAPausedConsoleContinuesItFirst() throws {
        let (controller, spawner, _) = try helpers.make(helpers.record(.claude))
        controller.start(.fresh)
        controller.pause()
        controller.stop()
        #expect(spawner.ptys[0].signals == [SIGSTOP, SIGCONT])
        #expect(spawner.ptys[0].terminated)
        #expect(!controller.isPaused)
    }

    @Test func setTeamChangesTheRecordAndNotifies() throws {
        let (controller, _, _) = try helpers.make(helpers.record(.claude))
        var changes = 0
        controller.onChange = { _ in changes += 1 }
        let team = UUID()
        controller.setTeam(team)
        #expect(controller.record.teamId == team)
        controller.setTeam(team) // no change, no notify
        #expect(changes == 1)
    }

    @Test func stateChangedAtMovesOnlyWhenTheStateChanges() throws {
        let (controller, _, _) = try helpers.make(helpers.record(.claude))
        controller.start(.fresh)
        let first = controller.stateChangedAt
        controller.receiveHook(HookEvent(name: "UserPromptSubmit", sessionId: nil))
        #expect(controller.status.state == .working)
        #expect(controller.stateChangedAt >= first)
        let second = controller.stateChangedAt
        controller.receiveHook(HookEvent(name: "UserPromptSubmit", sessionId: nil))
        #expect(controller.stateChangedAt == second)
        controller.stop()
    }

    @Test func outputWatcherStripsAnsiAndHandsOutNewTextOnce() {
        let watcher = OutputWatcher()
        watcher.feed(Array("\u{1b}[31mBuild FAILED\u{1b}[0m\r\n\u{1b}]0;title\u{07}next".utf8)[...])
        #expect(watcher.take() == "Build FAILED\n\nnext")
        #expect(watcher.take() == "")
        watcher.feed(Array(repeating: UInt8(ascii: "a"), count: OutputWatcher.capacity + 100)[...])
        #expect(watcher.take().count == OutputWatcher.capacity)
    }

    @Test(arguments: [
        (AgentKind.zsh, true, false, ConsoleState.ready, false, false, SendEligibility.terminal),
        (.claude, false, false, .ready, false, false, .notRunning),
        (.claude, true, true, .ready, false, false, .paused),
        (.claude, true, false, .ready, true, false, .resumePending),
        (.claude, true, false, .ready, false, true, .draftPending),
        (.claude, true, false, .working, false, true, .draftPending),
        (.claude, true, false, .working, false, false, .busy(.working)),
        (.codex, true, false, .needsYou, false, false, .busy(.needsYou)),
        (.codex, true, false, .ready, false, false, .eligible),
    ])
    func eligibility(agent: AgentKind, running: Bool, paused: Bool, state: ConsoleState, resume: Bool, draft: Bool,
                     expected: SendEligibility) {
        #expect(SendEligibility.check(agent: agent, isRunning: running, isPaused: paused, state: state, resumePending: resume,
                                      hasUnsentDraft: draft) == expected)
    }

    @Test func eligibilityReasonsReadAsSentences() {
        #expect(SendEligibility.busy(.working).reason == "is working")
        #expect(SendEligibility.busy(.needsYou).reason == "is waiting on you")
        #expect(SendEligibility.draftPending.reason == "has an unsent brief")
        #expect(SendEligibility.eligible.reason == nil)
    }

    // Final review F3: a brief typed and left unsent belongs to the user's Enter, not to a loop's or a broadcast's.
    @Test func anUnsentBriefIsADraftUntilTheUserPressesEnter() async throws {
        let (controller, spawner, _) = try helpers.make(helpers.record(.claude))
        controller.start(.fresh)
        #expect(!controller.hasUnsentDraft)
        controller.sendPrompt("   ", submit: false)                 // nothing typed: no draft
        #expect(!controller.hasUnsentDraft)
        controller.sendPrompt("brief", submit: false)
        #expect(controller.hasUnsentDraft)
        // Our own delayed Enter (an "@name … Send anyway") may not reach the composer: the draft stays.
        controller.sendPrompt("x", submit: true, submitDelay: .milliseconds(10))
        try await eventuallyMain { spawner.ptys[0].written.last == [0x0D] }
        #expect(controller.hasUnsentDraft)
        controller.userInput(Array("ok".utf8))                     // typing is not sending
        #expect(controller.hasUnsentDraft)
        controller.userInput([0x0D])                               // the user's Enter sends it
        #expect(!controller.hasUnsentDraft)
        controller.stop()
    }

    @Test func aRestartOrAnExitDropsTheDraft() async throws {
        let (controller, spawner, _) = try helpers.make(helpers.record(.codex))
        controller.start(.fresh)
        controller.sendPrompt("brief", submit: false)
        controller.start(.fresh)
        #expect(!controller.hasUnsentDraft)
        controller.sendPrompt("brief", submit: false)
        #expect(controller.hasUnsentDraft)
        spawner.ptys[1].finish(0)
        try await eventuallyMain { !controller.isRunning }
        #expect(!controller.hasUnsentDraft)
    }

    @Test func membersWithADraftAreSkippedAndSayWhy() {
        let ws = UUID()
        let ada = FleetMember(id: UUID(), name: "Ada", agent: .claude, workspaceId: ws, teamId: nil, state: .ready,
                              stateSince: Date(), isRunning: true, isPaused: false, resumePending: false, hasUnsentDraft: true)
        let kai = FleetMember(id: UUID(), name: "Kai", agent: .codex, workspaceId: ws, teamId: nil, state: .ready,
                              stateSince: Date(), isRunning: true, isPaused: false, resumePending: false)
        #expect(ada.eligibility == .draftPending)
        #expect(!kai.hasUnsentDraft)
        let plan = OrchestratorRouter.deliveryPlan(to: [ada, kai])
        #expect(plan.recipients.map(\.id) == [kai.id])
        #expect(plan.summary == "Sent to 1 of 2 — Ada has an unsent brief")
    }

    @Test func sendPromptRefusesShellsAndPausedConsoles() throws {
        let (shell, shellSpawner, _) = try helpers.make(helpers.record(.zsh))
        shell.start(.fresh)
        #expect(!shell.sendPrompt("ls", submit: true))
        #expect(shellSpawner.ptys[0].written.isEmpty)
        shell.stop()

        let (controller, spawner, _) = try helpers.make(helpers.record(.claude))
        controller.start(.fresh)
        controller.pause()
        #expect(!controller.sendPrompt("x", submit: false))
        #expect(spawner.ptys[0].written.isEmpty)
        controller.unpause()
        #expect(controller.sendPrompt("x", submit: false))
        #expect(spawner.ptys[0].written.count == 1)
        controller.stop()
    }

    @Test func receivedBytesCountsWithoutConsumingTheText() {
        let watcher = OutputWatcher()
        #expect(watcher.receivedBytes == 0)
        watcher.feed(Array("hello".utf8)[...])
        #expect(watcher.receivedBytes == 5)
        #expect(watcher.receivedBytes == 5)
        #expect(watcher.take() == "hello")
        watcher.feed(Array("!".utf8)[...])
        #expect(watcher.receivedBytes == 6)
    }

    @Test func outputWatcherStripsCharsetDesignatorsAndStringSequences() {
        let watcher = OutputWatcher()
        watcher.feed(Array("one\u{1b}(Btwo\u{1b}#8three".utf8)[...])
        #expect(watcher.take() == "onetwothree")
        watcher.feed(Array("\u{1b}Pq#0;2;0;0;0\u{1b}\\hi".utf8)[...])
        #expect(watcher.take() == "hi")
        watcher.feed(Array("a\u{1b}_payload\u{07}b".utf8)[...])
        #expect(watcher.take() == "ab")
    }

    @Test func outputWatcherCompletesSequencesAndCharactersSplitAcrossReads() {
        let watcher = OutputWatcher()
        watcher.feed(Array("ok \u{1b}[3".utf8)[...])
        watcher.feed(Array("1mFAILED".utf8)[...])
        #expect(watcher.take() == "ok FAILED")
        watcher.feed([0xC8][...])
        #expect(watcher.take() == "")
        watcher.feed([0x99][...])
        #expect(watcher.take() == "\u{219}")
    }

    @Test func outputWatcherDropsAnUnterminatedSequenceBeyondTheCap() {
        let watcher = OutputWatcher()
        watcher.feed((Array("\u{1b}]".utf8) + Array(repeating: UInt8(ascii: "x"), count: 5000))[...])
        #expect(watcher.carryCount <= 4096)
        watcher.feed(Array("after".utf8)[...])
        #expect(watcher.take().hasSuffix("after"))
        #expect(watcher.carryCount == 0)
    }
}
