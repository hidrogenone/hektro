// Packages/HidroVibeKit/Tests/HidroVibeKitTests/LoopEngineTests.swift
import Foundation
import Testing
@testable import HidroVibeKit

@MainActor
final class FakeFleet {
    var now = Date(timeIntervalSince1970: 1_760_000_000)
    var members: [FleetMember] = []
    var active: UUID?
    var sent: [(UUID, String)] = []
    var outputs: [UUID: String] = [:]
    var lastSent: [UUID: Date] = [:]
    var verdicts: [GoalVerdict] = []
    var goalChecks = 0
    var saved: [LoopRecord] = []
    /// When set, `checkGoal` suspends until the test resumes it through `gates`.
    var suspendChecks = false
    var gates: [CheckedContinuation<GoalVerdict, Never>] = []

    func environment() -> LoopEngine.Environment {
        LoopEngine.Environment(
            now: { self.now },
            members: { self.members },
            activeWorkspaceId: { self.active },
            send: { id, text in self.sent.append((id, text)); self.lastSent[id] = self.now; return true },
            takeOutput: { id in defer { self.outputs[id] = nil }; return self.outputs[id] ?? "" },
            lastPromptSentAt: { self.lastSent[$0] },
            checkGoal: { _, _ in
                self.goalChecks += 1
                if self.suspendChecks { return await withCheckedContinuation { self.gates.append($0) } }
                return self.verdicts.isEmpty ? .notMet("no") : self.verdicts.removeFirst()
            },
            changed: { _, loop in self.saved.append(loop) })
    }
}

@MainActor
@Suite("Loop engine", .serialized)
struct LoopEngineTests {
    let ws = UUID(), other = UUID(), team = UUID()

    func member(_ name: String, _ agent: AgentKind = .claude, ws: UUID? = nil, team: UUID? = nil,
                state: ConsoleState = .ready) -> FleetMember {
        FleetMember(id: UUID(), name: name, agent: agent, workspaceId: ws ?? self.ws, teamId: team, state: state,
                    stateSince: Date(), isRunning: true, isPaused: false, resumePending: false)
    }

    func loop(_ trigger: LoopTrigger, target: LoopTarget = .allConsoles, stop: LoopStop = LoopStop(afterRuns: nil, afterMinutes: nil, goal: nil),
              keep: Bool = false) -> LoopRecord {
        LoopRecord(id: UUID(), name: "L", instruction: "do it", trigger: trigger, target: target, stop: stop,
                   keepRunningInOtherTabs: keep, enabled: false, runs: 0, startedAt: nil, lastRunAt: nil, lastResult: nil,
                   consecutiveCheckFailures: 0, createdAt: Date())
    }

    func setUp(_ fleet: FakeFleet, _ loops: [LoopRecord]) -> LoopEngine {
        fleet.active = ws
        let engine = LoopEngine(environment: fleet.environment())
        engine.load(loops, workspaceId: ws)
        for l in loops { #expect(engine.setEnabled(l.id, true) == nil) }
        return engine
    }

    func record(_ engine: LoopEngine, _ id: UUID) -> LoopRecord { engine.loops[ws]!.first { $0.id == id }! }

    @Test func scheduleFiresEveryIntervalToEligibleTargetsOnly() async {
        let fleet = FakeFleet()
        let ada = member("Ada"), maya = member("Maya", state: .working), shell = member("Ren", .zsh)
        fleet.members = [ada, maya, shell]
        let l = loop(.schedule(minutes: 15))
        let engine = setUp(fleet, [l])
        fleet.now += 14 * 60; engine.tick()
        #expect(fleet.sent.isEmpty)
        fleet.now += 60; engine.tick()
        await engine.waitForChecks()
        #expect(fleet.sent.map(\.0) == [ada.id])
        #expect(record(engine, l.id).lastResult == "Run 1 · sent 1 · skipped 1 (Maya is working)")
        fleet.now += 15 * 60; engine.tick()
        #expect(record(engine, l.id).runs == 2)
    }

    @Test func sleepingThroughRoundsFiresOnce() {
        let fleet = FakeFleet()
        fleet.members = [member("Ada")]
        let l = loop(.schedule(minutes: 5))
        let engine = setUp(fleet, [l])
        fleet.now += 5 * 60; engine.tick()
        fleet.now += 55 * 60; engine.tick(); engine.tick()
        #expect(record(engine, l.id).runs == 2)
        fleet.now += 60; engine.tick()
        #expect(record(engine, l.id).runs == 2)
        fleet.now += 4 * 60; engine.tick()
        #expect(record(engine, l.id).runs == 3)
    }

    @Test func stopsAfterRunsAndAfterTime() {
        let fleet = FakeFleet()
        fleet.members = [member("Ada")]
        let byRuns = loop(.schedule(minutes: 5), stop: LoopStop(afterRuns: 2, afterMinutes: nil, goal: nil))
        let byTime = loop(.schedule(minutes: 5), stop: LoopStop(afterRuns: nil, afterMinutes: 12, goal: nil))
        let engine = setUp(fleet, [byRuns, byTime])
        for _ in 0..<3 { fleet.now += 5 * 60; engine.tick() }
        #expect(record(engine, byRuns.id).runs == 2)
        #expect(!record(engine, byRuns.id).enabled)
        #expect(record(engine, byRuns.id).lastResult == "Stopped after 2 runs")
        #expect(!record(engine, byTime.id).enabled)
        #expect(record(engine, byTime.id).lastResult == "Stopped: time limit reached")
    }

    @Test func goalMetStopsBeforeSendingAndFailuresSwitchOffAfterThree() async {
        let fleet = FakeFleet()
        fleet.members = [member("Ada")]
        let met = loop(.schedule(minutes: 5), stop: LoopStop(afterRuns: nil, afterMinutes: nil, goal: .commandPasses("true")))
        var engine = setUp(fleet, [met])
        fleet.verdicts = [.met("`true` passed")]
        fleet.now += 5 * 60; engine.tick(); await engine.waitForChecks()
        #expect(fleet.sent.isEmpty)
        #expect(record(engine, met.id).lastResult == "Stopped: goal reached — `true` passed")

        let flaky = loop(.schedule(minutes: 5), stop: LoopStop(afterRuns: nil, afterMinutes: nil, goal: .agentJudges("done?")))
        let fleet2 = FakeFleet()
        fleet2.members = [member("Ada")]
        engine = setUp(fleet2, [flaky])
        fleet2.verdicts = [.failed("claude is not logged in"), .failed("x"), .failed("y")]
        for _ in 0..<3 { fleet2.now += 5 * 60; engine.tick(); await engine.waitForChecks() }
        #expect(fleet2.sent.count == 2) // failure = not met: rounds 1 and 2 still sent
        #expect(!record(engine, flaky.id).enabled)
        #expect(record(engine, flaky.id).lastResult?.hasPrefix("Switched off: the goal check failed 3 times") == true)
    }

    @Test func agentFinishedSendsOnlyToThatConsole() async {
        let fleet = FakeFleet()
        let ada = member("Ada"), kai = member("Kai"), elsewhere = member("Mila", ws: other)
        fleet.members = [ada, kai, elsewhere]
        let l = loop(.agentFinished)
        let engine = setUp(fleet, [l])
        engine.consoleStateChanged(ada.id, from: .working, to: .ready)
        engine.consoleStateChanged(kai.id, from: .ready, to: .ready)
        engine.consoleStateChanged(elsewhere.id, from: .working, to: .ready)
        await engine.waitForChecks()
        #expect(fleet.sent.map(\.0) == [ada.id])
    }

    @Test func outputTriggerMatchesNewTextWithAnEchoGuard() async {
        let fleet = FakeFleet()
        let ada = member("Ada")
        fleet.members = [ada]
        let plain = loop(.outputContains(text: "FAILED", isRegex: false))
        let engine = setUp(fleet, [plain])
        fleet.outputs[ada.id] = "Build failed"   // case-insensitive match
        engine.tick(); await engine.waitForChecks()
        #expect(fleet.sent.count == 1)
        fleet.now += 30
        fleet.outputs[ada.id] = "FAILED again"   // within 60 s of our own send: ignored
        engine.tick(); await engine.waitForChecks()
        #expect(fleet.sent.count == 1)
        fleet.now += 31
        fleet.outputs[ada.id] = "FAILED again"
        engine.tick(); await engine.waitForChecks()
        #expect(fleet.sent.count == 2)

        let regex = loop(.outputContains(text: #"error: \w+"#, isRegex: true))
        let fleet2 = FakeFleet(); fleet2.members = [ada]
        let engine2 = setUp(fleet2, [regex])
        fleet2.outputs[ada.id] = "error: missing"
        engine2.tick(); await engine2.waitForChecks()
        #expect(fleet2.sent.count == 1)
    }

    @Test func aMissingTargetReportsNoTargetsAndKeepsRunning() {
        let fleet = FakeFleet()
        fleet.members = [member("Ada")]
        let l = loop(.schedule(minutes: 5), target: .consoles([UUID()]))
        let engine = setUp(fleet, [l])
        fleet.now += 5 * 60; engine.tick()
        #expect(fleet.sent.isEmpty)
        #expect(record(engine, l.id).lastResult == "Run 1 · no targets")
        #expect(record(engine, l.id).enabled)
    }

    @Test func otherTabsWaitAndCatchUpOnceUnlessKeptRunning() {
        let fleet = FakeFleet()
        fleet.members = [member("Ada")]
        let waits = loop(.schedule(minutes: 5)), keeps = loop(.schedule(minutes: 5), keep: true)
        let engine = setUp(fleet, [waits, keeps])
        fleet.active = other
        fleet.now += 11 * 60; engine.tick()
        #expect(record(engine, waits.id).runs == 0)
        #expect(record(engine, keeps.id).runs == 1)
        fleet.active = ws
        engine.tick(); engine.tick()
        #expect(record(engine, waits.id).runs == 1)
    }

    @Test func atMostTwentyEnabledPerWorkspace() {
        let fleet = FakeFleet()
        let loops = (0..<21).map { _ in loop(.schedule(minutes: 5)) }
        let engine = LoopEngine(environment: fleet.environment())
        engine.load(loops, workspaceId: ws)
        for l in loops.prefix(20) { #expect(engine.setEnabled(l.id, true) == nil) }
        #expect(engine.setEnabled(loops[20].id, true) == "Up to 20 loops can be on per board. Switch one off first.")
        #expect(engine.enabledCount(workspaceId: ws) == 20)
    }

    @Test func teamTargetsSkipTerminalsAndOtherTeams() {
        let a = member("Ada", team: team), b = member("Bex"), c = member("Cy", .zsh, team: team)
        let l = loop(.agentFinished, target: .team(team))
        #expect(LoopEngine.targets(l, workspaceId: ws, members: [a, b, c]).map(\.id) == [a.id])
    }

    @Test func describeAndRate() {
        let t = TeamRecord(id: team, name: "Backend", role: .backend, frame: BoardRect(x: 0, y: 0, w: 1, h: 1), createdAt: Date())
        let l = loop(.schedule(minutes: 15), target: .team(team), stop: LoopStop(afterRuns: 10, afterMinutes: nil, goal: .commandPasses("swift test")))
        #expect(LoopEngine.describe(l, teams: [t], consoleNames: [:]) == "Every 15 min · Backend · stops after 10 runs or when `swift test` succeeds")
        #expect(LoopEngine.promptsPerHour(l, targetCount: 3) == "≈ 12 prompts/hour across 3 consoles")
        #expect(LoopEngine.describe(loop(.agentFinished), teams: [], consoleNames: [:]) == "When an agent finishes · All consoles · runs until switched off")
    }

    @Test func templatesAreValidDrafts() {
        #expect(LoopTemplates.all.count == 7)
        for template in LoopTemplates.all {
            let draft = template.draft(now: Date())
            #expect(!draft.instruction.isEmpty)
            #expect(!draft.enabled)
            if case .schedule(let minutes) = draft.trigger { #expect(minutes >= LoopRecord.minimumMinutes) }
        }
    }

    func settle() async { for _ in 0..<10 { await Task.yield() } }

    // Fix round 1, item 1
    @Test func aLateCheckResultNeverTouchesANewerSession() async {
        let fleet = FakeFleet()
        fleet.members = [member("Ada")]
        let l = loop(.schedule(minutes: 5), stop: LoopStop(afterRuns: nil, afterMinutes: nil, goal: .commandPasses("true")))
        let engine = setUp(fleet, [l])
        fleet.suspendChecks = true
        fleet.now += 5 * 60; engine.tick(); await settle()           // check A in flight
        #expect(fleet.gates.count == 1)
        #expect(engine.setEnabled(l.id, false) == nil)
        #expect(engine.setEnabled(l.id, true) == nil)
        fleet.now += 5 * 60; engine.tick(); await settle()           // check B in flight
        #expect(fleet.gates.count == 2)
        fleet.gates[0].resume(returning: .met("old"))                 // A returns late
        await settle()
        #expect(record(engine, l.id).enabled)
        fleet.gates[1].resume(returning: .notMet("b"))                // B's slot survived
        await engine.waitForChecks()
        #expect(fleet.sent.count == 1)
        #expect(record(engine, l.id).runs == 1)
    }

    // Fix round 1, item 2
    @Test func firesDuringACheckAreQueuedNotDropped() async {
        let fleet = FakeFleet()
        let ada = member("Ada"), kai = member("Kai")
        fleet.members = [ada, kai]
        let l = loop(.agentFinished, stop: LoopStop(afterRuns: nil, afterMinutes: nil, goal: .commandPasses("true")))
        let engine = setUp(fleet, [l])
        fleet.suspendChecks = true
        engine.consoleStateChanged(ada.id, from: .working, to: .ready); await settle()
        engine.consoleStateChanged(kai.id, from: .working, to: .ready); await settle()
        #expect(fleet.gates.count == 1)
        fleet.gates[0].resume(returning: .notMet("no"))
        await engine.waitForChecks()
        #expect(Set(fleet.sent.map(\.0)) == [ada.id, kai.id])
        #expect(fleet.sent.count == 2)
    }

    // Fix round 1, item 3
    @Test func aFinishWhileHiddenIsDeliveredOnceWhenTheTabReturns() async {
        let fleet = FakeFleet()
        let ada = member("Ada")
        fleet.members = [ada]
        let l = loop(.agentFinished)
        let engine = setUp(fleet, [l])
        fleet.active = other
        engine.consoleStateChanged(ada.id, from: .working, to: .ready)
        engine.tick()
        #expect(fleet.sent.isEmpty)
        fleet.active = ws
        engine.tick(); engine.tick(); await engine.waitForChecks()
        #expect(fleet.sent.map(\.0) == [ada.id])
    }

    // Fix round 1, item 4
    @Test func editorUpsertKeepsRuntimeStateAndCannotSwitchOn() {
        let fleet = FakeFleet()
        fleet.members = [member("Ada")]
        let l = loop(.schedule(minutes: 5), stop: LoopStop(afterRuns: 1, afterMinutes: nil, goal: nil))
        let engine = setUp(fleet, [l])
        let stale = record(engine, l.id)                  // enabled copy taken before the loop stopped
        fleet.now += 5 * 60; engine.tick()
        #expect(!record(engine, l.id).enabled)
        var edited = stale
        edited.name = "Renamed"
        engine.upsert(edited, workspaceId: ws)
        let after = record(engine, l.id)
        #expect(after.name == "Renamed")
        #expect(!after.enabled)
        #expect(after.runs == 1)
        var fresh = loop(.schedule(minutes: 5))
        fresh.enabled = true
        engine.upsert(fresh, workspaceId: ws)
        #expect(!record(engine, fresh.id).enabled)
        #expect(engine.enabledCount(workspaceId: ws) == 0)
    }

    // Fix round 1, item 5
    @Test func outputOnABusyConsoleIsHeldUntilItCanTakeThePrompt() async {
        let fleet = FakeFleet()
        let ada = member("Ada", state: .working)
        fleet.members = [ada]
        let l = loop(.outputContains(text: "FAILED", isRegex: false))
        let engine = setUp(fleet, [l])
        fleet.outputs[ada.id] = "FAILED"
        engine.tick(); await engine.waitForChecks()
        #expect(fleet.sent.isEmpty)
        #expect(record(engine, l.id).runs == 0)
        fleet.members = [member("Ada", state: .ready)]
        fleet.members[0] = FleetMember(id: ada.id, name: "Ada", agent: .claude, workspaceId: ws, teamId: nil, state: .ready,
                                       stateSince: Date(), isRunning: true, isPaused: false, resumePending: false)
        engine.tick(); engine.tick(); await engine.waitForChecks()
        #expect(fleet.sent.map(\.0) == [ada.id])
        #expect(record(engine, l.id).runs == 1)
    }

    // Fix round 1, item 6
    @Test func aFailedCheckStaysVisibleInTheResult() async {
        let fleet = FakeFleet()
        fleet.members = [member("Ada")]
        let l = loop(.schedule(minutes: 5), stop: LoopStop(afterRuns: nil, afterMinutes: nil, goal: .agentJudges("done?")))
        let engine = setUp(fleet, [l])
        fleet.verdicts = [.failed("claude is not logged in")]
        fleet.now += 5 * 60; engine.tick(); await engine.waitForChecks()
        #expect(record(engine, l.id).lastResult == "Run 1 · sent 1 · goal check failed: claude is not logged in")
    }

    func ready(_ m: FleetMember) -> FleetMember {
        FleetMember(id: m.id, name: m.name, agent: m.agent, workspaceId: m.workspaceId, teamId: m.teamId, state: .ready,
                    stateSince: Date(), isRunning: true, isPaused: false, resumePending: false)
    }

    // Fix round 2, item 1
    @Test func aFireQueuedDuringAFinishTriggeredCheckIsDelivered() async {
        let fleet = FakeFleet()
        let ada = member("Ada", state: .working)
        fleet.members = [ada]
        let l = loop(.outputContains(text: "FAILED", isRegex: false), stop: LoopStop(afterRuns: nil, afterMinutes: nil, goal: .commandPasses("true")))
        let engine = setUp(fleet, [l])
        fleet.outputs[ada.id] = "FAILED"
        engine.tick()                                   // held: Ada is working
        fleet.members = [ready(ada)]
        fleet.suspendChecks = true
        engine.consoleStateChanged(ada.id, from: .working, to: .ready); await settle()
        engine.tick(); await settle()                    // held match queued behind the running check
        #expect(fleet.gates.count == 1)
        fleet.gates[0].resume(returning: .notMet("no"))
        await engine.waitForChecks()
        #expect(fleet.sent.map(\.0) == [ada.id])
    }

    // Fix round 2, item 2
    @Test func finishTriggeredCheckFailuresCountAndSwitchOff() async {
        let fleet = FakeFleet()
        let ada = member("Ada")
        fleet.members = [ada]
        let l = loop(.schedule(minutes: 60), stop: LoopStop(afterRuns: nil, afterMinutes: nil, goal: .agentJudges("done?")))
        let engine = setUp(fleet, [l])
        fleet.verdicts = [.failed("a"), .failed("b")]
        for _ in 0..<2 { engine.consoleStateChanged(ada.id, from: .working, to: .ready); await engine.waitForChecks() }
        #expect(record(engine, l.id).enabled)
        #expect(record(engine, l.id).lastResult == "Goal check failed: b")
        fleet.verdicts = [.failed("c")]
        engine.consoleStateChanged(ada.id, from: .working, to: .ready); await engine.waitForChecks()
        #expect(!record(engine, l.id).enabled)
        #expect(record(engine, l.id).lastResult?.hasPrefix("Switched off: the goal check failed 3 times") == true)
        #expect(fleet.sent.isEmpty)
    }

    // Fix round 2, item 3
    @Test func aDeferredFinishForAClosedConsoleRecordsNoRun() async {
        let fleet = FakeFleet()
        let ada = member("Ada")
        fleet.members = [ada]
        let l = loop(.agentFinished)
        let engine = setUp(fleet, [l])
        fleet.active = other
        engine.consoleStateChanged(ada.id, from: .working, to: .ready)
        fleet.members = []                               // console closed meanwhile
        fleet.active = ws
        engine.tick(); await engine.waitForChecks()
        #expect(record(engine, l.id).runs == 0)
        #expect(fleet.sent.isEmpty)
    }

    // Final review F1: a finish deferred while hidden is spent by a later finish in view.
    @Test func aDeferredFinishIsNotSentAgainAfterAFinishInView() async {
        let fleet = FakeFleet()
        let ada = member("Ada")
        fleet.members = [ada]
        let l = loop(.agentFinished)
        let engine = setUp(fleet, [l])
        fleet.active = other
        engine.consoleStateChanged(ada.id, from: .working, to: .ready)   // hidden: deferred
        fleet.active = ws
        var working = ada
        working.state = .working
        fleet.members = [working]
        engine.tick()                                                    // shown while busy: still deferred
        #expect(fleet.sent.isEmpty)
        fleet.members = [ready(ada)]
        engine.consoleStateChanged(ada.id, from: .working, to: .ready)   // finishes in view: sent now
        #expect(fleet.sent.map(\.0) == [ada.id])
        engine.tick(); engine.tick(); await engine.waitForChecks()
        #expect(fleet.sent.map(\.0) == [ada.id])
        #expect(record(engine, l.id).runs == 1)
    }

    // Sub-project 2, D2: an answer to the loop's own prompt is a finish too. Without a gap the loop
    // fed itself (60 runs in about 4 minutes on two real Claude consoles).
    @Test func aFinishInsideTheEchoGuardIsDeferredAndSentOnceWhenItExpires() async {
        let fleet = FakeFleet()
        let ada = member("Ada"), kai = member("Kai")
        fleet.members = [ada, kai]
        let l = loop(.agentFinished)
        let engine = setUp(fleet, [l])
        engine.consoleStateChanged(ada.id, from: .working, to: .ready)      // t0: sent at once
        await engine.waitForChecks()
        #expect(fleet.sent.map(\.0) == [ada.id])
        fleet.now += 10
        engine.consoleStateChanged(ada.id, from: .working, to: .ready)      // t0+10: inside Ada's guard
        engine.consoleStateChanged(kai.id, from: .working, to: .ready)      // Kai has its own guard: sent
        await engine.waitForChecks()
        #expect(fleet.sent.map(\.0) == [ada.id, kai.id])
        fleet.now += 20
        engine.consoleStateChanged(ada.id, from: .working, to: .ready)      // t0+30: still one deferred
        engine.tick()
        fleet.now += 29; engine.tick()                                       // t0+59: nothing before the guard
        await engine.waitForChecks()
        #expect(fleet.sent.map(\.0) == [ada.id, kai.id])
        fleet.now += 1; engine.tick()                                        // t0+60: the deferred finish, once
        await engine.waitForChecks()
        #expect(fleet.sent.map(\.0) == [ada.id, kai.id, ada.id])
        fleet.now += 5; engine.tick(); engine.tick()
        fleet.now += 60; engine.tick()
        await engine.waitForChecks()
        #expect(fleet.sent.count == 3)
        #expect(record(engine, l.id).runs == 3)
    }

    @Test func aDeferredFinishStillRunsTheGoalCheckBeforeItIsSent() async {
        let fleet = FakeFleet()
        let ada = member("Ada")
        fleet.members = [ada]
        let l = loop(.agentFinished, stop: LoopStop(afterRuns: nil, afterMinutes: nil, goal: .commandPasses("test -f done")))
        let engine = setUp(fleet, [l])
        fleet.verdicts = [.notMet("no"), .notMet("no"), .met("`test -f done` succeeded")]
        engine.consoleStateChanged(ada.id, from: .working, to: .ready); await engine.waitForChecks()
        #expect(fleet.goalChecks == 1)
        #expect(fleet.sent.count == 1)
        fleet.now += 10
        engine.consoleStateChanged(ada.id, from: .working, to: .ready); await engine.waitForChecks()
        #expect(fleet.goalChecks == 1)                                       // deferred: no check, no send yet
        #expect(fleet.sent.count == 1)
        fleet.now += 50; engine.tick(); await engine.waitForChecks()        // guard over: check, then send
        #expect(fleet.goalChecks == 2)
        #expect(fleet.sent.count == 2)
        fleet.now += 10
        engine.consoleStateChanged(ada.id, from: .working, to: .ready); await engine.waitForChecks()
        fleet.now += 50; engine.tick(); await engine.waitForChecks()        // the check says met: nothing sent
        #expect(fleet.goalChecks == 3)
        #expect(fleet.sent.count == 2)
        #expect(!record(engine, l.id).enabled)
        #expect(record(engine, l.id).lastResult == "Stopped: goal reached — `test -f done` succeeded")
    }

    @Test func agentFinishedRateIsCappedPerConsole() {
        #expect(LoopEngine.promptsPerHour(loop(.agentFinished), targetCount: 4) == "≤ 60 prompts/hour per console")
        #expect(LoopEngine.promptsPerHour(loop(.outputContains(text: "x", isRegex: false)), targetCount: 2)
                == "Sends when it happens, across 2 consoles")
    }

    // Fix round 2, item 4
    @Test func changingTheTriggerDropsMatchesHeldUnderTheOldOne() async {
        let fleet = FakeFleet()
        let ada = member("Ada", state: .working)
        fleet.members = [ada]
        let l = loop(.outputContains(text: "FAILED", isRegex: false))
        let engine = setUp(fleet, [l])
        fleet.outputs[ada.id] = "FAILED"
        engine.tick()                                    // held under the old text
        var edited = record(engine, l.id)
        edited.trigger = .outputContains(text: "PANIC", isRegex: false)
        engine.upsert(edited, workspaceId: ws)
        fleet.members = [ready(ada)]
        engine.tick(); engine.tick(); await engine.waitForChecks()
        #expect(fleet.sent.isEmpty)
        #expect(record(engine, l.id).runs == 0)
    }
}
