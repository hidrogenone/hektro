import Foundation
import Testing
@testable import HidroVibeKit

/// Thread-safe Enter history of one console (newest last, capped at 16 like the real console model).
final class EnterClock: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Date] = []
    func press(_ date: Date = Date()) {
        lock.withLock {
            values.append(date)
            if values.count > 16 { values.removeFirst(values.count - 16) }
        }
    }
    var read: @Sendable () -> [Date] { { [self] in lock.withLock { values } } }
}

/// Collects tail events.
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [CodexLogEvent] = []
    var append: @Sendable (CodexLogEvent) -> Void { { [self] event in lock.withLock { events.append(event) } } }
    var all: [CodexLogEvent] { lock.withLock { events } }
    var boundId: String? {
        all.compactMap { if case .sessionMeta(let id, _) = $0 { return id } else { return nil } }.first
    }
}

@Suite("Codex rollout", .serialized)
struct CodexRolloutTests {
    func fixtureLines() throws -> [Data] {
        let url = try #require(Bundle.module.url(forResource: "codex-rollout-sample", withExtension: "jsonl", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map { Data($0.utf8) }
    }

    static func iso(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    /// Writes a rollout under sessions/YYYY/MM/DD like Codex does.
    @discardableResult
    func writeRollout(root: URL, id: String, cwd: String, source: String = #""cli""#, subagent: Bool = false,
                      taskStartedAt: Date? = nil, extraLines: [String] = []) throws -> URL {
        let day = root.appendingPathComponent("2026/10/12", isDirectory: true)
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        let file = day.appendingPathComponent("rollout-2026-10-12T18-00-00-\(id).jsonl")
        let realSource = subagent ? #"{"subagent":{"depth":1}}"# : source
        let sessionId = subagent ? "PARENT" : id
        var lines = [#"{"timestamp":"\#(Self.iso(Date()))","type":"session_meta","payload":{"id":"\#(id)","session_id":"\#(sessionId)","cwd":"\#(cwd)","source":\#(realSource)}}"#]
        if let taskStartedAt {
            lines.append(#"{"timestamp":"\#(Self.iso(taskStartedAt))","type":"event_msg","payload":{"type":"task_started"}}"#)
        }
        try (lines + extraLines).joined(separator: "\n").appending("\n").write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    func makeTail(_ root: URL, cwd: String = "/work", spawnedAt: Date = Date().addingTimeInterval(-1),
                  matcher: RolloutMatcher, clock: EnterClock, log: EventLog) -> CodexLogTail {
        CodexLogTail(sessionsRoot: root, mode: .discoverNew(cwd: cwd, spawnedAt: spawnedAt), matcher: matcher,
                     enterTimes: clock.read, pollInterval: 0.02, armWindow: 5, onEvent: log.append)
    }

    @Test func parsesMetaAndEvents() throws {
        let lines = try fixtureLines()
        #expect(CodexRollout.meta(fromLine: lines[0]) == CodexRolloutMeta(id: "01a11f24-6121-7f81-b979-232e6dbe02c0",
                                                                           cwd: "/Users/me/myproject", isSubagent: false, isCli: true))
        #expect(lines.compactMap(CodexRollout.event(fromLine:)) == [
            .sessionMeta(id: "01a11f24-6121-7f81-b979-232e6dbe02c0", cwd: "/Users/me/myproject"),
            .taskStarted, .progress, .taskComplete(lastMessage: "Done."), .turnAborted,
        ])
        #expect(CodexRollout.timestamp(fromLine: lines[1]) == Date(timeIntervalSince1970: 1_791_828_001))
    }

    @Test func toolCallLinesAreNotProgress() {
        for type in ["function_call", "custom_tool_call"] {
            #expect(CodexRollout.event(fromLine: Data(#"{"type":"response_item","payload":{"type":"\#(type)"}}"#.utf8)) == nil)
        }
        #expect(CodexRollout.event(fromLine: Data(#"{"type":"response_item","payload":{"type":"custom_tool_call_output"}}"#.utf8)) == .progress)
    }

    @Test func recognisesSubagentAndNonCliRollouts() {
        let sub = #"{"type":"session_meta","payload":{"id":"B","session_id":"A","cwd":"/p","source":{"subagent":{"depth":1}}}}"#
        let desktop = #"{"type":"session_meta","payload":{"id":"D","session_id":"D","cwd":"/p","source":"vscode","originator":"Codex Desktop"}}"#
        #expect(CodexRollout.meta(fromLine: Data(sub.utf8))?.isSubagent == true)
        #expect(CodexRollout.meta(fromLine: Data(desktop.utf8))?.isCli == false)
    }

    @Test func noDiscoveryBeforeEnterThenAdoption() async throws {
        let root = try makeTempDir(), clock = EnterClock(), log = EventLog()
        let tail = makeTail(root, matcher: RolloutMatcher(), clock: clock, log: log)
        tail.start()
        defer { tail.stop() }
        // The file exists before any Enter. Its task_started is stamped for the Enter below (S1: a lone
        // console binds only a turn its Enter started).
        let enter = Date().addingTimeInterval(0.3)
        try writeRollout(root: root, id: "MINE", cwd: "/work", taskStartedAt: enter.addingTimeInterval(0.1))
        try await Task.sleep(for: .milliseconds(300)) // longer than any old spawn-relative timeout
        #expect(!tail.isBound, "no Enter yet: the console has no claim on any file")
        clock.press(enter) // the Enter is recorded, but the tail is not armed until the prompt is submitted
        try await Task.sleep(for: .milliseconds(150))
        #expect(!tail.isBound, "an unarmed tail stays idle")
        tail.promptSubmitted()
        try await eventually { log.boundId == "MINE" }
        #expect(tail.isBound)
    }

    @Test func ignoresRolloutsOlderThanSpawn() async throws {
        let root = try makeTempDir(), clock = EnterClock(), log = EventLog()
        let now = Date()
        // Created 10 s ago: inside the Enter window below, but older than spawnedAt - 2 s,
        // so only the tail's spawn filter keeps it out (the matcher alone would accept it).
        // Its task_started fits the Enter, so the matcher alone would take it (S1 rule included).
        let stale = try writeRollout(root: root, id: "STALE", cwd: "/work", taskStartedAt: now.addingTimeInterval(-10.9))
        try FileManager.default.setAttributes([.creationDate: now.addingTimeInterval(-10)], ofItemAtPath: stale.path)
        clock.press(now.addingTimeInterval(-11))
        let tail = makeTail(root, spawnedAt: now, matcher: RolloutMatcher(), clock: clock, log: log)
        tail.start()
        defer { tail.stop() }
        tail.promptSubmitted(at: now)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!tail.isBound, "the stale file must not be adopted")
        let enter = Date()
        clock.press(enter)
        try writeRollout(root: root, id: "MINE", cwd: "/work", taskStartedAt: enter.addingTimeInterval(0.1))
        try await eventually { log.boundId != nil }
        #expect(log.boundId == "MINE")
    }

    @Test func ignoresDesktopAndSubagentRolloutsInTheSameFolder() async throws {
        let root = try makeTempDir(), clock = EnterClock(), log = EventLog()
        let tail = makeTail(root, matcher: RolloutMatcher(), clock: clock, log: log)
        tail.start()
        defer { tail.stop() }
        clock.press()
        tail.promptSubmitted()
        try writeRollout(root: root, id: "DESKTOP", cwd: "/work", source: #""vscode""#)
        try writeRollout(root: root, id: "SUB", cwd: "/work", subagent: true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(!tail.isBound)
        let enter = Date()
        clock.press(enter)
        try writeRollout(root: root, id: "MINE", cwd: "/work", taskStartedAt: enter.addingTimeInterval(0.1))
        try await eventually { log.boundId == "MINE" }
    }

    @Test func idleConsoleDoesNotAdoptAnotherConsolesRollout() async throws {
        let root = try makeTempDir(), matcher = RolloutMatcher()
        let clockA = EnterClock(), clockB = EnterClock(), logA = EventLog(), logB = EventLog()
        let a = makeTail(root, matcher: matcher, clock: clockA, log: logA)
        let b = makeTail(root, matcher: matcher, clock: clockB, log: logB)
        a.start(); b.start()
        defer { a.stop(); b.stop() }
        a.promptSubmitted() // armed, but A never pressed Enter (e.g. a slash command elsewhere)
        let enterB = Date()
        clockB.press(enterB)
        b.promptSubmitted(at: enterB)
        try writeRollout(root: root, id: "R", cwd: "/work", taskStartedAt: enterB.addingTimeInterval(0.1))
        try await eventually { logB.boundId == "R" }
        try await Task.sleep(for: .milliseconds(150))
        #expect(logA.boundId == nil)
    }

    // same folder, both consoles prompted; B pressed Enter first.
    @Test func twoConsolesSameCwdAreMatchedByEnterTime() async throws {
        for iteration in 0..<10 {
            let root = try makeTempDir("pair-\(iteration)-\(UUID().uuidString.prefix(4))"), matcher = RolloutMatcher()
            let clockA = EnterClock(), clockB = EnterClock(), logA = EventLog(), logB = EventLog()
            let t0 = Date()
            let a = makeTail(root, spawnedAt: t0.addingTimeInterval(-1), matcher: matcher, clock: clockA, log: logA)
            let b = makeTail(root, spawnedAt: t0.addingTimeInterval(-0.8), matcher: matcher, clock: clockB, log: logB)
            let tails = iteration.isMultiple(of: 2) ? [a, b] : [b, a] // vary start order
            tails.forEach { $0.start() }
            let enterB = t0, enterA = t0.addingTimeInterval(1.0)
            clockB.press(enterB); clockA.press(enterA)
            a.promptSubmitted(at: enterA); b.promptSubmitted(at: enterB)
            try writeRollout(root: root, id: "R1", cwd: "/work", taskStartedAt: enterB.addingTimeInterval(0.1))
            try writeRollout(root: root, id: "R2", cwd: "/work", taskStartedAt: enterA.addingTimeInterval(0.1))
            try await eventually { logA.boundId != nil && logB.boundId != nil }
            #expect(logB.boundId == "R1", "iteration \(iteration)")
            #expect(logA.boundId == "R2", "iteration \(iteration)")
            tails.forEach { $0.stop() }
        }
    }

    @Test func followExistingSkipsHistory() async throws {
        let root = try makeTempDir(), log = EventLog()
        let file = try writeRollout(root: root, id: "OLD", cwd: "/work",
                                    extraLines: [#"{"type":"event_msg","payload":{"type":"task_complete","last_agent_message":"old"}}"#])
        let tail = CodexLogTail(sessionsRoot: root, mode: .followExisting(sessionId: "OLD"), matcher: RolloutMatcher(),
                                pollInterval: 0.02, onEvent: log.append)
        tail.start()
        defer { tail.stop() }
        try await eventually { tail.isBound }
        let handle = try FileHandle(forWritingTo: file)
        handle.seekToEndOfFile()
        handle.write(Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"task_started\"}}\n".utf8))
        try handle.close()
        try await eventually { log.all.contains(.taskStarted) }
        #expect(!log.all.contains(.taskComplete(lastMessage: "old")))
    }

    // MARK: fix round 1

    @Test func secondEnterDoesNotStrandTheFile() async throws {
        let root = try makeTempDir(), clock = EnterClock(), log = EventLog()
        let now = Date()
        // Rollout created 5 s ago; the console pressed Enter at creation time and again 3 s later.
        // Only the first Enter is inside the file's window: a "latest Enter only" rule would strand it.
        let file = try writeRollout(root: root, id: "MINE", cwd: "/work", taskStartedAt: now.addingTimeInterval(-5))
        try FileManager.default.setAttributes([.creationDate: now.addingTimeInterval(-5)], ofItemAtPath: file.path)
        clock.press(now.addingTimeInterval(-5.2))
        clock.press(now.addingTimeInterval(-2.2))
        let tail = makeTail(root, spawnedAt: now.addingTimeInterval(-20), matcher: RolloutMatcher(), clock: clock, log: log)
        tail.start()
        defer { tail.stop() }
        tail.promptSubmitted(at: now.addingTimeInterval(-2.2))
        try await eventually { log.boundId == "MINE" }
    }

    @Test func assignmentIsSticky() {
        let matcher = RolloutMatcher()
        let idA = UUID(), idB = UUID(), clockA = EnterClock(), clockB = EnterClock()
        let created = Date(), started = created.addingTimeInterval(0.1), path = "/sessions/rollout-R.jsonl"
        matcher.register(idA, cwd: "/work", spawnedAt: created.addingTimeInterval(-5), enterTimes: clockA.read)
        matcher.register(idB, cwd: "/work", spawnedAt: created.addingTimeInterval(-4), enterTimes: clockB.read)
        clockB.press(created.addingTimeInterval(-0.2))
        #expect(matcher.owner(ofRolloutAt: path, cwd: "/work", createdAt: created, firstTaskStartedAt: started) == idB)
        // A presses Enter inside the +0.5 s slack of task_started: a fresh verdict would flip to A.
        clockA.press(created.addingTimeInterval(0.3))
        #expect(matcher.owner(ofRolloutAt: path, cwd: "/work", createdAt: created, firstTaskStartedAt: started) == idB)
        #expect(!matcher.bind(idA, path: path), "only the assigned console may bind")
        #expect(matcher.bind(idB, path: path))
        #expect(!matcher.bind(idB, path: path), "a path binds once")
    }

    @Test func bindNeedsAVerdictFirst() {
        let matcher = RolloutMatcher(), id = UUID(), clock = EnterClock()
        matcher.register(id, cwd: "/work", spawnedAt: Date(), enterTimes: clock.read)
        #expect(!matcher.bind(id, path: "/sessions/rollout-X.jsonl"))
    }

    @Test func noFallbackToSpawnOrder() async throws {
        // Matcher level: two consoles, both Enters later than the file's task_started + 0.5 s,
        // so the turn began before either Enter and the file is foreign to both.
        let matcher = RolloutMatcher()
        let idA = UUID(), idB = UUID(), clockA = EnterClock(), clockB = EnterClock()
        let created = Date(), path = "/sessions/rollout-F.jsonl"
        matcher.register(idA, cwd: "/work", spawnedAt: created.addingTimeInterval(-9), enterTimes: clockA.read)
        matcher.register(idB, cwd: "/work", spawnedAt: created.addingTimeInterval(-8), enterTimes: clockB.read)
        clockA.press(created.addingTimeInterval(-1.5))
        clockB.press(created.addingTimeInterval(-1.0))
        let foreignStart = created.addingTimeInterval(-10)
        #expect(matcher.owner(ofRolloutAt: path, cwd: "/work", createdAt: created, firstTaskStartedAt: foreignStart) == nil)
        #expect(matcher.owner(ofRolloutAt: path, cwd: "/work", createdAt: created, firstTaskStartedAt: nil) == nil)
        #expect(!matcher.bind(idA, path: path) && !matcher.bind(idB, path: path))

        // Tail level: the same situation on disk is never bound by either console.
        let root = try makeTempDir(), logA = EventLog(), logB = EventLog()
        let now = Date(), enterA = now.addingTimeInterval(-2), enterB = now.addingTimeInterval(-1)
        let shared = RolloutMatcher(), tailClockA = EnterClock(), tailClockB = EnterClock()
        let a = makeTail(root, spawnedAt: now.addingTimeInterval(-30), matcher: shared, clock: tailClockA, log: logA)
        let b = makeTail(root, spawnedAt: now.addingTimeInterval(-29), matcher: shared, clock: tailClockB, log: logB)
        a.start(); b.start()
        defer { a.stop(); b.stop() }
        tailClockA.press(enterA); tailClockB.press(enterB)
        a.promptSubmitted(at: enterA); b.promptSubmitted(at: enterB)
        try writeRollout(root: root, id: "FOREIGN", cwd: "/work", taskStartedAt: now.addingTimeInterval(-10))
        try await Task.sleep(for: .milliseconds(300))
        #expect(!a.isBound && !b.isBound)
        #expect(logA.boundId == nil && logB.boundId == nil)
    }

    // S1 (a): a lone console whose only Enter (a dialog, a slash command) came 12 s before another
    // session's task_started does not take that session's file.
    @Test func loneConsoleDoesNotTakeAForeignTurnStartedLater() {
        let matcher = RolloutMatcher(), id = UUID(), clock = EnterClock()
        let t0 = Date(), path = "/sessions/rollout-FOREIGN.jsonl"
        matcher.register(id, cwd: "/work", spawnedAt: t0.addingTimeInterval(-5), enterTimes: clock.read)
        clock.press(t0)
        let created = t0.addingTimeInterval(12)
        #expect(matcher.owner(ofRolloutAt: path, cwd: "/work", createdAt: created, firstTaskStartedAt: created) == nil)
        #expect(!matcher.bind(id, path: path))
        // Its own prompt later still binds its own file.
        clock.press(t0.addingTimeInterval(40))
        let own = "/sessions/rollout-OWN.jsonl", ownStart = t0.addingTimeInterval(40.1)
        #expect(matcher.owner(ofRolloutAt: own, cwd: "/work", createdAt: ownStart, firstTaskStartedAt: ownStart) == id)
        #expect(matcher.bind(id, path: own))
    }

    // S1 (b): the real prompt Enter 0.2 s before task_started binds.
    @Test func loneConsoleTakesTheTurnItsEnterStarted() {
        let matcher = RolloutMatcher(), id = UUID(), clock = EnterClock()
        let t0 = Date(), path = "/sessions/rollout-MINE.jsonl"
        matcher.register(id, cwd: "/work", spawnedAt: t0.addingTimeInterval(-5), enterTimes: clock.read)
        clock.press(t0.addingTimeInterval(-0.2))
        #expect(matcher.owner(ofRolloutAt: path, cwd: "/work", createdAt: t0, firstTaskStartedAt: t0) == id)
        #expect(matcher.bind(id, path: path))
    }

    // S1 (c): task_started not written yet → no verdict, the tail looks again; a later read decides.
    @Test func loneConsoleWaitsForTaskStarted() {
        let matcher = RolloutMatcher(), id = UUID(), clock = EnterClock()
        let t0 = Date(), path = "/sessions/rollout-SOON.jsonl"
        matcher.register(id, cwd: "/work", spawnedAt: t0.addingTimeInterval(-5), enterTimes: clock.read)
        clock.press(t0.addingTimeInterval(-0.1))
        #expect(matcher.needsTaskStart(ofRolloutAt: path, cwd: "/work", createdAt: t0), "a lone console needs the timestamp too")
        #expect(matcher.owner(ofRolloutAt: path, cwd: "/work", createdAt: t0, firstTaskStartedAt: nil) == nil)
        #expect(!matcher.bind(id, path: path))
        #expect(matcher.owner(ofRolloutAt: path, cwd: "/work", createdAt: t0, firstTaskStartedAt: t0.addingTimeInterval(0.2)) == id)
    }

    @Test func taskStartIsNeededOnceAnyConsoleIsEligible() {
        let matcher = RolloutMatcher()
        let idA = UUID(), idB = UUID(), clockA = EnterClock(), clockB = EnterClock()
        let created = Date(), path = "/sessions/rollout-C.jsonl"
        matcher.register(idA, cwd: "/work", spawnedAt: created.addingTimeInterval(-5), enterTimes: clockA.read)
        matcher.register(idB, cwd: "/work", spawnedAt: created.addingTimeInterval(-5), enterTimes: clockB.read)
        #expect(!matcher.needsTaskStart(ofRolloutAt: path, cwd: "/work", createdAt: created), "nobody pressed Enter")
        clockA.press(created.addingTimeInterval(-1))
        #expect(matcher.needsTaskStart(ofRolloutAt: path, cwd: "/work", createdAt: created), "one eligible console needs it too")
        clockB.press(created.addingTimeInterval(-1))
        #expect(matcher.needsTaskStart(ofRolloutAt: path, cwd: "/work", createdAt: created))
        #expect(!matcher.needsTaskStart(ofRolloutAt: path, cwd: "/elsewhere", createdAt: created))
    }

    @Test func isBoundAndStopAreSafeFromInsideOnEvent() async throws {
        let root = try makeTempDir(), log = EventLog()
        let file = try writeRollout(root: root, id: "OLD", cwd: "/work")
        let box = Box<CodexLogTail?>(nil), sawBound = Box<Bool?>(nil)
        let tail = CodexLogTail(sessionsRoot: root, mode: .followExisting(sessionId: "OLD"), matcher: RolloutMatcher(),
                                pollInterval: 0.02) { event in
            log.append(event)
            if event == .taskStarted {
                sawBound.value = box.value?.isBound // used to trap: queue.sync on the tail's own queue
                box.value?.stop()                   // same
            }
        }
        box.value = tail
        tail.start()
        try await eventually { tail.isBound }
        let handle = try FileHandle(forWritingTo: file)
        handle.seekToEndOfFile()
        // One write, three lines: stop() inside the first callback must hold back the other two.
        handle.write(Data("""
        {"type":"event_msg","payload":{"type":"task_started"}}
        {"type":"event_msg","payload":{"type":"task_complete","last_agent_message":"late"}}
        {"type":"response_item","payload":{"type":"function_call_output"}}

        """.utf8))
        try handle.close()
        try await eventually { log.all.contains(.taskStarted) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(sawBound.value == true)
        #expect(log.all == [.taskStarted], "nothing is delivered after stop() returned")
        #expect(tail.isBound, "isBound keeps answering after stop")
    }

    @Test func noEventsAreDeliveredAfterStopReturns() async throws {
        let root = try makeTempDir(), log = EventLog()
        let file = try writeRollout(root: root, id: "OLD", cwd: "/work")
        let tail = CodexLogTail(sessionsRoot: root, mode: .followExisting(sessionId: "OLD"), matcher: RolloutMatcher(),
                                pollInterval: 0.005, onEvent: log.append)
        tail.start()
        try await eventually { tail.isBound }
        let writer = Task.detached {
            guard let handle = try? FileHandle(forWritingTo: file) else { return }
            handle.seekToEndOfFile()
            for _ in 0..<400 where !Task.isCancelled {
                handle.write(Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"task_started\"}}\n".utf8))
                try? await Task.sleep(for: .milliseconds(2))
            }
            try? handle.close()
        }
        try await eventually { log.all.count >= 5 }
        tail.stop()
        let atStop = log.all.count
        try await Task.sleep(for: .milliseconds(300))
        writer.cancel()
        await writer.value
        #expect(log.all.count == atStop, "events arrived after stop() had returned")
    }

    @Test func firstLineAndTaskStartAreReadFromTheHeadOnly() throws {
        let dir = try makeTempDir()
        let meta = #"{"type":"session_meta","payload":{"id":"BIG","session_id":"BIG","cwd":"/work","source":"cli","base_instructions":""#
            + String(repeating: "x", count: 100_000) + #""}}"#
        let started = #"{"timestamp":"2026-10-12T18:00:01.000Z","type":"event_msg","payload":{"type":"task_started"}}"#
        let filler = #"{"type":"response_item","payload":{"type":"message","text":""# + String(repeating: "y", count: 1000) + #""}}"#

        // A 100 KB first line is read whole (the old 64 KB cap returned nil here).
        let early = dir.appendingPathComponent("early.jsonl")
        let body = ([meta, started] + Array(repeating: filler, count: 3000)).joined(separator: "\n") + "\n" // ~3 MB
        try body.write(to: early, atomically: true, encoding: .utf8)
        let first = try #require(CodexRollout.firstLine(early))
        #expect(CodexRollout.meta(fromLine: first)?.id == "BIG")
        #expect(CodexRollout.firstTaskStartedAt(early) == Date(timeIntervalSince1970: 1_791_828_001))

        // A task_started beyond the first MiB is not looked for: nil, not a read of the whole file.
        let late = dir.appendingPathComponent("late.jsonl")
        let lateBody = ([meta] + Array(repeating: filler, count: 2000) + [started]).joined(separator: "\n") + "\n"
        try lateBody.write(to: late, atomically: true, encoding: .utf8)
        #expect(CodexRollout.firstTaskStartedAt(late) == nil)

        // No newline within the first MiB: no first line.
        let noNewline = dir.appendingPathComponent("noline.jsonl")
        try String(repeating: "z", count: 1_200_000).write(to: noNewline, atomically: true, encoding: .utf8)
        #expect(CodexRollout.firstLine(noNewline) == nil)
    }
}
