// HidroVibe/Fleet/AppModel+FleetHooks.swift
import AppKit
import HidroVibeKit

/// The only places AppModel.swift calls into the fleet features.
extension AppModel {
    /// Finishes reach the loop engine through `ConsoleController.onFinished` (wired in makeSlot), not
    /// from this diff: a restart or Codex `/new` also moves a working card to ready without a turn ending.
    func fleetConsoleChanged(_ controller: ConsoleController, previous: ConsoleState) {
        if let teamId = controller.record.teamId { fleet.teamFrames[teamId]?.updateChip(teamChip(teamId)) }
        fleet.revision += 1
    }

    func fleetConsoleRemoved(_ consoleId: UUID, workspaceId: UUID) {
        guard let index = workspaceIndex(of: workspaceId) else { return }
        for team in workspaces[index].teams { refreshTeam(team.id) }
        var changed = false
        for position in workspaces[index].orchestrators.indices {
            if let linkIndex = workspaces[index].orchestrators[position].linkedConsoleIds.firstIndex(of: consoleId) {
                workspaces[index].orchestrators[position].linkedConsoleIds.remove(at: linkIndex)
                changed = true
            }
        }
        if changed { saver.schedule(workspaces[index]) }
        fleet.revision += 1
    }

    /// Arrange in Grid, Match Selected Size and their Undo / Redo move cards without a drag, so no
    /// `consoleFrameChanged` runs. Every team frame of the shown tab is re-derived from its members
    /// here (and saved): stale frames would otherwise let the next card drag join the wrong team.
    /// Membership never changes here.
    func fleetConsolesRearranged() {
        guard let index = workspaceIndex(of: activeWorkspaceId) else { return }
        for team in workspaces[index].teams { refreshTeam(team.id) }
    }

    func fleetTeamRemoved(_ teamId: UUID, workspaceIndex index: Int) {
        fleet.teamFrames[teamId]?.removeFromSuperview()
        fleet.teamFrames[teamId] = nil
        guard workspaces.indices.contains(index) else { return }
        var changed = false
        for position in workspaces[index].orchestrators.indices {
            if let linkIndex = workspaces[index].orchestrators[position].linkedTeamIds.firstIndex(of: teamId) {
                workspaces[index].orchestrators[position].linkedTeamIds.remove(at: linkIndex)
                changed = true
            }
        }
        if changed { saver.schedule(workspaces[index]) }
    }

    func fleetWorkspaceClosed(_ workspaceId: UUID) {
        if let linking = fleet.linkingOrchestrator, orchestratorLocation(linking) == nil { endLinking() }
        fleet.loopEngine?.removeWorkspace(workspaceId)
        refreshLoopBadge()
        fleet.revision += 1
    }

    func fleetProjectOpened() {
        let dropped = workspaces.map(\.droppedOnLoad).reduce(0, +)
        if dropped > 0 {
            let text = "\(Self.count(dropped, "team, orchestrator or loop", "teams, orchestrators or loops")) from a newer Hektro could not be read and were left out."
            notice = notice.map { "\($0) · \(text)" } ?? text
        }
        fleet.projectToken = UUID()
        startLoops()
        syncFleetViews()
    }

    func fleetProjectClosing() {
        stopLoops()
        liveProjectClosing()
        endLinking()
        for card in fleet.orchestratorCards.values { card.removeFromSuperview() }
        fleet.orchestratorCards = [:]
        for view in fleet.teamFrames.values { view.removeFromSuperview() }
        fleet.teamFrames = [:]
        fleet.composerOpen = false
        fleet.mapOpen = false
        fleet.loopsOpen = false
        fleet.pendingConfirms = [:]
        fleet.thinking = [:]
        fleet.projectToken = UUID() // answers still on their way belong to the project that asked
    }

    /// Frames (and orchestrator cards) for the active workspace only.
    func syncFleetViews() {
        if let linking = fleet.linkingOrchestrator {
            let inActive = orchestratorLocation(linking).map { workspaces[$0.workspace].id == activeWorkspaceId } ?? false
            if !inActive { endLinking() }
        }
        syncTeamFrames()
        syncOrchestratorCards()
        refreshLinkHighlights()
        refreshLoopBadge()
    }
}
