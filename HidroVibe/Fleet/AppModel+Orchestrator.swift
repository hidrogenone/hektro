// HidroVibe/Fleet/AppModel+Orchestrator.swift
import AppKit
import HidroVibeKit

extension AppModel {
    func orchestratorLocation(_ id: UUID) -> (workspace: Int, position: Int)? {
        for (index, workspace) in workspaces.enumerated() {
            if let position = workspace.orchestrators.firstIndex(where: { $0.id == id }) { return (index, position) }
        }
        return nil
    }

    // MARK: Create, remove, move

    @discardableResult
    func addOrchestrator() -> UUID? {
        guard let index = workspaceIndex(of: activeWorkspaceId) else { return nil }
        let occupied = workspaces[index].consoles.map(\.frame.cgRect) + workspaces[index].teams.map(\.frame.cgRect)
            + workspaces[index].orchestrators.map(\.frame.cgRect)
        let rect = BoardBounds.clamp(card: CardGeometry.placement(for: OrchestratorCardView.size, around: board.scrollView.boardCenter,
                                                                  avoiding: occupied, clear: board.scrollView.clearBoardRect))
        let number = workspaces[index].orchestrators.count + 1
        let record = OrchestratorRecord(id: UUID(), name: number == 1 ? "Orchestrator" : "Orchestrator \(number)",
                                        frame: BoardRect(rect), linkedTeamIds: [], linkedConsoleIds: [], log: [])
        workspaces[index].orchestrators.append(record)
        saver.schedule(workspaces[index])
        syncOrchestratorCards()
        board.scrollView.reveal(boardRect: rect)
        fleet.revision += 1
        return record.id
    }

    func removeOrchestrator(_ id: UUID) {
        guard let location = orchestratorLocation(id) else { return }
        if fleet.linkingOrchestrator == id { endLinking() }
        fleet.pendingConfirms[id] = nil
        fleet.thinking[id] = nil
        workspaces[location.workspace].orchestrators.remove(at: location.position)
        saver.schedule(workspaces[location.workspace])
        syncOrchestratorCards()
        fleet.revision += 1
    }

    func syncOrchestratorCards() {
        let records = activeWorkspace?.orchestrators ?? []
        let wanted = Set(records.map(\.id))
        for (id, card) in fleet.orchestratorCards where !wanted.contains(id) {
            card.removeFromSuperview()
            fleet.orchestratorCards[id] = nil
        }
        for record in records {
            let card = fleet.orchestratorCards[record.id] ?? makeOrchestratorCard(record.id)
            if card.superview == nil { board.scrollView.canvas.addSubview(card) }
            card.boardFrame = record.frame.cgRect
        }
    }

    private func makeOrchestratorCard(_ id: UUID) -> OrchestratorCardView {
        let card = OrchestratorCardView(model: self, id: id)
        card.onMoved = { [weak self] rect in
            guard let self, let location = self.orchestratorLocation(id) else { return }
            let current = self.workspaces[location.workspace].orchestrators[location.position].frame
            self.workspaces[location.workspace].orchestrators[location.position].frame = current.moved(to: rect)
            self.saver.schedule(self.workspaces[location.workspace])
        }
        fleet.orchestratorCards[id] = card
        return card
    }

    // MARK: Linking

    func beginLinking(_ id: UUID) {
        fleet.linkingOrchestrator = id
        board.onCardClickIntercept = { [weak self] card in
            guard let self, self.orchestratorLocation(id) != nil, let slot = self.slots.values.first(where: { $0.card === card }) else { return false }
            self.toggleLink(id, console: slot.controller.record.id, team: nil)
            return true
        }
        for (teamId, view) in fleet.teamFrames { view.onChipClick = { [weak self] in self?.toggleLink(id, console: nil, team: teamId) } }
        refreshLinkHighlights()
    }

    func endLinking() {
        fleet.linkingOrchestrator = nil
        board.onCardClickIntercept = nil
        for view in fleet.teamFrames.values { view.onChipClick = nil }
        refreshLinkHighlights()
    }

    /// Adds or removes one console (never a Terminal) or one team from an orchestrator's links.
    func toggleLink(_ orchestratorId: UUID, console: UUID?, team: UUID?) {
        guard let location = orchestratorLocation(orchestratorId) else { return }
        var record = workspaces[location.workspace].orchestrators[location.position]
        if let console {
            guard let live = slots[console] else { return } // no live console: never persist a dangling id
            guard live.controller.record.agent != .zsh else {
                appendOrchestratorLog(orchestratorId, .error, "Terminals can't be linked: text sent to a shell runs as a command.")
                return
            }
            if let i = record.linkedConsoleIds.firstIndex(of: console) { record.linkedConsoleIds.remove(at: i) }
            else { record.linkedConsoleIds.append(console) }
        }
        if let team {
            if let i = record.linkedTeamIds.firstIndex(of: team) { record.linkedTeamIds.remove(at: i) }
            else { record.linkedTeamIds.append(team) }
        }
        workspaces[location.workspace].orchestrators[location.position] = record
        saver.schedule(workspaces[location.workspace])
        refreshLinkHighlights()
        fleet.revision += 1
    }

    func refreshLinkHighlights() {
        let record = fleet.linkingOrchestrator.flatMap { id in orchestratorLocation(id).map { workspaces[$0.workspace].orchestrators[$0.position] } }
        for slot in slots.values {
            let id = slot.controller.record
            let on = record.map { $0.linkedConsoleIds.contains(id.id) || id.teamId.map($0.linkedTeamIds.contains) == true } ?? false
            slot.card.setLinkHighlight(on)
        }
        for (teamId, view) in fleet.teamFrames { view.setLinkHighlight(record?.linkedTeamIds.contains(teamId) == true) }
    }

    // MARK: Sending

    func appendOrchestratorLog(_ id: UUID, _ kind: OrchestratorLogLine.Kind, _ text: String) {
        guard let location = orchestratorLocation(id) else { return }
        workspaces[location.workspace].orchestrators[location.position].appendLog(OrchestratorLogLine(at: Date(), kind: kind, text: text))
        saver.schedule(workspaces[location.workspace])
        fleet.revision += 1
    }

    func submitOrchestrator(_ id: UUID, text: String) {
        guard let location = orchestratorLocation(id) else { return }
        let workspace = workspaces[location.workspace]
        let members = fleetMembers(in: workspace.id).filter { $0.agent != .zsh }
        let names = members.map(\.name) + workspace.teams.map(\.name)
        let input = OrchestratorRouter.classify(text, knownNames: names) { orchestratorIsCommand($0, workspaceIndex: location.workspace) }
        switch input {
        case .empty:
            return
        case .broadcast(let message):
            guard !message.isEmpty else { return }
            appendOrchestratorLog(id, .you, message)
            let linked = OrchestratorRouter.linkedMembers(workspace.orchestrators[location.position], workspaceId: workspace.id, fleet: members)
            deliver(message, to: linked, orchestrator: id)
        case .direct(let targets, let message):
            appendOrchestratorLog(id, .you, text)
            guard !message.isEmpty else { appendOrchestratorLog(id, .error, "Write the message after the name."); return }
            let resolved = OrchestratorRouter.resolve(names: targets, in: members, teams: workspace.teams)
            if !resolved.unknown.isEmpty { appendOrchestratorLog(id, .error, "No console or team called \(resolved.unknown.joined(separator: ", ")).") }
            sendDirect(message, to: resolved.members, orchestrator: id)
        case .command(let command):
            guard !command.isEmpty else { return }
            appendOrchestratorLog(id, .you, text)
            runOrchestratorCommand(id, text: command)
        }
    }

    /// Broadcast: only consoles at the prompt; the rest are reported.
    func deliver(_ message: String, to members: [FleetMember], orchestrator id: UUID) {
        let plan = OrchestratorRouter.deliveryPlan(to: members)
        for member in plan.recipients { slots[member.id]?.controller.sendPrompt(message, submit: true) }
        appendOrchestratorLog(id, .sent, plan.summary)
    }

    /// `@name`: a busy target is the user's explicit choice: ask once, then send anyway (a working
    /// Claude queues it; an unsent brief goes out with the message). Paused, stopped and Terminal
    /// members are never sent to (sendPrompt refuses them).
    private func sendDirect(_ message: String, to members: [FleetMember], orchestrator id: UUID) {
        let plan = OrchestratorRouter.deliveryPlan(to: members)
        var recipients = plan.recipients
        let askable = plan.skipped.filter { Self.canSendAnyway($0.reason) }
        let refused = plan.skipped.filter { !Self.canSendAnyway($0.reason) }
        if !askable.isEmpty {
            let list = askable.map { "\($0.member.name) \($0.reason.reason ?? "")" }.joined(separator: ", ")
            if confirm("\(list). Send anyway?", ok: "Send") { recipients += askable.map(\.member) }
        }
        for member in recipients { slots[member.id]?.controller.sendPrompt(message, submit: true) }
        let names = recipients.map(\.name).joined(separator: ", ")
        var line = recipients.isEmpty ? "Sent to nobody" : "Sent to \(names)"
        let declined = askable.filter { skip in !recipients.contains(where: { $0.id == skip.member.id }) }
        let skipped = refused + declined
        if !skipped.isEmpty { line += " — skipped: " + skipped.map { "\($0.member.name) \($0.reason.reason ?? "")" }.joined(separator: "; ") }
        appendOrchestratorLog(id, .sent, line)
    }

    private static func canSendAnyway(_ reason: SendEligibility) -> Bool {
        switch reason {
        case .busy, .resumePending, .draftPending: true
        case .eligible, .terminal, .notRunning, .paused: false
        }
    }

    /// Whether typed text is a board command.
    func orchestratorIsCommand(_ text: String, workspaceIndex: Int) -> Bool {
        let workspace = workspaces[workspaceIndex]
        let names = workspace.consoles.map(\.name) + workspace.teams.map(\.name)
        return LocalCommandParser.isCommandCandidate(text, boardNames: names)
    }

    /// Runs a board command through the brain: the local parser first, the user's own agent otherwise.
    func runOrchestratorCommand(_ id: UUID, text: String) {
        guard !isPractice else { return }
        guard let location = orchestratorLocation(id) else { return }
        let workspace = workspaces[location.workspace]
        let wsId = workspace.id
        let members = fleetMembers(in: workspace.id)
        let selected = board.selectedCard.flatMap { card in slots.first { $0.value.card === card }?.key }
        let context = BoardContext(workspaceId: workspace.id, members: members, teams: workspace.teams,
                                   presets: presets.map(\.name), selectedConsole: selected)
        let snapshot = BoardSnapshot.make(workspace: workspace, members: members, selected: selected, presets: context.presets)
        let brain = Brain(runner: agentRunner, agent: AppSettings.brainAgent)
        if fleet.thinking[id] != nil {
            // The brain is busy: commands the local parser handles still run; the rest must wait.
            let names = context.members.map(\.name) + context.teams.map(\.name)
            if let local = LocalCommandParser.parse(text, boardNames: names) {
                let result = ActionValidator.validate(local, context: context, fromAI: false)
                applyValidated(id, workspace: wsId, accepted: result.accepted, rejected: result.rejected, fromAI: false)
            } else {
                appendOrchestratorLog(id, .info, "Still working on the last command — try again in a moment")
            }
            return
        }
        // Orchestrator and workspace ids are persisted, so after a close and reopen both still match: the
        // request token is what tells this answer from a newer request's (or from a reopened project).
        let token = UUID()
        fleet.thinking[id] = token
        Task { @MainActor [weak self] in
            let outcome = await brain.interpret(text, context: context, snapshot: snapshot)
            guard let self, self.fleet.thinking[id] == token else { return }
            self.fleet.thinking[id] = nil
            // The answer belongs to the orchestrator that asked: if it is gone or its project changed, run nothing.
            guard let now = self.orchestratorLocation(id), self.workspaces[now.workspace].id == wsId else { return }
            switch outcome {
            case .failed(let reason):
                self.appendOrchestratorLog(id, .error, reason + " — nothing was run. Prefix with > to send it as a message.")
            case .message:
                guard let location = self.orchestratorLocation(id) else { return }
                let ws = self.workspaces[location.workspace]
                let linked = OrchestratorRouter.linkedMembers(ws.orchestrators[location.position], workspaceId: ws.id,
                                                              fleet: self.fleetMembers(in: ws.id))
                self.appendOrchestratorLog(id, .ai, "That reads as work for the agents — sent as a message")
                self.deliver(text, to: linked, orchestrator: id)
            case .actions(let accepted, let rejected, let fromAI):
                self.applyValidated(id, workspace: wsId, accepted: accepted, rejected: rejected, fromAI: fromAI)
            }
        }
    }

    /// Logs rejections, runs what needs no OK and parks the rest behind the Confirm row.
    private func applyValidated(_ id: UUID, workspace wsId: UUID, accepted: [ValidatedAction], rejected: [String], fromAI: Bool) {
        for reason in rejected { appendOrchestratorLog(id, .error, reason) }
        let now = accepted.filter { !$0.needsConfirm }, later = accepted.filter(\.needsConfirm)
        for action in now {
            appendOrchestratorLog(id, fromAI ? .ai : .info, action.summary)
            execute(action.action, orchestrator: id, workspace: wsId)
        }
        if !later.isEmpty, let waiting = fleet.pendingConfirms[id], waiting.expires > Date() {
            // One Confirm row at a time: replacing it could put a different action under the user's cursor.
            appendOrchestratorLog(id, .error, "Confirm or cancel the waiting command first — not run: "
                                  + later.map(\.summary).joined(separator: "; "))
        } else if !later.isEmpty {
            let summary = later.map(\.summary).joined(separator: "; ")
            let expires = Date().addingTimeInterval(60)
            fleet.pendingConfirms[id] = PendingConfirm(actions: later, summary: summary, expires: expires, workspaceId: wsId)
            appendOrchestratorLog(id, .info, "Waiting for your OK: \(summary)")
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(60))
                guard let self, let pending = self.fleet.pendingConfirms[id], pending.expires <= Date() else { return }
                self.fleet.pendingConfirms[id] = nil
                self.appendOrchestratorLog(id, .info, "Not confirmed in time — nothing was run")
            }
        }
        if accepted.isEmpty && rejected.isEmpty { appendOrchestratorLog(id, .info, "Nothing to do") }
    }

    func confirmPending(_ id: UUID) {
        guard let pending = fleet.pendingConfirms.removeValue(forKey: id), pending.expires > Date() else { return }
        guard let location = orchestratorLocation(id), workspaces[location.workspace].id == pending.workspaceId else { return }
        for action in pending.actions {
            appendOrchestratorLog(id, .info, action.summary)
            execute(action.action, orchestrator: id, workspace: pending.workspaceId)
        }
    }

    func cancelPending(_ id: UUID) {
        guard fleet.pendingConfirms.removeValue(forKey: id) != nil else { return }
        appendOrchestratorLog(id, .info, "Cancelled — nothing was run")
    }

    /// Runs one validated action. Destructive ones arrive here only after the Confirm click.
    func execute(_ action: ResolvedAction, orchestrator id: UUID, workspace wsId: UUID) {
        switch action {
        case .spawn(let agent, let count, let teamId):
            for _ in 0..<count {
                if let teamId { addConsole(toTeam: teamId, agent: agent) }
                else { spawn(agent, permission: nil, in: wsId) }
            }
        case .createTeam(let request):
            if let teamId = spawnTeam(request, in: wsId) { toggleLink(id, console: nil, team: teamId) } // a team asked for here is commanded from here
        case .addToTeam(let consoleIds, let teamId):
            for consoleId in consoleIds {
                let old = slots[consoleId]?.controller.record.teamId
                slots[consoleId]?.controller.setTeam(teamId)
                if let old { refreshTeam(old) }
            }
            refreshTeam(teamId)
        case .ungroup(let teamId):
            teamMenu(teamId, .ungroup)
        case .link(let consoleIds, let teamIds), .unlink(let consoleIds, let teamIds):
            let linking: Bool = { if case .link = action { true } else { false } }()
            var seenConsoles = Set<UUID>(), seenTeams = Set<UUID>()
            for console in consoleIds where seenConsoles.insert(console).inserted {
                guard let location = orchestratorLocation(id) else { return }
                if workspaces[location.workspace].orchestrators[location.position].linkedConsoleIds.contains(console) != linking {
                    toggleLink(id, console: console, team: nil)
                }
            }
            for team in teamIds where seenTeams.insert(team).inserted {
                guard let location = orchestratorLocation(id) else { return }
                if workspaces[location.workspace].orchestrators[location.position].linkedTeamIds.contains(team) != linking {
                    toggleLink(id, console: nil, team: team)
                }
            }
        case .send(let consoleIds, let text):
            deliver(text, to: fleetMembers().filter { consoleIds.contains($0.id) }, orchestrator: id)
        case .pause(let ids): pauseConsoles(ids)
        case .resume(let ids): unpauseConsoles(ids)
        case .stop(let ids): for consoleId in ids { closeConfirmed(consoleId) }
        case .closeTeam(let teamId):
            let members = workspaces.flatMap(\.consoles).filter { $0.teamId == teamId }.map(\.id)
            for consoleId in members { closeConfirmed(consoleId) }
        case .focus(let consoleId): showOnBoard(consoleId)
        case .openMap: fleet.mapOpen = true
        case .openLoops: fleet.loopsOpen = true
        case .handoff(let from, let to): startHandoff(from: from, to: to, orchestrator: id)
        case .deployPreset(let name):
            switch deployPreset(named: name) {
            case .deployed: break
            case .notFound: appendOrchestratorLog(id, .error, "No preset called \(name)")
            }
        case .message(let text):
            guard let location = orchestratorLocation(id) else { return }
            let ws = workspaces[location.workspace]
            deliver(text, to: OrchestratorRouter.linkedMembers(ws.orchestrators[location.position], workspaceId: ws.id,
                                                               fleet: fleetMembers(in: ws.id)), orchestrator: id)
        }
        fleet.revision += 1
    }
}
