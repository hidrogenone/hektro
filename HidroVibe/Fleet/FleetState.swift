// HidroVibe/Fleet/FleetState.swift
import AppKit
import HidroVibeKit
import Observation

/// A destructive or AI-chosen action waiting for the Confirm click.
struct PendingConfirm {
    var actions: [ValidatedAction]
    var summary: String
    var expires: Date
    /// The workspace the orchestrator was in when the command ran.
    var workspaceId: UUID
}

/// UI state of teams, loops and orchestrators, owned by AppModel (`model.fleet`).
@Observable
@MainActor
final class FleetState {
    var composerOpen = false
    var mapOpen = false
    var loopsOpen = false
    /// The "N live" list under the top bar's pill.
    var liveOpen = false
    /// The console the board was zoomed on from that list; its caption shows until a pan or zoom by hand.
    var liveFocus: UUID?
    /// console id → the last thing it was asked (`LiveCaption`), refreshed while the list or a caption shows.
    var liveTasks: [UUID: String] = [:]
    @ObservationIgnored var liveTicker: Task<Void, Never>?
    /// Tells a ticker that is ending whether the handle above is still its own.
    @ObservationIgnored var liveTickerId = UUID()
    @ObservationIgnored let liveCaptions = LiveCaptionCache()
    /// The camera before the zoom, so the caption's × goes back to it (same workspace only).
    @ObservationIgnored var liveReturn: (workspaceId: UUID, zoom: CGFloat, center: CGPoint)?
    /// Bumped on every console, team, orchestrator or loop change, so SwiftUI panels re-read the model.
    var revision = 0
    /// Enabled loops in the active workspace (the rail badge).
    var enabledLoops = 0
    @ObservationIgnored var loopEngine: LoopEngine?
    @ObservationIgnored var loopTimer: Timer?
    @ObservationIgnored var teamFrames: [UUID: TeamFrameView] = [:]
    @ObservationIgnored var orchestratorCards: [UUID: OrchestratorCardView] = [:]
    /// The orchestrator in link mode: clicks on cards and team chips link or unlink instead of selecting.
    var linkingOrchestrator: UUID?
    /// Orchestrators waiting for the Confirm click, and those waiting for the brain's answer: orchestrator
    /// id → the token of its request in flight. A late answer acts only while its token is still the one here.
    var pendingConfirms: [UUID: PendingConfirm] = [:]
    var thinking: [UUID: UUID] = [:]
    /// New on every project open and close: work started in one project (a handoff brief) never lands in
    /// the next one, even when it reopens the same consoles with the same ids.
    @ObservationIgnored var projectToken = UUID()
}
