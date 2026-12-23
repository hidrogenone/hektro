// Packages/HidroVibeKit/Sources/HidroVibeKit/Loops/LoopEngine.swift
import Foundation

public enum GoalVerdict: Equatable, Sendable {
    case met(String)
    case notMet(String)
    /// No verdict (the check could not run): counts as not met, and three in a row switch the loop off.
    case failed(String)
}

/// Runs the loops of every open workspace. The app calls `tick()` every second and
/// `consoleStateChanged` on every status change; everything else goes through `Environment`.
@MainActor
public final class LoopEngine {
    public struct Environment {
        public var now: @MainActor () -> Date
        public var members: @MainActor () -> [FleetMember]
        public var activeWorkspaceId: @MainActor () -> UUID?
        public var send: @MainActor (_ consoleId: UUID, _ text: String) -> Bool
        public var takeOutput: @MainActor (_ consoleId: UUID) -> String
        public var lastPromptSentAt: @MainActor (_ consoleId: UUID) -> Date?
        public var checkGoal: @MainActor (_ goal: LoopGoal, _ workspaceId: UUID) async -> GoalVerdict
        public var changed: @MainActor (_ workspaceId: UUID, _ loop: LoopRecord) -> Void

        public init(now: @escaping @MainActor () -> Date, members: @escaping @MainActor () -> [FleetMember],
                    activeWorkspaceId: @escaping @MainActor () -> UUID?,
                    send: @escaping @MainActor (UUID, String) -> Bool, takeOutput: @escaping @MainActor (UUID) -> String,
                    lastPromptSentAt: @escaping @MainActor (UUID) -> Date?,
                    checkGoal: @escaping @MainActor (LoopGoal, UUID) async -> GoalVerdict,
                    changed: @escaping @MainActor (UUID, LoopRecord) -> Void) {
            self.now = now; self.members = members; self.activeWorkspaceId = activeWorkspaceId; self.send = send
            self.takeOutput = takeOutput; self.lastPromptSentAt = lastPromptSentAt; self.checkGoal = checkGoal; self.changed = changed
        }
    }

    /// The quiet period after the loop's own prompt: output inside it is the agent answering us, and
    /// an "agent finished" loop fires into a console at most once per guard.
    public static let echoGuard: TimeInterval = 60

    private struct Pending {
        var all = false
        var consoles: Set<UUID> = []
    }

    public private(set) var loops: [UUID: [LoopRecord]] = [:]
    private var nextDue: [UUID: Date] = [:]
    private var checks: [UUID: Task<Void, Never>] = [:]
    /// Identifies the check whose result may still be applied; a late result of an older check is ignored.
    private var checkTokens: [UUID: UUID] = [:]
    /// Fires that arrived while a goal check was in flight; delivered when it returns "not met".
    private var pending: [UUID: Pending] = [:]
    /// "Agent finished" events not sent yet: the console's tab was hidden, or the finish came inside
    /// the echo guard. Delivered once, on the first tick where the tab is shown, the guard is over and
    /// the console is eligible; a later finish outside the guard supersedes it.
    private var deferredFinishes: [UUID: Set<UUID>] = [:]
    /// When this loop last sent into each console (loop → console → time). The "agent finished" guard
    /// is measured from here, not from `lastPromptSentAt`, so the user's own prompts never delay a
    /// loop. Kept across off/on, so switching a loop off and on does not lift the cap.
    private var lastSendInto: [UUID: [UUID: Date]] = [:]
    /// Output matches on consoles that could not take a prompt yet.
    private var heldOutputs: [UUID: Set<UUID>] = [:]
    private let env: Environment

    public init(environment: Environment) { env = environment }

    // MARK: Editing

    public func load(_ list: [LoopRecord], workspaceId: UUID) {
        loops[workspaceId] = list
        for loop in list where loop.enabled { arm(loop) }
    }

    public func removeWorkspace(_ id: UUID) {
        for loop in loops[id] ?? [] { reset(loop.id); lastSendInto[loop.id] = nil }
        loops[id] = nil
    }

    /// Editor save. Existing loops take only their editable fields (a stale copy must not revive a
    /// stopped loop or reset its counters); new loops always start switched off.
    public func upsert(_ loop: LoopRecord, workspaceId: UUID) {
        var list = loops[workspaceId] ?? []
        var saved = loop
        if let index = list.firstIndex(where: { $0.id == loop.id }) {
            var merged = list[index]
            let triggerChanged = merged.trigger != loop.trigger
            merged.name = loop.name
            merged.instruction = loop.instruction
            merged.trigger = loop.trigger
            merged.target = loop.target
            merged.stop = loop.stop
            merged.keepRunningInOtherTabs = loop.keepRunningInOtherTabs
            list[index] = merged
            saved = merged
            if triggerChanged {
                heldOutputs[merged.id] = nil
                deferredFinishes[merged.id] = nil
                pending[merged.id] = nil
                nextDue[merged.id] = nil
                if merged.enabled {
                    arm(merged)
                    if case .outputContains = merged.trigger {
                        for member in Self.targets(merged, workspaceId: workspaceId, members: env.members()) { _ = env.takeOutput(member.id) }
                    }
                }
            }
        } else {
            saved.enabled = false
            list.append(saved)
        }
        loops[workspaceId] = list
        env.changed(workspaceId, saved)
    }

    public func delete(_ loopId: UUID) {
        reset(loopId)
        lastSendInto[loopId] = nil
        for (workspaceId, list) in loops { loops[workspaceId] = list.filter { $0.id != loopId } }
    }

    public func enabledCount(workspaceId: UUID) -> Int { (loops[workspaceId] ?? []).filter(\.enabled).count }

    /// Switching on starts the count afresh. Returns why it was refused, or nil.
    @discardableResult
    public func setEnabled(_ loopId: UUID, _ on: Bool) -> String? {
        guard let (workspaceId, current) = find(loopId) else { return nil }
        var loop = current
        if on {
            guard !loop.enabled else { return nil }
            if enabledCount(workspaceId: workspaceId) >= LoopRecord.maxEnabledPerWorkspace {
                return "Up to \(LoopRecord.maxEnabledPerWorkspace) loops can be on per board. Switch one off first."
            }
            reset(loopId)
            loop.enabled = true
            loop.runs = 0
            loop.startedAt = env.now()
            loop.consecutiveCheckFailures = 0
            loop.lastResult = nil
            // Output printed before the loop existed must not trigger it.
            for member in Self.targets(loop, workspaceId: workspaceId, members: env.members()) { _ = env.takeOutput(member.id) }
            save(loop, workspaceId)
            arm(loop)
        } else {
            loop.enabled = false
            loop.lastResult = "Switched off"
            reset(loopId)
            save(loop, workspaceId)
        }
        return nil
    }

    public func runNow(_ loopId: UUID) {
        guard let (workspaceId, _) = find(loopId) else { return }
        send(loopId, workspaceId: workspaceId, only: nil, force: true)
    }

    public func waitForChecks() async {
        while let task = checks.values.first { await task.value }
    }

    // MARK: Driving

    public func tick() {
        let now = env.now()
        let active = env.activeWorkspaceId()
        let members = env.members()
        var outputs: [UUID: String] = [:]
        for (workspaceId, list) in loops {
            for loop in list where loop.enabled {
                if let minutes = loop.stop.afterMinutes, let started = loop.startedAt,
                   now >= started.addingTimeInterval(Double(minutes) * 60) {
                    stop(loop.id, reason: "Stopped: time limit reached")
                    continue
                }
                guard workspaceId == active || loop.keepRunningInOtherTabs else { continue }
                if let ids = deferredFinishes[loop.id], !ids.isEmpty {
                    let scope = Self.targets(loop, workspaceId: workspaceId, members: members)
                    let ready = Set(scope.filter {
                        ids.contains($0.id) && $0.eligibility == .eligible && !insideEchoGuard(loop.id, $0.id, now: now)
                    }.map(\.id))
                    let waiting = ids.intersection(Set(scope.map(\.id))).subtracting(ready)
                    deferredFinishes[loop.id] = waiting.isEmpty ? nil : waiting
                    if !ready.isEmpty { fire(loop.id, workspaceId: workspaceId, only: ready) }
                }
                switch loop.trigger {
                case .schedule(let minutes):
                    guard let due = nextDue[loop.id], now >= due else { continue }
                    nextDue[loop.id] = Self.nextDue(after: now, startedAt: loop.startedAt ?? now, minutes: minutes)
                    fire(loop.id, workspaceId: workspaceId, only: nil)
                case .outputContains(let text, let isRegex):
                    let scope = Self.targets(loop, workspaceId: workspaceId, members: members)
                    var candidates = heldOutputs[loop.id] ?? []
                    for member in scope {
                        if outputs[member.id] == nil { outputs[member.id] = env.takeOutput(member.id) }
                        if Self.matches(outputs[member.id] ?? "", text: text, isRegex: isRegex) { candidates.insert(member.id) }
                    }
                    var held = heldOutputs[loop.id] ?? []
                    var toFire: Set<UUID> = []
                    for id in candidates {
                        guard let member = scope.first(where: { $0.id == id }) else { held.remove(id); continue }
                        if let sent = env.lastPromptSentAt(id), now.timeIntervalSince(sent) < Self.echoGuard { continue }
                        if member.eligibility == .eligible { toFire.insert(id); held.remove(id) } else { held.insert(id) }
                    }
                    heldOutputs[loop.id] = held.isEmpty ? nil : held
                    if !toFire.isEmpty { fire(loop.id, workspaceId: workspaceId, only: toFire) }
                case .agentFinished:
                    break
                }
            }
        }
    }

    /// `working → ready` fires "agent finished" loops into that console, and runs the goal check of
    /// any other loop that targets it.
    public func consoleStateChanged(_ consoleId: UUID, from: ConsoleState, to: ConsoleState) {
        guard from == .working, to == .ready else { return }
        let members = env.members()
        guard let member = members.first(where: { $0.id == consoleId }) else { return }
        let active = env.activeWorkspaceId()
        for loop in loops[member.workspaceId] ?? [] where loop.enabled {
            guard Self.targets(loop, workspaceId: member.workspaceId, members: members).contains(where: { $0.id == consoleId }) else { continue }
            guard member.workspaceId == active || loop.keepRunningInOtherTabs else {
                if case .agentFinished = loop.trigger { deferredFinishes[loop.id, default: []].insert(consoleId) }
                continue
            }
            if case .agentFinished = loop.trigger {
                // Inside the echo guard this finish is (most likely) the answer to our own prompt:
                // keep one, sent by `tick` once the guard is over (and after the goal check).
                if insideEchoGuard(loop.id, consoleId, now: env.now()) {
                    deferredFinishes[loop.id, default: []].insert(consoleId)
                    continue
                }
                // This finish supersedes a deferred one: one prompt, not two.
                deferredFinishes[loop.id]?.remove(consoleId)
                if deferredFinishes[loop.id]?.isEmpty == true { deferredFinishes[loop.id] = nil }
                fire(loop.id, workspaceId: member.workspaceId, only: [consoleId])
            } else if let goal = loop.stop.goal, checks[loop.id] == nil {
                startCheck(loop.id, workspaceId: member.workspaceId, goal: goal) { [weak self] verdict in
                    self?.finishCheck(loop.id, workspaceId: member.workspaceId, verdict: verdict)
                }
            }
        }
    }

    // MARK: Firing

    private func startCheck(_ loopId: UUID, workspaceId: UUID, goal: LoopGoal, then: @escaping @MainActor (GoalVerdict) -> Void) {
        let token = UUID()
        checkTokens[loopId] = token
        checks[loopId] = Task { [weak self] in
            guard let self else { return }
            let verdict = await self.env.checkGoal(goal, workspaceId)
            guard self.checkTokens[loopId] == token else { return }
            self.checks[loopId] = nil
            self.checkTokens[loopId] = nil
            guard self.find(loopId)?.1.enabled == true else { return }
            then(verdict)
        }
    }

    private func fire(_ loopId: UUID, workspaceId: UUID, only: Set<UUID>?) {
        guard let (_, loop) = find(loopId), loop.enabled else { return }
        guard let goal = loop.stop.goal else { send(loopId, workspaceId: workspaceId, only: only, force: false); return }
        var queued = pending[loopId] ?? Pending()
        if let only { queued.consoles.formUnion(only) } else { queued.all = true }
        pending[loopId] = queued
        guard checks[loopId] == nil else { return }
        startCheck(loopId, workspaceId: workspaceId, goal: goal) { [weak self] verdict in
            self?.finishCheck(loopId, workspaceId: workspaceId, verdict: verdict)
        }
    }

    private func finishCheck(_ loopId: UUID, workspaceId: UUID, verdict: GoalVerdict) {
        guard let (_, current) = find(loopId), current.enabled else { return }
        let queued = pending[loopId] ?? Pending()
        pending[loopId] = nil
        var loop = current
        var note: String?
        switch verdict {
        case .met(let why):
            stop(loopId, reason: "Stopped: goal reached — \(why)")
            return
        case .notMet:
            loop.consecutiveCheckFailures = 0
        case .failed(let why):
            loop.consecutiveCheckFailures += 1
            if loop.consecutiveCheckFailures >= 3 {
                loop.enabled = false
                loop.lastResult = "Switched off: the goal check failed 3 times — \(why)"
                reset(loopId)
                save(loop, workspaceId)
                return
            }
            note = "goal check failed: \(why)"
        }
        guard queued.all || !queued.consoles.isEmpty else {
            // A finish-triggered check with nothing queued: record the verdict, send nothing.
            if let note { loop.lastResult = "G" + note.dropFirst() }
            save(loop, workspaceId)
            return
        }
        save(loop, workspaceId)
        send(loopId, workspaceId: workspaceId, only: queued.all ? nil : queued.consoles, force: false, note: note)
    }

    private func send(_ loopId: UUID, workspaceId: UUID, only: Set<UUID>?, force: Bool, note: String? = nil) {
        guard let (_, current) = find(loopId), current.enabled || force else { return }
        var loop = current
        var targets = Self.targets(loop, workspaceId: workspaceId, members: env.members())
        if let only { targets = targets.filter { only.contains($0.id) } }
        let plan = OrchestratorRouter.deliveryPlan(to: targets)
        let sent = plan.recipients.filter { env.send($0.id, loop.instruction) }
        let now = env.now()
        for member in sent { lastSendInto[loopId, default: [:]][member.id] = now }
        loop.runs += 1
        loop.lastRunAt = now
        var result = Self.summary(run: loop.runs, sent: sent, skipped: plan.skipped, targetCount: targets.count)
        if let note { result += " · \(note)" }
        loop.lastResult = result
        save(loop, workspaceId)
        if loop.enabled, let max = loop.stop.afterRuns, loop.runs >= max {
            stop(loopId, reason: "Stopped after \(max) run\(max == 1 ? "" : "s")")
        }
    }

    private func stop(_ loopId: UUID, reason: String) {
        guard let (workspaceId, current) = find(loopId) else { return }
        var loop = current
        loop.enabled = false
        loop.lastResult = reason
        reset(loopId)
        save(loop, workspaceId)
    }

    // MARK: Helpers

    /// Drops everything a running session holds: schedule, in-flight check (its late result is ignored), queues.
    private func reset(_ loopId: UUID) {
        checks[loopId]?.cancel()
        checks[loopId] = nil
        checkTokens[loopId] = nil
        pending[loopId] = nil
        deferredFinishes[loopId] = nil
        heldOutputs[loopId] = nil
        nextDue[loopId] = nil
    }

    private func arm(_ loop: LoopRecord) {
        guard case .schedule(let minutes) = loop.trigger else { return }
        let started = loop.startedAt ?? env.now()
        nextDue[loop.id] = Self.nextDue(after: loop.lastRunAt ?? started.addingTimeInterval(-1), startedAt: started, minutes: minutes)
    }

    private func insideEchoGuard(_ loopId: UUID, _ consoleId: UUID, now: Date) -> Bool {
        guard let sent = lastSendInto[loopId]?[consoleId] else { return false }
        return now.timeIntervalSince(sent) < Self.echoGuard
    }

    private func find(_ loopId: UUID) -> (UUID, LoopRecord)? {
        for (workspaceId, list) in loops { if let loop = list.first(where: { $0.id == loopId }) { return (workspaceId, loop) } }
        return nil
    }

    private func save(_ loop: LoopRecord, _ workspaceId: UUID) {
        guard var list = loops[workspaceId], let index = list.firstIndex(where: { $0.id == loop.id }) else { return }
        list[index] = loop
        loops[workspaceId] = list
        env.changed(workspaceId, loop)
    }

    static func matches(_ output: String, text: String, isRegex: Bool) -> Bool {
        guard !output.isEmpty, !text.isEmpty else { return false }
        if isRegex {
            guard let regex = try? NSRegularExpression(pattern: text, options: [.caseInsensitive]) else { return false }
            return regex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)) != nil
        }
        return output.localizedCaseInsensitiveContains(text)
    }

    // MARK: Pure helpers (also used by the app)

    /// Agents in the loop's workspace that it targets (never Terminals).
    public static func targets(_ loop: LoopRecord, workspaceId: UUID, members: [FleetMember]) -> [FleetMember] {
        let pool = members.filter { $0.workspaceId == workspaceId && $0.agent != .zsh }
        switch loop.target {
        case .allConsoles: return pool
        case .team(let id): return pool.filter { $0.teamId == id }
        case .consoles(let ids): return pool.filter { ids.contains($0.id) }
        }
    }

    /// The first multiple of the interval after `after`, counted from `startedAt` (one fire after a sleep).
    public static func nextDue(after: Date, startedAt: Date, minutes: Int) -> Date {
        let interval = Double(max(minutes, LoopRecord.minimumMinutes)) * 60
        let steps = max(0, (after.timeIntervalSince(startedAt) / interval).rounded(.down)) + 1
        return startedAt.addingTimeInterval(steps * interval)
    }

    public static func summary(run: Int, sent: [FleetMember], skipped: [DeliveryPlan.Skip], targetCount: Int) -> String {
        guard targetCount > 0 else { return "Run \(run) · no targets" }
        var text = "Run \(run) · sent \(sent.count)"
        if !skipped.isEmpty {
            let first = skipped[0]
            text += " · skipped \(skipped.count) (\(first.member.name) \(first.reason.reason ?? ""))"
        }
        return text
    }

    public static func describe(_ loop: LoopRecord, teams: [TeamRecord], consoleNames: [UUID: String]) -> String {
        let when: String = switch loop.trigger {
        case .schedule(let minutes): minutes % 60 == 0 ? "Every \(minutes / 60) h" : "Every \(minutes) min"
        case .agentFinished: "When an agent finishes"
        case .outputContains(let text, _): "When output mentions \u{201C}\(text)\u{201D}"
        }
        let who: String = switch loop.target {
        case .allConsoles: "All consoles"
        case .team(let id): teams.first { $0.id == id }?.name ?? "A removed team"
        case .consoles(let ids): ids.compactMap { consoleNames[$0] }.joined(separator: ", ").ifEmpty("No consoles")
        }
        var stops: [String] = []
        if let runs = loop.stop.afterRuns { stops.append("after \(runs) run\(runs == 1 ? "" : "s")") }
        if let minutes = loop.stop.afterMinutes { stops.append("after \(minutes) min") }
        switch loop.stop.goal {
        case .commandPasses(let command)?: stops.append("when `\(command)` succeeds")
        case .agentJudges?: stops.append("when an agent confirms the goal")
        case nil: break
        }
        let stop = stops.isEmpty ? "runs until switched off" : "stops " + stops.joined(separator: " or ")
        return [when, who, stop].joined(separator: " · ")
    }

    public static func promptsPerHour(_ loop: LoopRecord, targetCount: Int) -> String {
        let consoles = "\(targetCount) console\(targetCount == 1 ? "" : "s")"
        let minutes: Int
        switch loop.trigger {
        case .agentFinished: return "≤ \(Int(3600 / echoGuard)) prompts/hour per console"
        case .outputContains: return "Sends when it happens, across \(consoles)"
        case .schedule(let m): minutes = m
        }
        let rate = 60.0 / Double(max(minutes, 1)) * Double(targetCount)
        let shown = rate == rate.rounded() ? String(Int(rate)) : String(format: "%.1f", rate)
        return "≈ \(shown) prompts/hour across \(consoles)"
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
