// HidroVibe/Fleet/AppModel+Live.swift
import AppKit
import HidroVibeKit

/// One row of the "N live" list: a running console and what it was last asked to do.
struct LiveRow: Identifiable, Equatable {
    var member: FleetMember
    var workspaceName: String
    /// `LiveCaption`: the last prompt, on one line. Nil for a shell or a console nobody has asked anything yet.
    var task: String?
    var id: UUID { member.id }

    /// "Working", "Waiting on you", "Idle", "Paused".
    var stateTitle: String { member.isPaused ? "Paused" : FleetSummary.category(member).title }
    /// The line under the name, and under the terminal once it is zoomed on.
    var taskText: String { task ?? (member.agent == .zsh ? "Shell" : "Nothing asked yet") }
}

/// The "N live" pill (top bar): click it to see every running console, click one to zoom the board on
/// that terminal alone, with a line under it saying what it is working on.
extension AppModel {
    /// Every running console of the project, all workspaces, in board order.
    func liveRows() -> [LiveRow] {
        fleetMembers().filter(\.isRunning).map { member in
            LiveRow(member: member, workspaceName: workspaces.first { $0.id == member.workspaceId }?.name ?? "",
                    task: fleet.liveTasks[member.id])
        }
    }

    /// The console the board is zoomed on from the live list, while it is still on the board.
    var liveFocusRow: LiveRow? {
        guard let id = fleet.liveFocus, let controller = slots[id]?.controller,
              let member = fleetMembers().first(where: { $0.id == id }) else { return nil }
        return LiveRow(member: member, workspaceName: "", task: fleet.liveTasks[controller.record.id])
    }

    func setLiveOpen(_ open: Bool) {
        guard fleet.liveOpen != open else { return }
        fleet.liveOpen = open
        if open { startLiveTicker() }
    }

    /// Zooms the board on one terminal alone (its workspace is shown first), gives it the keyboard and
    /// shows what it is working on under it. Any pan or zoom by hand ends it.
    func zoomToConsole(_ id: UUID) {
        guard let slot = slots[id] else { return }
        fleet.liveOpen = false
        if slot.workspaceId != activeWorkspaceId { switchWorkspace(slot.workspaceId) }
        // A second zoom from the list keeps the first overview to go back to.
        if fleet.liveFocus == nil || fleet.liveReturn?.workspaceId != slot.workspaceId {
            fleet.liveReturn = (slot.workspaceId, board.scrollView.zoom, board.scrollView.boardCenter)
        }
        let back = fleet.liveReturn
        board.scrollView.fitAll(boardRects: [slot.card.boardFrame])
        fleet.liveReturn = back
        board.focus(slot.card)
        fleet.liveFocus = id
        startLiveTicker()
    }

    /// Ends the caption where the camera is (a pan or zoom by hand, Fit all, a workspace switch).
    func clearLiveFocus() {
        fleet.liveReturn = nil
        guard fleet.liveFocus != nil else { return }
        fleet.liveFocus = nil
    }

    /// The caption's ×: ends it and puts the camera back where it was before the zoom.
    func dismissLiveFocus() {
        let back = fleet.liveReturn
        clearLiveFocus()
        guard let back, back.workspaceId == activeWorkspaceId else { return }
        board.scrollView.zoom = back.zoom
        board.scrollView.boardCenter = back.center
    }

    /// Reads the conversations of the running consoles off the main thread and publishes their last
    /// prompts. `claudeProjectsDir` is where this copy looks for Claude transcripts.
    func refreshLiveTasks() async {
        // Every console still on the board: one that exits while zoomed on keeps its last task.
        let sources = slots.values.map { slot in
            (id: slot.controller.record.id, agent: slot.controller.record.agent,
             session: slot.controller.status.sessionId ?? slot.controller.record.sessionId)
        }
        let projects = Self.claudeProjectsDir
        let token = fleet.projectToken
        let cache = fleet.liveCaptions
        let tasks = await Task.detached(priority: .utility) { () -> [UUID: String] in
            var found: [UUID: String] = [:]
            for source in sources {
                found[source.id] = cache.caption(agent: source.agent, sessionId: source.session, claudeProjectsDir: projects)
            }
            return found
        }.value
        guard token == fleet.projectToken else { return } // the project changed while reading
        if tasks != fleet.liveTasks { fleet.liveTasks = tasks }
        if let focus = fleet.liveFocus, slots[focus] == nil { fleet.liveFocus = nil } // its card was closed
    }

    /// Keeps the captions current (every 2 s) while the list is open or a terminal is zoomed on; idle otherwise.
    private func startLiveTicker() {
        guard fleet.liveTicker == nil else { return }
        let id = UUID()
        fleet.liveTickerId = id
        fleet.liveTicker = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.fleet.liveOpen || self.fleet.liveFocus != nil {
                await self.refreshLiveTasks()
                try? await Task.sleep(for: .seconds(2))
            }
            // A ticker cancelled by a project close must not clear the handle of the one started after it.
            if let self, self.fleet.liveTickerId == id { self.fleet.liveTicker = nil }
        }
    }

    func liveProjectClosing() {
        fleet.liveTicker?.cancel()
        fleet.liveTicker = nil
        fleet.liveOpen = false
        fleet.liveFocus = nil
        fleet.liveReturn = nil
        fleet.liveTasks = [:]
    }
}
