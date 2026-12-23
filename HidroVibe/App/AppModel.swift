import AppKit
import Darwin
import HidroVibeKit
import Observation
import OSLog
import UserNotifications

enum AppSettings {
    static let allowClaudeBypassKey = "allowClaudeBypass"
    static let allowCodexYoloKey = "allowCodexYolo"
    /// Where the toggles live: the store the Settings window's @AppStorage uses (`.defaultAppStorage`),
    /// i.e. the isolated suite in an HV_DATA_DIR run, else `.standard`.
    // UserDefaults is thread-safe (Apple docs) but not marked Sendable; this is set once and only read.
    nonisolated(unsafe) static let defaults = PreferencesStorage.suite()
    static var allowClaudeBypass: Bool { defaults.bool(forKey: allowClaudeBypassKey) }
    static var allowCodexYolo: Bool { defaults.bool(forKey: allowCodexYoloKey) }
    static let brainAgentKey = "brainAgent"
    static var brainAgent: BrainAgent { BrainAgent(rawValue: defaults.string(forKey: brainAgentKey) ?? "") ?? .claude }

    /// The auto-approve opt-in for `agent`: read at every launch, so a toggle applies to the next start.
    @Sendable static func allowsAutoApprove(_ agent: AgentKind) -> Bool {
        switch agent {
        case .claude: allowClaudeBypass
        case .codex: allowCodexYolo
        case .zsh: false
        }
    }
}

/// A live console: its controller, its card and the workspace it belongs to.
@MainActor
struct ConsoleSlot {
    let controller: ConsoleController
    let card: ConsoleCardView
    let host: TerminalHost
    var workspaceId: UUID
}

@Observable
@MainActor
final class AppModel {
    let store: WorkspaceStore
    let board = BoardController()
    /// The practice board's throwaway folder; nil for the real board.
    let practice: PracticeSandbox?
    /// Practice consoles' spawner, kept to reach a console's script (the Codex request).
    @ObservationIgnored let practiceSpawner: ScriptedPTYSpawner?
    @ObservationIgnored private let spawner: any PTYSpawning
    /// What the user does on this board, for the coach (practice) or the tips (real board).
    @ObservationIgnored var onSignal: ((BoardSignal) -> Void)?
    /// The Claude accounts consoles can run on. Main is the existing sign-in.
    let claudeAccounts: ClaudeAccountsModel
    /// Test seam for "Continue on": whether a session id has a conversation on disk.
    @ObservationIgnored var transcriptExistsOverride: ((String) -> Bool)?
    /// The last StopFailure kind each console's card reacted to (limit toast, token notice).
    @ObservationIgnored var lastStopFailures: [UUID: StopFailureKind] = [:]
    private(set) var projectPath: String?
    var workspaces: [Workspace] = []
    var activeWorkspaceId: UUID?
    private(set) var liveCount = 0
    private(set) var needsYouCount = 0
    private(set) var zoomPercent = 100
    var notice: String?
    /// Claude usage per account from the consoles' status lines; empty until the first one.
    var usage = UsageBook()
    /// Where `usage` is saved; nil until `loadUsage()`, so a practice board or a copy that hands over saves nothing.
    @ObservationIgnored var usageRoot: URL?
    /// console id → conversation offered by "Continue where you left off?".
    /// Mirrors the unanswered `ConsoleRecord.resumeSessionId`s of this launch.
    var resumeOffers: [UUID: String] = [:]
    /// Sub-project 2 UI state: teams, orchestrators, map, loops (HidroVibe/Fleet).
    let fleet = FleetState()
    /// Practice exercise 6: at least one offer was accepted since the offers were made, so the last
    /// one going away (accept, or decline after an accept) counts as "resumed". Declining all never does.
    @ObservationIgnored private var acceptedSinceOffers = false

    // Internal for the AppModel+Fleet extensions.
    @ObservationIgnored var slots: [UUID: ConsoleSlot] = [:]
    @ObservationIgnored private var relay: HookRelayServer?
    @ObservationIgnored private let matcher = RolloutMatcher()
    /// Processes sent SIGHUP that have not exited yet, kept past their card so ⌘Q can kill them (process/F2).
    @ObservationIgnored private let retiring = RetiringProcesses()
    /// Another Hektro owns this data folder: this copy hands over and quits, and opens nothing (S3, P4).
    @ObservationIgnored private(set) var handingOver = false
    /// Login-shell PATH. Resolved off the main thread at bootstrap (it can take up to
    /// 5 s); nil until then, and no console is created before it is known.
    @ObservationIgnored private var searchPath: String?
    @ObservationIgnored private var searchPathTask: Task<String, Never>?
    /// A project asked for while the PATH was still resolving; the latest request wins.
    @ObservationIgnored private var pendingProject: String?
    @ObservationIgnored private var bootstrapped = false
    @ObservationIgnored private let statusLog = Logger(subsystem: AppModel.logSubsystem, category: "status")
    @ObservationIgnored var saver: DebouncedSaver!

    /// os.Logger subsystem; Console.app and `log stream --predicate 'subsystem == "com.hidrogenone.Hektro"'` read it.
    nonisolated static let logSubsystem = "com.hidrogenone.Hektro"

    /// The store on the default data folder. Moves an older `Hydrion` (or `HidroVibe`) folder across once (a
    /// rename); if that fails the old folder is used for this launch and the reason goes to the log.
    /// `HV_DATA_DIR` skips the move.
    nonisolated static func defaultStore() -> WorkspaceStore {
        let log = Logger(subsystem: logSubsystem, category: "storage")
        let root = WorkspaceStore.resolveRoot { error in
            log.error("Couldn't move the legacy data folder (Hydrion or HidroVibe) to Hektro; using the old folder for this launch: \(error.localizedDescription, privacy: .public)")
        }
        return WorkspaceStore(root: root)
    }

    /// Console identity dots. No purple entry (it would read as the selection accent); the lime replaced
    /// `#b07cf0` and is the farthest of all from the accent, the other dots and the agent borders.
    static let dotPalette = ["#e8a33c", "#e85d75", "#4cc38a", "#5b9cf6", "#a3cf4a", "#3fc7c7", "#f07c4c", "#c9c9c9"] // theme-audit: allow (card dot colours are user data, not theme)

    init(store: WorkspaceStore = AppModel.defaultStore(), practice: PracticeSandbox? = nil,
         spawner: (any PTYSpawning)? = nil,
         claudeAccounts: ClaudeAccountsModel? = nil) {
        self.store = store
        self.practice = practice
        self.claudeAccounts = claudeAccounts ?? .live(root: store.root)
        if let practice {
            precondition(store.root.standardizedFileURL.path.hasPrefix(practice.root.standardizedFileURL.path),
                         "a practice board's store must live in its sandbox")
            searchPath = practice.binDirectory.path // no caller order can trigger a login-shell lookup
        }
        if practice != nil {
            let scripted = ScriptedPTYSpawner()
            practiceSpawner = scripted
            self.spawner = scripted
        } else {
            practiceSpawner = nil
            self.spawner = spawner ?? RealPTYSpawner()
        }
        saver = DebouncedSaver { [weak self] workspace in
            do { try self?.store.save(workspace) } catch { self?.notice = "Couldn't save \(workspace.name): \(error.localizedDescription)" }
        }
        self.claudeAccounts.onChange = { [weak self] in self?.refreshAccountLabels() }
    }

    /// The practice board: the same board and cards, scripted consoles, a throwaway folder.
    static func practiceModel(_ sandbox: PracticeSandbox) -> AppModel {
        AppModel(store: WorkspaceStore(root: sandbox.dataRoot), practice: sandbox)
    }

    var isHandingOver: Bool { handingOver }
    var isPractice: Bool { practice != nil }

    var activeWorkspace: Workspace? { workspaces.first { $0.id == activeWorkspaceId } }

    // MARK: Startup

    func bootstrap() {
        guard !bootstrapped else { return }
        bootstrapped = true
        if let practice {
            // No hook relay, no hand-over, no login-shell lookup: nothing on a practice board starts a process.
            searchPath = practice.binDirectory.path
            installBoardCallbacks()
            return
        }
        // A write to a socket or pipe whose reader is gone (hook relay wake pipe, a PTY) must
        // return EPIPE, not kill the app. exec keeps SIG_IGN, so children would inherit this: console
        // children get default signal handling only because PTYProcess.spawn resets every signal to
        // SIG_DFL between fork and exec (do not remove that loop). Foundation's Process, used for the
        // login-shell PATH lookup, resets them too.
        signal(SIGPIPE, SIG_IGN)
        try? FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        // The Claude settings file is written only once this copy owns the socket (process/F3).
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/hv-hook").path
        let ownerStatusLine = ClaudeStatusLineSettings.read(ClaudeStatusLineSettings.userSettingsURL())
        let started = HookStartup.start(store: store, hookBinaryPath: helper, ownerStatusLine: ownerStatusLine,
                                        onMessage: { [weak self] message in
            Task { @MainActor [weak self] in self?.slots[message.consoleId]?.controller.receiveHook(message.event) }
        }, onStatus: { [weak self] message in
            Task { @MainActor [weak self] in self?.receiveStatusLine(message) }
        })
        switch started.outcome {
        case .running(let relay):
            self.relay = relay
        case .alreadyRunning:
            handOverToRunningInstance() // before any project opens or any console starts
            return
        case .failed(let error):
            notice = "Status hooks are off: \(error.localizedDescription)"
        }
        if let error = started.settingsError {
            notice = "Couldn't write Claude hook settings: \(error.localizedDescription)"
        }
        loadUsage() // before any console starts: consoles wait for the PATH below
        startResolvingSearchPath()

        installBoardCallbacks()

        if let path = ProcessInfo.processInfo.environment["HV_OPEN_PROJECT"], !path.isEmpty {
            openProject(path) // waits for the PATH without blocking the main thread
        }
    }

    /// Internal, not private: unhosted model checks never call `bootstrap()` and install these themselves.
    func installBoardCallbacks() {
        board.scrollView.onCameraChange = { [weak self] in self?.cameraChanged() }
        // "Typing starts fresh": real typing into a card answers its offer with No, and clears a target
        // a failed resume left behind. BoardController calls this only for printable keys, Return and
        // Backspace — not ⌘ shortcuts, Esc or arrows.
        board.onUserTyped = { [weak self] card in
            guard let self, let slot = self.slots.first(where: { $0.value.card === card }) else { return }
            card.hideNotice() // typing dismisses the card's tip
            if ResumePlanner.shouldDeclineOnTyping(hasPendingOffer: self.resumeOffers[slot.key] != nil,
                                                   resumeTarget: slot.value.controller.record.resumeSessionId) {
                self.declineResume(slot.key)
            }
        }
        board.scrollView.onUserGesture = { [weak self] gesture in
            self?.clearLiveFocus() // the camera left the terminal the live list zoomed on
            self?.onSignal?(gesture == .pan ? .panned : .zoomed)
        }
    }

    /// One Hektro per data folder (S3, P4). A second copy on the same folder would share console ids,
    /// hook routing and workspace files with the first: bring the first one forward and quit. A copy
    /// with its own `HV_DATA_DIR` has its own socket and never gets here.
    private func handOverToRunningInstance() {
        handingOver = true
        let me = ProcessInfo.processInfo.processIdentifier
        let sameBundle = Bundle.main.bundleIdentifier
            .map { NSRunningApplication.runningApplications(withBundleIdentifier: $0).map(\.processIdentifier) } ?? []
        let owner = HookRelayServer.ownerPid(socketPath: store.socketURL.path)
        if let pid = InstanceGuard.appToActivate(socketOwner: owner, sameBundle: sameBundle, me: me),
           let other = NSRunningApplication(processIdentifier: pid) {
            NSApp.yieldActivation(to: other)
            other.activate()
        } else {
            let alert = NSAlert()
            alert.messageText = "Hektro is already running."
            alert.runModal()
        }
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    @discardableResult
    private func startResolvingSearchPath() -> Task<String, Never> {
        if let searchPathTask { return searchPathTask }
        let task = Task.detached(priority: .userInitiated) { ShellEnvironment.searchPath() }
        searchPathTask = task
        return task
    }

    private func resolvedSearchPath() async -> String {
        if let searchPath { return searchPath }
        let path = await startResolvingSearchPath().value
        searchPath = path
        return path
    }

    /// The login-shell PATH for background tools (brain, goal checks); empty until resolved.
    var resolvedPATHForTools: String { searchPath ?? "" }

    /// The login-shell PATH, waiting for it while it is still being resolved (and starting the lookup if
    /// nothing has yet). The token sign-in in Settings must not start `claude` with an empty PATH.
    func loginSearchPath() async -> String { await resolvedSearchPath() }

    private var consoleEnvironment: ConsoleEnvironment {
        if let practice { return practice.consoleEnvironment(base: ProcessInfo.processInfo.environment) }
        let env = ProcessInfo.processInfo.environment
        // HV_CLAUDE_BIN / HV_CODEX_BIN: absolute paths to stand-in agents, for manual and UI checks.
        // Without a running relay the consoles get no socket at all, so hv-hook stays silent.
        return ConsoleEnvironment(socketPath: relay == nil ? "" : store.socketURL.path,
                                  claudeSettingsPath: store.claudeSettingsURL.path,
                                  baseEnvironment: env, searchPath: searchPath ?? "",
                                  claudeProjectsDir: Self.claudeProjectsDir,
                                  claudeBinary: env["HV_CLAUDE_BIN"] ?? "claude",
                                  codexBinary: env["HV_CODEX_BIN"] ?? "codex",
                                  allowsAutoApprove: AppSettings.allowsAutoApprove,
                                  claudeCredential: { [store = claudeAccounts.store] id in store.lookup(id) },
                                  ownerStatusLine: { [userSettings = ClaudeStatusLineSettings.userSettingsURL(environment: env)] cwd in
                                      ClaudeStatusLineSettings.resolve(cwd: cwd, userSettingsURL: userSettings)
                                  })
    }

    /// Where Claude transcripts are looked for. HV_CLAUDE_PROJECTS_DIR overrides it for manual and UI checks.
    nonisolated static var claudeProjectsDir: URL {
        ProcessInfo.processInfo.environment["HV_CLAUDE_PROJECTS_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? TranscriptLocator.defaultClaudeProjectsDir
    }

    /// Offers are only made for conversations that still exist on disk.
    private nonisolated static func hasTranscript(_ agent: AgentKind, _ sessionId: String) -> Bool {
        TranscriptLocator.hasTranscript(agent: agent, sessionId: sessionId, claudeProjectsDir: claudeProjectsDir)
    }

    /// Practice consoles have no transcript on disk; their conversation is the script.
    func hasTranscript(_ agent: AgentKind, _ sessionId: String) -> Bool {
        if let transcriptExistsOverride { return transcriptExistsOverride(sessionId) }
        return isPractice || Self.hasTranscript(agent, sessionId)
    }

    /// A new console's record with its Claude account: stamped once, here; never on a practice board.
    func stampedForNewConsole(_ record: ConsoleRecord, _ selection: ClaudeAccountSelection, practice: Bool) -> ConsoleRecord {
        record.withClaudeAccount(practice ? nil : claudeAccounts.resolve(selection))
    }

    // MARK: Projects and workspaces

    func openProject(_ path: String) {
        guard !handingOver else { return }
        guard searchPath != nil else {
            // Consoles need the login-shell PATH, which is still being resolved off the main
            // thread: open the project as soon as it is known. The launcher stays responsive.
            pendingProject = path
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.resolvedSearchPath()
                guard self.pendingProject == path else { return }
                self.pendingProject = nil
                self.openProject(path)
            }
            return
        }
        pendingProject = nil
        guard closeProject() else { return }
        projectPath = path
        store.touchProject(path: path)
        let loaded = store.loadWorkspaces(projectPath: path)
        if !loaded.quarantined.isEmpty {
            notice = "A damaged workspace file was set aside: \(loaded.quarantined.map(\.lastPathComponent).joined(separator: ", "))"
        }
        let unique = Self.withoutDuplicates(loaded.workspaces)
        if !unique.skipped.isEmpty {
            let skipped = "Skipped duplicates (a copied workspace file?): \(unique.skipped.joined(separator: ", "))"
            notice = notice.map { "\($0) · \(skipped)" } ?? skipped // keep a quarantine notice next to it
        }
        workspaces = unique.workspaces.isEmpty ? [Workspace.new(name: "Workspace 1", projectPath: path)] : unique.workspaces
        resumeOffers = workspaces.reduce(into: [:]) { offers, workspace in
            offers.merge(ResumePlanner.offers(for: workspace, hasTranscript: hasTranscript)) { first, _ in first }
        }
        acceptedSinceOffers = false
        for workspace in workspaces {
            for record in workspace.consoles { makeSlot(record: record, workspaceId: workspace.id) }
        }
        // The tab that was active last time, if it still exists.
        switchWorkspace(WorkspaceSelection.initial(workspaces, remembered: store.lastWorkspaceId(projectPath: path)) ?? workspaces[0].id)
        for slot in slots.values { startRestored(slot) }
        fleetProjectOpened()
        refreshCounts()
        if !resumeOffers.isEmpty { onSignal?(.resumeOffered(count: resumeOffers.count)) }
    }

    /// Keeps one workspace per id (the most recently saved: a Finder copy stops being saved, the
    /// original does not) and one console per id across all workspaces (a workspace file duplicated
    /// in Finder). Two records with one id would share one slot: the second card would overwrite the
    /// first in `slots` and leave an orphan on the board.
    static func withoutDuplicates(_ loaded: [Workspace]) -> (workspaces: [Workspace], skipped: [String]) {
        var chosen: [UUID: Int] = [:] // workspace id → index of its most recently saved copy
        for (index, workspace) in loaded.enumerated() {
            if let current = chosen[workspace.id], loaded[current].savedAt >= workspace.savedAt { continue }
            chosen[workspace.id] = index
        }
        var consoleIds = Set<UUID>()
        var kept: [Workspace] = [], skipped: [String] = []
        for (index, var workspace) in loaded.enumerated() {
            guard chosen[workspace.id] == index else { skipped.append(workspace.name); continue }
            workspace.consoles = workspace.consoles.filter { record in
                if consoleIds.insert(record.id).inserted { return true }
                skipped.append(record.name)
                return false
            }
            kept.append(workspace)
        }
        return (kept, skipped)
    }

    /// Restored consoles relaunch fresh, show the banner, and offer their previous conversation.
    /// The offer is written to disk (resumeSessionId) BEFORE the fresh start replaces sessionId, so
    /// quitting again without answering keeps offering the original conversation.
    func startRestored(_ slot: ConsoleSlot) {
        let id = slot.controller.record.id
        let offer = resumeOffers[id]
        slot.controller.setResumeTarget(offer) // nil clears a target whose transcript is gone
        sizePTYFromCard(slot)
        if let banner = ResumePlanner.restoredBanner(for: slot.controller.record.agent) {
            slot.host.printNotice(banner)
            slot.card.showNotice(banner)
        }
        slot.controller.start(.fresh)
        if offer != nil {
            slot.card.showResumeToast(onAccept: { [weak self] in self?.acceptResume(id) },
                                      onDismiss: { [weak self] in self?.declineResume(id) })
        }
    }

    // MARK: Resume offers

    /// Yes: relaunch the console on the offered conversation (this also clears resumeSessionId).
    func acceptResume(_ consoleId: UUID) {
        slots[consoleId]?.card.hideResumeToast()
        guard let session = resumeOffers.removeValue(forKey: consoleId), let slot = slots[consoleId] else { return }
        slot.controller.resume(sessionId: session)
        acceptedSinceOffers = true
        signalResumedAllIfDone()
    }

    /// No, ×, real typing or Restart: the fresh session is the one to keep now.
    func declineResume(_ consoleId: UUID) {
        resumeOffers[consoleId] = nil
        slots[consoleId]?.card.hideResumeToast()
        slots[consoleId]?.controller.setResumeTarget(nil)
        signalResumedAllIfDone()
    }

    /// Emits `.resumedAll` once: when no offer is left and at least one was accepted.
    private func signalResumedAllIfDone() {
        guard resumeOffers.isEmpty, acceptedSinceOffers else { return }
        acceptedSinceOffers = false
        onSignal?(.resumedAll)
    }

    func acceptAllResumes() {
        for id in Array(resumeOffers.keys) { acceptResume(id) }
    }

    func declineAllResumes() {
        for id in Array(resumeOffers.keys) { declineResume(id) }
    }

    /// Asks before killing live agents. Returns false if the user cancelled.
    @discardableResult
    func closeProject() -> Bool {
        guard projectPath != nil else { return true }
        // Every live console counts, zsh too: "a live console only dies by an explicit, confirmed action".
        let live = slots.values.filter { $0.controller.isRunning }.count
        if live > 0 && !confirm("\(Self.count(live, "console is", "consoles are")) running. Close the project?", ok: "Close") { return false }
        saver.flush()
        for slot in slots.values { slot.controller.stop(); board.remove(slot.card) }
        fleetProjectClosing()
        slots = [:]
        workspaces = []
        activeWorkspaceId = nil
        projectPath = nil
        resumeOffers = [:]
        refreshCounts()
        return true
    }

    func newWorkspace() {
        guard let projectPath else { return }
        let numbers = workspaces.compactMap { Int($0.name.replacingOccurrences(of: "Workspace ", with: "")) }
        let workspace = Workspace.new(name: "Workspace \((numbers.max() ?? 0) + 1)", projectPath: projectPath)
        workspaces.append(workspace)
        saver.schedule(workspace)
        switchWorkspace(workspace.id)
    }

    func switchWorkspace(_ id: UUID) {
        saver.flush()
        clearLiveFocus()
        activeWorkspaceId = id
        if let projectPath { store.rememberWorkspace(id, projectPath: projectPath) }
        board.show(only: slots.values.filter { $0.workspaceId == id }.map(\.card))
        syncFleetViews()
        if let camera = activeWorkspace?.camera {
            board.scrollView.zoom = camera.zoom
            board.scrollView.boardCenter = CGPoint(x: camera.x, y: camera.y)
        }
        zoomPercent = Int((board.scrollView.zoom * 100).rounded())
        focusCanvasWhenShown()
    }

    func closeActiveWorkspace() {
        if let id = activeWorkspaceId { closeWorkspace(id) }
    }

    /// Closes any tab (the tab's × or "Close tab" for the active one).
    func closeWorkspace(_ id: UUID) {
        guard let projectPath, let workspace = workspaces.first(where: { $0.id == id }) else { return }
        let members = slots.values.filter { $0.workspaceId == id }
        let live = members.filter { $0.controller.isRunning }.count
        if live > 0 && !confirm("\(Self.count(live, "console is", "consoles are")) running in \(workspace.name). Close it?", ok: "Close") { return }
        for slot in members {
            slot.controller.stop()
            board.remove(slot.card)
            slots[slot.controller.record.id] = nil
            resumeOffers[slot.controller.record.id] = nil // the global toast must not count closed consoles
        }
        saver.discard(id) // a pending write must not bring the deleted file back
        store.delete(workspaceId: id, projectPath: projectPath)
        fleetWorkspaceClosed(id)
        workspaces.removeAll { $0.id == id }
        if workspaces.isEmpty {
            let fresh = Workspace.new(name: "Workspace 1", projectPath: projectPath)
            workspaces = [fresh]
            saver.schedule(fresh)
        }
        if id == activeWorkspaceId || activeWorkspace == nil { switchWorkspace(workspaces[0].id) }
        refreshCounts()
    }

    /// Renames a tab (double-click it, or right-click ▸ Rename…). A blank name keeps the old one.
    func renameWorkspace(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = workspaces.firstIndex(where: { $0.id == id }),
              workspaces[index].name != name else { return }
        workspaces[index].name = name
        saver.schedule(workspaces[index])
    }

    // MARK: Consoles

    /// A new console in `workspaceId` (the active tab when nil). In the active tab it is placed in
    /// the clear part of the view and takes the keyboard; elsewhere (a duplicate whose tab is not
    /// shown) it is placed beside `near` and the camera is left alone. Returns the new console's id, or nil
    /// when nothing started (no project).
    @discardableResult
    func spawn(_ agent: AgentKind, permission: PermissionMode?, in workspaceId: UUID? = nil, near: CGRect? = nil,
               claudeAccount: ClaudeAccountSelection = .defaultAccount) -> UUID? {
        guard let projectPath, let workspaceId = workspaceId ?? activeWorkspaceId,
              let index = workspaces.firstIndex(where: { $0.id == workspaceId }) else { return nil }
        let shown = workspaceId == activeWorkspaceId
        let names = workspaces[index].consoles.map(\.name)
        let frames = workspaces[index].consoles.map { CGRect(x: $0.frame.x, y: $0.frame.y, width: $0.frame.w, height: $0.frame.h) }
        // Centred in the part of the view no chrome covers, so the title bar is never under the top bar.
        let around = shown ? board.scrollView.boardCenter : CGPoint(x: near?.midX ?? 0, y: near?.midY ?? 0)
        let rect = BoardBounds.clamp(card: CardGeometry.placement(for: ThemeStore.shared.prefs.board.cardSize.size, around: around,
                                                                  avoiding: frames, clear: shown ? board.scrollView.clearBoardRect : nil))
        let record = stampedForNewConsole(ConsoleRecord(
            id: UUID(), agent: agent, name: NameAllocator.next(existing: names),
            colorDot: Self.dotPalette[workspaces[index].consoles.count % Self.dotPalette.count],
            frame: BoardRect(x: rect.minX, y: rect.minY, w: rect.width, h: rect.height),
            cwd: projectPath, sessionId: nil, permissionMode: permission, createdAt: Date(), lastState: .ready),
            claudeAccount, practice: isPractice)
        workspaces[index].consoles.append(record)
        let slot = makeSlot(record: record, workspaceId: workspaceId) // also puts the card on the board
        sizePTYFromCard(slot)
        slot.controller.start(.fresh)
        if shown {
            // A full view leaves only an off-screen slot; the card takes the keyboard, so bring it into view.
            board.scrollView.reveal(boardRect: slot.card.boardFrame)
            board.focus(slot.card)
        }
        saver.schedule(workspaces[index])
        refreshCounts()
        onSignal?(.spawned(record.id, agent, cardsOnBoard: workspaces[index].consoles.count))
        return record.id
    }

    func duplicate(_ consoleId: UUID) {
        guard let slot = slots[consoleId],
              let target = WorkspaceSelection.forDuplicate(sourceWorkspace: slot.workspaceId, active: activeWorkspaceId,
                                                           workspaces: workspaces) else { return }
        // The copy stores the mode it is launched with: no auto-approve while the opt-in is off.
        let agent = slot.controller.record.agent
        spawn(agent, permission: AutoApprove.effective(slot.controller.record.permissionMode,
                                                       allowed: AppSettings.allowsAutoApprove(agent)).mode,
              in: target, near: slot.card.boardFrame,
              claudeAccount: .specific(slot.controller.record.claudeAccountId))
    }

    func restart(_ consoleId: UUID) {
        guard let slot = slots[consoleId] else { return }
        let state = slot.controller.status.state
        if (state == .working || state == .needsYou) && !confirm("Restart \(slot.controller.record.name)? Its current turn will stop.", ok: "Restart") { return }
        declineResume(consoleId) // a restart answers the offer and hides its toast
        slot.controller.start(.fresh)
    }

    func close(_ consoleId: UUID) {
        guard let slot = slots[consoleId] else { return }
        if slot.controller.isRunning && !confirm("Close \(slot.controller.record.name)? The process will stop.", ok: "Close") { return }
        closeConfirmed(consoleId)
    }

    /// Close without asking (the caller already confirmed, e.g. "Stop all").
    func closeConfirmed(_ consoleId: UUID) {
        guard let slot = slots[consoleId] else { return }
        slot.controller.stop()
        board.remove(slot.card)
        slots[consoleId] = nil
        resumeOffers[consoleId] = nil
        lastStopFailures[consoleId] = nil
        if let index = workspaces.firstIndex(where: { $0.id == slot.workspaceId }) {
            workspaces[index].consoles.removeAll { $0.id == consoleId }
            saver.schedule(workspaces[index])
        }
        fleetConsoleRemoved(consoleId, workspaceId: slot.workspaceId)
        refreshCounts()
    }

    /// Gives the PTY the card's real grid before the first launch, so the agent does not draw its
    /// first screen at the controller's 88×26 default and repaint on the first resize.
    func sizePTYFromCard(_ slot: ConsoleSlot) {
        slot.card.needsLayout = true
        slot.card.layoutSubtreeIfNeeded() // sizes the terminal view, which recomputes its grid synchronously
        let grid = slot.host.view.terminalDimensions
        guard grid.cols > 0, grid.rows > 0 else { return }
        slot.controller.resize(PTYSize(cols: UInt16(clamping: grid.cols), rows: UInt16(clamping: grid.rows)))
    }

    @discardableResult
    func makeSlot(record: ConsoleRecord, workspaceId: UUID) -> ConsoleSlot {
        let host = ThemeStore.shared.makeTerminalHost()
        let card = ConsoleCardView(host: host, name: record.name, agent: record.agent,
                                   dotColor: Self.color(hex: record.colorDot))
        card.boardFrame = CGRect(x: record.frame.x, y: record.frame.y, width: record.frame.w, height: record.frame.h)
        let id = record.id
        let controller = ConsoleController(record: record, environment: consoleEnvironment, spawner: spawner,
                                           output: host, matcher: matcher, retiring: retiring)

        host.onInput = { [weak self, weak controller] bytes in
            controller?.userInput(bytes)
            if bytes.contains(0x0D) { self?.onSignal?(.submitted(id)) }
        }
        host.onResize = { [weak controller] size in controller?.resize(size) }
        host.onProgramStatus = { [weak controller] update in controller?.handle(.programStatus(update)) }
        host.onNotification = { [weak controller] note in controller?.handle(.notification(note)) }
        host.onBell = { [weak card] in
            switch ThemeStore.shared.prefs.terminal.bell {
            case .sound: NSSound.beep()
            case .flash: if card?.terminalIsFocused == false { card?.flashBell() }
            case .off: break
            }
        }

        controller.onChange = { [weak self, weak card] controller in
            card?.show(state: controller.status.state, detail: controller.resumeUnavailableReason ?? controller.status.detail,
                       paused: controller.isPaused)
            self?.consoleChanged(controller)
            self?.claudeStatusChanged(controller)
        }
        controller.onNeedsYou = { [weak self] controller in self?.needsYou(controller) }
        controller.onFinished = { [weak self] _ in self?.fleet.loopEngine?.consoleStateChanged(id, from: .working, to: .ready) }
        controller.onNotice = { [weak card] text in card?.showNotice(text) }

        card.onSelect = { [weak self, weak card] in if let card { self?.board.select(card) } }
        card.onMoved = { [weak self, weak controller] rect in
            controller?.move(to: BoardRect(rect))
            self?.consoleFrameChanged(id, endedDrag: true)
            self?.onSignal?(.moved(id))
        }
        card.onResized = { [weak self, weak controller] rect in
            controller?.move(to: BoardRect(rect))
            self?.consoleFrameChanged(id, endedDrag: false)
            self?.onSignal?(.resized(id))
        }
        card.onPauseToggle = { [weak controller] in
            guard let controller else { return }
            controller.isPaused ? controller.unpause() : controller.pause()
        }
        card.isPausedProvider = { [weak controller] in controller?.isPaused ?? false }
        card.onRename = { [weak controller] name in controller?.rename(name) }
        card.onRestart = { [weak self] in self?.restart(id) }
        card.onDuplicate = { [weak self] in self?.duplicate(id) }
        card.onClose = { [weak self] in self?.close(id) }
        card.onSpawnRequest = { [weak self] agent in self?.spawn(agent, permission: nil) }
        if !isPractice {
            card.onHandoff = { [weak self] destination in self?.startHandoff(from: id, to: destination) }
            card.handoffClaudeAccounts = { [weak self] in
                guard let self, self.claudeAccounts.hasAccounts else { return [] }
                return self.claudeAccounts.allChoices
            }
            card.onHandoffToClaudeAccount = { [weak self] account in
                self?.startHandoff(from: id, to: .newConsole(.claude), claudeAccount: .specific(account))
            }
        }
        card.handoffTargets = { [weak self] in
            guard let self, let slot = self.slots[id] else { return [] }
            return (self.workspaces.first { $0.id == slot.workspaceId }?.consoles ?? [])
                .filter { $0.id != id && $0.agent != .zsh }.map { ($0.id, $0.name) }
        }

        card.setAccountLabel(accountLabel(for: record))
        if !isPractice {
            card.continueTargets = { [weak self] in
                guard let self, let current = self.slots[id]?.controller.record else { return [] }
                return self.claudeAccounts.choices(excluding: current.claudeAccountId)
            }
            card.onContinueOn = { [weak self] account in self?.continueOn(id, account: account) }
        }

        let slot = ConsoleSlot(controller: controller, card: card, host: host, workspaceId: workspaceId)
        slots[id] = slot
        // A frame saved off the canvas (before the board/F1 clamp existed) comes back onto it and is saved so.
        let onBoard = card.clampToBoard()
        if onBoard != CGRect(x: record.frame.x, y: record.frame.y, width: record.frame.w, height: record.frame.h) {
            controller.move(to: BoardRect(x: onBoard.minX, y: onBoard.minY, w: onBoard.width, h: onBoard.height))
        }
        if slot.workspaceId == activeWorkspaceId { board.add(card) } else { board.add(card); card.removeFromSuperview() }
        return slot
    }

    private func consoleChanged(_ controller: ConsoleController) {
        guard let slot = slots[controller.record.id],
              let index = workspaces.firstIndex(where: { $0.id == slot.workspaceId }),
              let position = workspaces[index].consoles.firstIndex(where: { $0.id == controller.record.id }) else { return }
        let previous = workspaces[index].consoles[position].lastState
        workspaces[index].consoles[position] = controller.record
        fleetConsoleChanged(controller, previous: previous)
        if previous != controller.record.lastState {
            // Timestamped trail for the 1 s status check (`log show --predicate 'subsystem == "com.hidrogenone.Hektro"'`).
            statusLog.info("\(controller.record.name, privacy: .public) \(controller.record.lastState.rawValue, privacy: .public)")
            onSignal?(.status(controller.record.id, controller.record.lastState))
        }
        saver.schedule(workspaces[index])
        refreshCounts()
    }

    func refreshCounts() {
        liveCount = slots.values.filter(\.controller.isRunning).count
        needsYouCount = slots.values.filter { $0.controller.status.state == .needsYou }.count
        if !isPractice { NSApp?.dockTile.badgeLabel = needsYouCount > 0 ? "\(needsYouCount)" : nil }
    }

    private func needsYou(_ controller: ConsoleController) {
        guard !isPractice, !NSApp.isActive else { return }
        NSApp.requestUserAttention(.informationalRequest)
        // The completion handler is imported @Sendable and runs off the main actor: hand it plain
        // Strings and build the non-Sendable notification objects inside it.
        let id = controller.record.id.uuidString
        let title = "\(controller.record.name) needs you"
        let body = controller.status.detail ?? controller.record.agent.displayName
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    // MARK: Camera and zoom

    /// Makes the board canvas the first responder once the board is in the window, so Space-pan
    /// works without a click first. Opening a project swaps the launcher for the board on the next
    /// SwiftUI pass, so the board may not have a window yet. A terminal focused in the meantime
    /// (a spawn) keeps its focus.
    private func focusCanvasWhenShown() {
        if board.scrollView.window != nil {
            board.unfocusAll()
            return
        }
        Task { @MainActor [weak self] in
            for _ in 0..<150 {
                guard let self, self.projectPath != nil else { return }
                if self.board.scrollView.window != nil {
                    if !self.board.cards.contains(where: \.terminalIsFocused) { self.board.unfocusAll() }
                    return
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    private func cameraChanged() {
        zoomPercent = Int((board.scrollView.zoom * 100).rounded())
        guard let id = activeWorkspaceId, let index = workspaces.firstIndex(where: { $0.id == id }) else { return }
        let center = board.scrollView.boardCenter
        // Mutate in place: fields a newer Hektro wrote into the camera (`extra`) are kept.
        var camera = workspaces[index].camera
        camera.x = center.x
        camera.y = center.y
        camera.zoom = board.scrollView.zoom
        guard camera != workspaces[index].camera else { return }
        workspaces[index].camera = camera
        saver.schedule(workspaces[index])
    }

    func zoom(by factor: CGFloat) { board.scrollView.userZoom(by: factor) }
    func resetZoom() { clearLiveFocus(); board.scrollView.zoom = 1; onSignal?(.zoomed) }
    func fitAll() {
        clearLiveFocus() // the board shows everything again, not the one terminal
        board.scrollView.fitAll(boardRects: board.cards.filter { $0.superview != nil }.map(\.boardFrame))
        onSignal?(.fitAll)
    }

    // MARK: Practice board

    /// Opens the practice project with its three consoles and says who is who.
    func startPractice() -> PracticeRoles? {
        guard let practice else { return nil }
        openProject(practice.projectPath)
        guard let claude = spawn(.claude, permission: nil), let codex = spawn(.codex, permission: nil),
              let zsh = spawn(.zsh, permission: nil) else { return nil }
        rename(claude, to: "practice-claude")
        rename(codex, to: "practice-codex")
        rename(zsh, to: "practice-zsh")
        board.unfocusAll() // spawn gave the last card the keyboard; exercise 1 is on the board itself
        return PracticeRoles(claude: claude, codex: codex, zsh: zsh)
    }

    func rename(_ consoleId: UUID, to name: String) {
        guard let slot = slots[consoleId] else { return }
        slot.controller.rename(name)
        slot.card.setName(name)
    }

    /// Exercise 4: the Codex practice console asks to edit README.md.
    func practiceRequestApproval(_ consoleId: UUID) {
        practiceSpawner?.handle(for: consoleId)?.requestApproval()
    }

    /// Exercise 6: close and reopen the practice project, as a relaunch would, so the real resume offers appear.
    func practiceRelaunch() {
        guard let practice else { return }
        closeProject()
        openProject(practice.projectPath)
    }

    /// Stops every practice console and the board's event monitors; the caller deletes the sandbox.
    func endPractice() {
        guard isPractice else { return }
        closeProject()
        board.removeMonitors()
    }

    /// A PATH the agent check just resolved (after an install): consoles started from now on use it.
    func useSearchPath(_ path: String) {
        guard !isPractice, !path.isEmpty else { return }
        searchPath = path
    }

    /// A tip about one card, as that card's notice line.
    func showCardTip(_ consoleId: UUID, _ text: String) {
        slots[consoleId]?.card.showNotice(text, for: 12)
    }
    /// Every real console state, for the update dialog.
    func consoleStates() -> [ConsoleState] { slots.values.map(\.controller.status.state) }

    /// "Arrange in Grid" (⌘2): the shown tab's cards, in reading order, become equal cells. With a
    /// card selected (or one whose terminal has the keyboard) every card takes that card's size and
    /// the grid is centred on the view at 100 %; with none they fill the clear part of the view
    /// (BoardGrid.arranged). When the grid does not fit, the camera zooms out to show it all.
    /// Edit ▸ Undo puts the cards and the camera back.
    func arrangeInGrid() {
        guard let workspaceId = activeWorkspaceId else { return }
        let shown = slots.filter { $0.value.card.superview != nil }.map { (id: $0.key, card: $0.value.card) }
        guard !shown.isEmpty else { return }
        let scroll = board.scrollView
        let before = ArrangeState(workspaceId: workspaceId, frames: Dictionary(uniqueKeysWithValues: shown.map { ($0.id, $0.card.boardFrame) }),
                                  zoom: scroll.zoom, center: scroll.boardCenter)
        let reference = arrangeReferenceCard(among: shown.map(\.card))
        scroll.zoom = 1
        let order = BoardGrid.readingOrder(shown.map(\.card.boardFrame))
        let cells = reference.map { BoardGrid.arranged(count: shown.count, cell: $0.boardFrame.size, in: scroll.clearBoardRect) }
            ?? BoardGrid.arranged(count: shown.count, in: scroll.clearBoardRect)
        let frames = Dictionary(uniqueKeysWithValues: zip(order, cells).map { (shown[$0].id, $1) })
        applyFrames(frames)
        let union = cells.dropFirst().reduce(cells[0]) { $0.union($1) }
        if !scroll.clearBoardRect.contains(union) { scroll.fitAll(boardRects: cells) }
        registerArrangeUndo(back: before, forward: ArrangeState(workspaceId: workspaceId, frames: frames, zoom: scroll.zoom, center: scroll.boardCenter),
                            actionName: "Arrange in Grid")
    }

    /// The card whose size "Arrange in Grid" gives every card: the selected one, else the one whose
    /// terminal has the keyboard (a click in the terminal text focuses it without selecting the card).
    private func arrangeReferenceCard(among shown: [ConsoleCardView]) -> ConsoleCardView? {
        if let selected = board.selectedCard, shown.contains(where: { $0 === selected }) { return selected }
        guard let focused = board.scrollView.window?.firstResponder as? NSView else { return nil }
        return shown.first { focused.isDescendant(of: $0) }
    }

    /// "Match Selected Size" (⌘I): every card of the shown tab takes the selected card's size and,
    /// in reading order, goes into rows from the first card's corner (BoardGrid.tiled), so none
    /// overlap. The camera zooms out only when the result is not all in view. No selection: a beep.
    func matchSelectedSize() {
        guard let workspaceId = activeWorkspaceId, let selected = board.selectedCard, selected.superview != nil else {
            NSSound.beep()
            return
        }
        let shown = slots.filter { $0.value.card.superview != nil }.map { (id: $0.key, card: $0.value.card) }
        let scroll = board.scrollView
        let before = ArrangeState(workspaceId: workspaceId, frames: Dictionary(uniqueKeysWithValues: shown.map { ($0.id, $0.card.boardFrame) }),
                                  zoom: scroll.zoom, center: scroll.boardCenter)
        let order = BoardGrid.readingOrder(shown.map(\.card.boardFrame))
        let cells = BoardGrid.tiled(count: shown.count, cell: selected.boardFrame.size,
                                    from: shown[order[0]].card.boardFrame.origin, view: scroll.clearBoardRect.size)
        let frames = Dictionary(uniqueKeysWithValues: zip(order, cells).map { (shown[$0].id, $1) })
        applyFrames(frames)
        let union = cells.dropFirst().reduce(cells[0]) { $0.union($1) }
        if !scroll.clearBoardRect.contains(union) { scroll.fitAll(boardRects: cells) }
        registerArrangeUndo(back: before, forward: ArrangeState(workspaceId: workspaceId, frames: frames, zoom: scroll.zoom, center: scroll.boardCenter),
                            actionName: "Match Selected Size")
    }

    /// What "Arrange in Grid" or "Match Selected Size" changes, so Undo / Redo can put it back: the tab, its card frames
    /// (console id → board rect) and the camera.
    private struct ArrangeState {
        var workspaceId: UUID
        var frames: [UUID: CGRect]
        var zoom: CGFloat
        var center: CGPoint
    }

    /// Undo / Redo of an arrange: shows its tab first (so the change is seen, not done to hidden
    /// cards), then the frames and the camera. Consoles closed since are skipped; a tab or every
    /// console gone leaves nothing to put back.
    private func restoreArrange(_ state: ArrangeState, other: ArrangeState, actionName: String) {
        guard workspaces.contains(where: { $0.id == state.workspaceId }),
              state.frames.keys.contains(where: { slots[$0] != nil }) else { return }
        if activeWorkspaceId != state.workspaceId { switchWorkspace(state.workspaceId) }
        applyFrames(state.frames)
        board.scrollView.zoom = state.zoom
        board.scrollView.boardCenter = state.center
        registerArrangeUndo(back: other, forward: state, actionName: actionName)
    }

    /// Registers the way back with the window's undo manager, so Edit ▸ Undo / Redo and ⌘Z / ⇧⌘Z work.
    private func registerArrangeUndo(back: ArrangeState, forward: ArrangeState, actionName: String) {
        guard let undo = board.scrollView.window?.undoManager else { return }
        undo.registerUndo(withTarget: self) { model in model.restoreArrange(back, other: forward, actionName: actionName) }
        undo.setActionName(actionName)
    }

    /// Moves cards to `frames` (console id → board rect) and saves them; consoles closed since are skipped.
    /// Team frames follow their members (Arrange, Match Selected Size, Undo and Redo all pass here).
    private func applyFrames(_ frames: [UUID: CGRect]) {
        for (id, rect) in frames {
            guard let slot = slots[id] else { continue }
            slot.card.boardFrame = rect
            slot.controller.move(to: BoardRect(x: rect.minX, y: rect.minY, w: rect.width, h: rect.height))
        }
        fleetConsolesRearranged()
    }

    // MARK: Quit

    /// `askingFirst: false` skips only the "agents are working" question (the user already answered it
    /// in the update dialog); the teardown below always runs.
    func prepareToQuit(askingFirst: Bool = true) -> NSApplication.TerminateReply {
        let working = slots.values.filter { [.working, .needsYou].contains($0.controller.status.state) }.count
        if askingFirst && working > 0 && !confirm("\(Self.count(working, "agent is", "agents are")) working. Quit anyway?", ok: "Quit") { return .terminateCancel }
        saver.flush()
        // SIGHUP everyone, give them 1.5 s together, then SIGKILL survivors: the SIGTERM/SIGKILL
        // timers inside PTYProcess die with the app, so they cannot be relied on here. `retiring` also
        // holds processes an earlier Close, Restart, workspace close or project switch sent SIGHUP to
        // and that have not exited yet (process/F2).
        for slot in slots.values { slot.controller.stop() }
        retiring.killAll(grace: 1.5)
        relay?.stop()
        return .terminateNow
    }

    // MARK: Helpers

    /// Every confirm here guards something destructive (close a workspace or a console, quit with
    /// agents working, restart mid-turn). Cancel is the default button: Return and Esc both cancel,
    /// and the destructive button takes a click. A stray Return once closed a whole workspace.
    func confirm(_ message: String, ok: String) -> Bool {
        if isPractice { return true } // pretend consoles: nothing to lose
        return Self.confirmDestructive(message, ok: ok)
    }

    /// The alert behind `confirm`, for places without a board (Settings ▸ Agents ▸ Remove): Cancel is
    /// the default, Return and Esc cancel, the destructive button takes a click.
    static func confirmDestructive(_ message: String, informative: String? = nil, ok: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        if let informative { alert.informativeText = informative }
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"
        let destructive = alert.addButton(withTitle: ok)
        destructive.hasDestructiveAction = true
        destructive.keyEquivalent = ""
        // With Return on Cancel, NSAlert binds Esc to no button at all; Esc cancels here.
        let alertWindow = alert.window
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53, event.window === alertWindow else { return event }
            NSApp.stopModal(withCode: .alertFirstButtonReturn)
            return nil
        }
        defer { if let escape { NSEvent.removeMonitor(escape) } }
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// "1 console is" / "3 consoles are".
    static func count(_ n: Int, _ singular: String, _ plural: String) -> String {
        n == 1 ? "1 \(singular)" : "\(n) \(plural)"
    }

    static func color(hex: String) -> NSColor {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0xe8a33c // theme-audit: allow
        return Theme.rgb(value) // theme-audit: allow
    }
}
