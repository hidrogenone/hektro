// HidroVibe/Fleet/AppModel+Handoff.swift
import AppKit
import HidroVibeKit

extension AppModel {
    /// Hand the work of one console to another: the brief is typed into the target and
    /// left unsent; the target takes the keyboard so Enter is one key away. When it cannot be typed
    /// (target paused, stopped, still working) the brief goes to the clipboard and the card says so.
    func startHandoff(from sourceId: UUID, to destination: ResolvedHandoffDestination,
                      claudeAccount: ClaudeAccountSelection = .defaultAccount, orchestrator: UUID? = nil) {
        guard !isPractice else { return }
        guard let source = slots[sourceId], let projectPath else { return }
        let record = source.controller.record
        guard record.agent != .zsh else { return }

        let targetId: UUID
        switch destination {
        case .console(let id):
            guard let existing = slots[id], existing.controller.record.agent != .zsh else { return }
            targetId = id
        case .newConsole(let agent):
            guard agent != .zsh else { return }
            // The brief goes to the console just made, never to whichever console happens to be last on the board.
            guard let created = spawn(agent, permission: nil, in: source.workspaceId, near: source.card.boardFrame,
                                      claudeAccount: claudeAccount) else { return }
            targetId = created
        }
        let isNew: Bool = if case .newConsole = destination { true } else { false }
        slots[targetId]?.card.showNotice("Writing the handoff brief…")
        if let orchestrator { appendOrchestratorLog(orchestrator, .info, "Writing a handoff brief from \(record.name)…") }

        let runner = agentRunner, brain = AppSettings.brainAgent
        let transcript: URL? = switch record.agent {
        case .claude: record.sessionId.flatMap { TranscriptDigest.claudeTranscript(sessionId: $0, projectsDir: TranscriptLocator.defaultClaudeProjectsDir) }
        case .codex: record.sessionId.flatMap { CodexRollout.file(forSessionId: $0, sessionsRoot: CodexRollout.defaultSessionsRoot) }
        case .zsh: nil
        }
        let agent = record.agent
        // Console ids are persisted: after a close and reopen `slots[targetId]` would find the reopened card.
        let project = fleet.projectToken
        Task { @MainActor [weak self] in
            // Reading and parsing a long conversation file stays off the main actor.
            let turns = await Task.detached {
                let data = transcript.map { TranscriptDigest.tailData(of: $0, maxBytes: 8 * 1024 * 1024) } ?? Data()
                return TranscriptDigest.trimmed(agent == .claude ? TranscriptDigest.claudeTurns(jsonl: data)
                                                                 : TranscriptDigest.codexTurns(jsonl: data))
            }.value
            let git = await HandoffBrief.gitSummary(projectPath: record.cwd.isEmpty ? projectPath : record.cwd)
            let brief = await HandoffBrief.make(runner: runner, brain: brain, turns: turns, gitStatus: git.status,
                                                diffStat: git.diffStat, sourceName: record.name, sourceAgent: record.agent)
            guard let self, self.fleet.projectToken == project else { return }
            let ready = await self.waitUntilReadyForTyping(targetId, isNewConsole: isNew)
            guard self.fleet.projectToken == project else { return }
            guard let target = self.slots[targetId] else {
                // The slot is gone, so there is no card to tell; the brief still must not be lost.
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(brief, forType: .string)
                if let orchestrator { self.appendOrchestratorLog(orchestrator, .error, "The target of the brief from \(record.name) has stopped — the brief is on your clipboard") }
                return
            }
            let name = target.controller.record.name
            if ready, target.controller.sendPrompt(brief, submit: false) {
                target.card.showNotice("Brief ready — press Enter to send")
                self.board.focus(target.card)
                if let orchestrator { self.appendOrchestratorLog(orchestrator, .sent, "Brief from \(record.name) is ready in \(name) — press Enter there") }
            } else {
                let eligibility = self.fleetMembers().first { $0.id == targetId }?.eligibility
                let reason = eligibility?.reason ?? "cannot take it now"
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(brief, forType: .string)
                let notice = if ready { "Couldn't type the brief: \(name) \(reason) — the brief is on your clipboard" }
                             else if !target.controller.isRunning { "\(name) has stopped — the brief is on your clipboard" }
                             else if eligibility == .draftPending { "\(name) already has an unsent brief — this one is on your clipboard" }
                             else { "\(name) is still working — the brief is on your clipboard" }
                target.card.showNotice(notice)
                if let orchestrator { self.appendOrchestratorLog(orchestrator, .error, "Couldn't type the brief from \(record.name) into \(name) (\(reason)); it is on the clipboard") }
            }
        }
    }

    /// True when the target can take a paste now. An existing console that is eligible takes it at
    /// once; a busy one is given 60 s to become eligible. A new console must first print something and
    /// be quiet for 1.5 s while ready (at most 20 s). Reads `receivedBytes`, so loops' `take()` is untouched.
    func waitUntilReadyForTyping(_ consoleId: UUID, isNewConsole: Bool) async -> Bool {
        func eligibility() -> SendEligibility? { fleetMembers().first { $0.id == consoleId }?.eligibility }
        func eligible() -> Bool { eligibility() == .eligible }
        let deadline = Date().addingTimeInterval(isNewConsole ? 20 : 60)
        // A new console has usually printed its first screen already; compare from zero so that counts.
        var lastBytes = isNewConsole ? 0 : (slots[consoleId]?.controller.outputWatcher.receivedBytes ?? 0)
        var sawOutput = false, quietSince = Date()
        while Date() < deadline {
            guard let slot = slots[consoleId], slot.controller.isRunning else { return false }
            // A second brief would be typed after the first one; that one waits for the user, not for time.
            if eligibility() == .draftPending { return false }
            if !isNewConsole {
                if eligible() { return true }
            } else {
                let bytes = slot.controller.outputWatcher.receivedBytes
                if bytes != lastBytes { lastBytes = bytes; sawOutput = true; quietSince = Date() }
                if sawOutput, Date().timeIntervalSince(quietSince) >= 1.5, eligible() { return true }
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return isNewConsole && eligible()
    }
}
