// HidroVibe/Fleet/AppModel+Loops.swift
import AppKit
import HidroVibeKit

extension AppModel {
    /// The user's own agent, run headless (brain, judge, handoff). Same PATH and stand-ins as consoles.
    var agentRunner: AgentRunner {
        let env = ProcessInfo.processInfo.environment
        return AgentRunner(searchPath: resolvedPATHForTools, baseEnvironment: env,
                           claudeBinary: env["HV_CLAUDE_BIN"] ?? "claude", codexBinary: env["HV_CODEX_BIN"] ?? "codex",
                           allowsProcessExecution: !isPractice)
    }

    var loopsOfActiveWorkspace: [LoopRecord] {
        guard let id = activeWorkspaceId else { return [] }
        return fleet.loopEngine?.loops[id] ?? activeWorkspace?.loops ?? []
    }

    /// Creates the engine once per project and feeds it every workspace's loops; a 1 s timer drives it.
    func startLoops() {
        guard !isPractice else { return }
        let engine = fleet.loopEngine ?? makeLoopEngine()
        for workspace in workspaces { engine.load(workspace.loops, workspaceId: workspace.id) }
        if fleet.loopTimer == nil {
            fleet.loopTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.fleet.loopEngine?.tick() }
            }
        }
        refreshLoopBadge()
    }

    func stopLoops() {
        fleet.loopTimer?.invalidate()
        fleet.loopTimer = nil
        for workspace in workspaces { fleet.loopEngine?.removeWorkspace(workspace.id) }
    }

    private func makeLoopEngine() -> LoopEngine {
        let checker = { [weak self] () -> GoalChecker? in self.map { GoalChecker(runner: $0.agentRunner) } }
        let engine = LoopEngine(environment: LoopEngine.Environment(
            now: { Date() },
            members: { [weak self] in self?.fleetMembers() ?? [] },
            activeWorkspaceId: { [weak self] in self?.activeWorkspaceId },
            send: { [weak self] id, text in self?.slots[id]?.controller.sendPrompt(text, submit: true) ?? false },
            takeOutput: { [weak self] id in self?.slots[id]?.controller.outputWatcher.take() ?? "" },
            lastPromptSentAt: { [weak self] id in self?.slots[id]?.controller.lastPromptSentAt },
            checkGoal: { [weak self] goal, _ in
                guard let self, let projectPath = self.projectPath, let checker = checker() else { return .failed("no project open") }
                return await checker.check(goal, projectPath: projectPath, brain: AppSettings.brainAgent)
            },
            changed: { [weak self] workspaceId, loop in self?.loopChanged(loop, workspaceId: workspaceId) }))
        fleet.loopEngine = engine
        return engine
    }

    /// Engine → model → disk.
    private func loopChanged(_ loop: LoopRecord, workspaceId: UUID) {
        guard let index = workspaceIndex(of: workspaceId) else { return }
        if let position = workspaces[index].loops.firstIndex(where: { $0.id == loop.id }) {
            workspaces[index].loops[position] = loop
        } else {
            workspaces[index].loops.append(loop)
        }
        saver.schedule(workspaces[index])
        refreshLoopBadge()
        fleet.revision += 1
    }

    func saveLoop(_ loop: LoopRecord) {
        guard !isPractice else { return }
        guard let id = activeWorkspaceId else { return }
        var loop = loop
        if case .schedule(let minutes) = loop.trigger, minutes < LoopRecord.minimumMinutes {
            loop.trigger = .schedule(minutes: LoopRecord.minimumMinutes)
        }
        (fleet.loopEngine ?? makeLoopEngine()).upsert(loop, workspaceId: id)
    }

    func deleteLoop(_ loopId: UUID) {
        fleet.loopEngine?.delete(loopId)
        for index in workspaces.indices where workspaces[index].loops.contains(where: { $0.id == loopId }) {
            workspaces[index].loops.removeAll { $0.id == loopId }
            saver.schedule(workspaces[index])
        }
        refreshLoopBadge()
        fleet.revision += 1
    }

    func setLoopEnabled(_ loopId: UUID, _ on: Bool) {
        if let refusal = fleet.loopEngine?.setEnabled(loopId, on) { notice = refusal }
    }

    func runLoopNow(_ loopId: UUID) { fleet.loopEngine?.runNow(loopId) }

    func refreshLoopBadge() {
        fleet.enabledLoops = activeWorkspaceId.map { fleet.loopEngine?.enabledCount(workspaceId: $0) ?? 0 } ?? 0
    }
}
