// HidroVibe/Fleet/AppModel+Teams.swift
import AppKit
import HidroVibeKit

extension AppModel {
    // MARK: Snapshot

    /// Every live console as plain values, in board order (engines and panels read these).
    func fleetMembers(in workspaceId: UUID? = nil) -> [FleetMember] {
        workspaces.flatMap { workspace -> [FleetMember] in
            guard workspaceId == nil || workspace.id == workspaceId else { return [] }
            return workspace.consoles.compactMap { record in
                guard let controller = slots[record.id]?.controller else { return nil }
                return FleetMember(id: record.id, name: controller.record.name, agent: record.agent,
                                   workspaceId: workspace.id, teamId: controller.record.teamId,
                                   state: controller.status.state, stateSince: controller.stateChangedAt,
                                   isRunning: controller.isRunning, isPaused: controller.isPaused,
                                   resumePending: resumeOffers[record.id] != nil,
                                   hasUnsentDraft: controller.hasUnsentDraft)
            }
        }
    }

    func workspaceIndex(of id: UUID?) -> Int? {
        guard let id else { return nil }
        return workspaces.firstIndex { $0.id == id }
    }

    /// The workspace index and position of a team, wherever it lives.
    func teamLocation(_ teamId: UUID) -> (workspace: Int, position: Int)? {
        for (index, workspace) in workspaces.enumerated() {
            if let position = workspace.teams.firstIndex(where: { $0.id == teamId }) { return (index, position) }
        }
        return nil
    }

    // MARK: Spawn

    /// Launches a team as one block: frame first, consoles started 200 ms apart, camera fits it.
    /// Nil when nothing started.
    @discardableResult
    func spawnTeam(_ request: TeamRequest, in workspaceId: UUID? = nil) -> UUID? {
        guard let projectPath, let index = workspaceIndex(of: workspaceId ?? activeWorkspaceId) else { return nil }
        let workspaceId = workspaces[index].id
        let shown = workspaceId == activeWorkspaceId
        let plan = TeamPlanner.plan(request, workspace: workspaces[index], around: board.scrollView.boardCenter,
                                    clear: shown ? board.scrollView.clearBoardRect : nil, cwd: projectPath,
                                    dotPalette: Self.dotPalette, now: Date())
        let consoles = plan.consoles.map { stampedForNewConsole($0, .defaultAccount, practice: isPractice) }
        workspaces[index].teams.append(plan.team)
        workspaces[index].consoles.append(contentsOf: consoles)
        if shown { syncTeamFrames() }
        for (offset, record) in consoles.enumerated() {
            let slot = makeSlot(record: record, workspaceId: workspaceId)
            sizePTYFromCard(slot)
            let id = record.id
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(200 * offset))
                guard let self, let live = self.slots[id] else { return } // closed before its turn
                live.controller.start(.fresh)
            }
        }
        saver.schedule(workspaces[index])
        if shown { board.scrollView.fitAll(boardRects: [plan.team.frame.cgRect]) }
        refreshCounts()
        fleet.revision += 1
        return plan.team.id
    }

    /// One more console in a team, placed right of its members.
    func addConsole(toTeam teamId: UUID, agent: AgentKind) {
        guard let projectPath, let location = teamLocation(teamId) else { return }
        let index = location.workspace
        let members = workspaces[index].consoles.filter { $0.teamId == teamId }.map(\.frame.cgRect)
        guard let union = members.dropFirst().reduce(members.first, { $0?.union($1) }) else { return }
        let rect = BoardBounds.clamp(card: CGRect(origin: CGPoint(x: union.maxX + TeamLayout.gap, y: union.minY),
                                                  size: CardGeometry.defaultSize))
        var record = ConsoleRecord(
            id: UUID(), agent: agent, name: NameAllocator.next(existing: workspaces[index].consoles.map(\.name)),
            colorDot: Self.dotPalette[workspaces[index].consoles.count % Self.dotPalette.count], frame: BoardRect(rect),
            cwd: projectPath, sessionId: nil, permissionMode: nil, createdAt: Date(), lastState: .ready)
        record.teamId = teamId
        record = stampedForNewConsole(record, .defaultAccount, practice: isPractice)
        workspaces[index].consoles.append(record)
        let slot = makeSlot(record: record, workspaceId: workspaces[index].id)
        sizePTYFromCard(slot)
        slot.controller.start(.fresh)
        refreshTeam(teamId)
        refreshCounts()
    }

    // MARK: Frames

    /// Frame views for the active workspace's teams; frames of other workspaces leave the canvas.
    func syncTeamFrames() {
        let teams = activeWorkspace?.teams ?? []
        let wanted = Set(teams.map(\.id))
        for (id, view) in fleet.teamFrames where !wanted.contains(id) {
            view.removeFromSuperview()
            fleet.teamFrames[id] = nil
        }
        for team in teams {
            let view = fleet.teamFrames[team.id] ?? makeTeamFrame(team.id)
            view.boardFrame = team.frame.cgRect
            view.update(tint: Self.color(hex: team.role.tintHex), chip: teamChip(team.id))
            if view.superview == nil { board.scrollView.canvas.addSubview(view, positioned: .below, relativeTo: nil) }
        }
    }

    private func makeTeamFrame(_ teamId: UUID) -> TeamFrameView {
        let view = TeamFrameView()
        view.onDrag = { [weak self] delta in self?.dragTeam(teamId, by: delta) }
        view.onDragEnded = { [weak self] in self?.finishTeamDrag(teamId) }
        view.onMenu = { [weak self] action in self?.teamMenu(teamId, action) }
        fleet.teamFrames[teamId] = view
        return view
    }

    func teamChip(_ teamId: UUID) -> String {
        guard let location = teamLocation(teamId) else { return "" }
        let team = workspaces[location.workspace].teams[location.position]
        let members = fleetMembers(in: workspaces[location.workspace].id).filter { $0.teamId == teamId }
        let pausedIdle = members.filter { $0.isPaused && $0.state == .ready }.count
        return TeamLayout.chipText(name: team.name, states: members.map(\.state), paused: pausedIdle)
    }

    /// Recomputes a team's frame from its members; a team left with no members is removed.
    func refreshTeam(_ teamId: UUID) {
        guard let location = teamLocation(teamId) else { return }
        let index = location.workspace
        let members = workspaces[index].consoles.filter { $0.teamId == teamId }
            .map { slots[$0.id]?.card.boardFrame ?? $0.frame.cgRect }
        if let frame = TeamLayout.frame(around: members) {
            workspaces[index].teams[location.position].frame = workspaces[index].teams[location.position].frame.moved(to: frame)
        } else {
            workspaces[index].teams.remove(at: location.position)
            fleetTeamRemoved(teamId, workspaceIndex: index)
        }
        saver.schedule(workspaces[index])
        if workspaces[index].id == activeWorkspaceId { syncTeamFrames() }
        fleet.revision += 1
    }

    // MARK: Moving

    func dragTeam(_ teamId: UUID, by delta: CGVector) {
        for slot in slots.values where slot.controller.record.teamId == teamId && slot.card.superview != nil {
            slot.card.frame = slot.card.frame.offsetBy(dx: delta.dx, dy: delta.dy)
        }
        if let view = fleet.teamFrames[teamId] { view.frame = view.frame.offsetBy(dx: delta.dx, dy: delta.dy) }
    }

    func finishTeamDrag(_ teamId: UUID) {
        for slot in slots.values where slot.controller.record.teamId == teamId {
            slot.controller.move(to: BoardRect(slot.card.clampToBoard()))
        }
        refreshTeam(teamId)
    }

    /// After a card drag: it joins the team whose frame holds its centre, or leaves its own team when
    /// dropped outside it. After a resize it stays where it is. Frames follow either way.
    func consoleFrameChanged(_ consoleId: UUID, endedDrag: Bool) {
        guard let slot = slots[consoleId], let index = workspaceIndex(of: slot.workspaceId) else { return }
        let old = slot.controller.record.teamId
        var new = old
        if endedDrag {
            let card = slot.card.boardFrame
            let center = CGPoint(x: card.midX, y: card.midY)
            let ownFrame = workspaces[index].teams.first { $0.id == old }?.frame.cgRect
            if ownFrame?.contains(center) != true {
                let others = workspaces[index].teams.filter { $0.id != old }.map { (id: $0.id, frame: $0.frame.cgRect) }
                new = TeamLayout.team(containing: card, frames: others)
            }
            if new != old { slot.controller.setTeam(new) }
        }
        if let old { refreshTeam(old) }
        if let new, new != old { refreshTeam(new) }
    }

    // MARK: Team menu

    func teamMenu(_ teamId: UUID, _ action: TeamFrameView.MenuAction) {
        guard let location = teamLocation(teamId) else { return }
        let index = location.workspace
        let memberIds = workspaces[index].consoles.filter { $0.teamId == teamId }.map(\.id)
        switch action {
        case .rename: promptRenameTeam(teamId)
        case .addClaude: addConsole(toTeam: teamId, agent: .claude)
        case .addCodex: addConsole(toTeam: teamId, agent: .codex)
        case .fit: board.scrollView.fitAll(boardRects: [workspaces[index].teams[location.position].frame.cgRect])
        case .pause: pauseConsoles(memberIds)
        case .resume: unpauseConsoles(memberIds)
        case .ungroup:
            for id in memberIds { slots[id]?.controller.setTeam(nil) }
            refreshTeam(teamId)
        case .close:
            let name = workspaces[index].teams[location.position].name
            _ = stopConsoles(memberIds, message: "Close the team \(name) and its \(Self.count(memberIds.count, "console", "consoles"))?")
        }
    }

    func promptRenameTeam(_ teamId: UUID) {
        guard let location = teamLocation(teamId) else { return }
        let alert = NSAlert()
        alert.messageText = "Rename team"
        let field = NSTextField(string: workspaces[location.workspace].teams[location.position].name)
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let again = teamLocation(teamId) else { return }
        workspaces[again.workspace].teams[again.position].name = name
        saver.schedule(workspaces[again.workspace])
        syncTeamFrames()
        fleet.revision += 1
    }

    // MARK: Pause, resume, stop

    func pauseConsoles(_ ids: [UUID]) {
        for id in ids { slots[id]?.controller.pause() }
        fleet.revision += 1
    }

    func unpauseConsoles(_ ids: [UUID]) {
        for id in ids { slots[id]?.controller.unpause() }
        fleet.revision += 1
    }

    /// Closes consoles after ONE confirm (default Cancel, K2). False when cancelled or nothing to stop.
    @discardableResult
    func stopConsoles(_ ids: [UUID], message: String? = nil) -> Bool {
        let live = ids.filter { slots[$0] != nil }
        guard !live.isEmpty else { return false }
        let text = message ?? "Stop \(Self.count(live.count, "console", "consoles"))? Their processes will end."
        guard confirm(text, ok: "Stop") else { return false }
        for id in live { closeConfirmed(id) }
        return true
    }

    private var activeConsoleIds: [UUID] { activeWorkspace?.consoles.map(\.id) ?? [] }
    func pauseAll() { pauseConsoles(activeConsoleIds) }
    func resumeAll() { unpauseConsoles(activeConsoleIds) }
    func stopAll() { stopConsoles(activeConsoleIds) }

    /// Brings a console into view and gives it the keyboard (map double-click, "Show on board", brain focus).
    func showOnBoard(_ consoleId: UUID) {
        guard let slot = slots[consoleId] else { return }
        if slot.workspaceId != activeWorkspaceId { switchWorkspace(slot.workspaceId) }
        board.scrollView.fitAll(boardRects: [slot.card.boardFrame])
        board.focus(slot.card)
    }
}
