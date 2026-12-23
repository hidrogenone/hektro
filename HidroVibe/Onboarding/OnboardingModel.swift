import AppKit
import HidroVibeKit
import os
import SwiftUI

/// The first-launch wizard, the practice board and the board tips. One per app.
@Observable
@MainActor
final class OnboardingModel {
    enum PracticeOrigin { case wizard, help }

    private(set) var screen: OnboardingScreen?
    /// Help → Check Agents…: its Done button closes the wizard instead of going on.
    private(set) var agentsOnly = false
    private(set) var readiness: [AgentKind: AgentReadiness] = [:]
    private(set) var checking = false
    /// The login-shell PATH of the last check; the sign-in sheet resolves the agent with it.
    private(set) var searchPath: String?
    var signingIn: AgentKind?
    private(set) var practice: PracticeSession?
    private(set) var state: OnboardingState = .newUser
    var floatingTip: Tip?

    @ObservationIgnored private let store: OnboardingStore
    @ObservationIgnored private(set) weak var app: AppModel?
    @ObservationIgnored private let log = Logger(subsystem: AppModel.logSubsystem, category: "storage")
    @ObservationIgnored private var tipHide: Task<Void, Never>?

    init(dataRoot: URL) {
        store = OnboardingStore(root: dataRoot)
    }

    /// After the app model bootstrapped and is not handing over to another Hektro: only then is the
    /// data folder ours to read and write.
    func start(app: AppModel) {
        self.app = app
        app.onSignal = { [weak self] signal in self?.realBoardSignal(signal) }
        let loaded = store.load()
        state = loaded.state
        if loaded.outcome == .unreadable {
            log.error("onboarding.json can't be read; the wizard stays off and every tip counts as shown")
        }
        PracticeSandbox.sweep(in: PracticeSandbox.parentDirectory())
        if OnboardingFlow.shouldStart(state: state, environment: ProcessInfo.processInfo.environment) {
            screen = .welcome
            app.board.unfocusAll()
        }
    }

    // MARK: Wizard

    /// The default-action buttons name the screen they sit on: a repeated or stale Return (the same
    /// shortcut lives on the next screen's button) must not skip a screen.
    func next(from expected: OnboardingScreen) {
        guard screen == expected else { return }
        // isARepeat raises on non-key events, and the same buttons also fire from a mouse click.
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        next()
    }

    func next() {
        guard let screen else { return }
        if screen == .agents && agentsOnly { close(); return }
        guard let following = OnboardingFlow.next(after: screen) else {
            finish()
            return
        }
        self.screen = following
        if following == .agents { checkAgents() }
    }

    func skipSetup() { finish() }

    func showWelcome() {
        guard practice == nil else { return }
        agentsOnly = false
        screen = .welcome
        app?.board.unfocusAll()
    }

    func showAgents() {
        guard practice == nil else { return }
        agentsOnly = true
        screen = .agents
        app?.board.unfocusAll()
        checkAgents()
    }

    private func close() {
        screen = nil
        agentsOnly = false
    }

    var anyAgentReady: Bool { readiness.values.contains(.ready) }

    /// Resolves the login-shell PATH afresh every time: the Claude installer adds ~/.local/bin
    /// through ~/.zshrc, so a PATH from before an install would still say "not installed".
    func checkAgents() {
        guard !checking else { return }
        checking = true
        readiness = [:]
        let environment = ProcessInfo.processInfo.environment
        Task { [weak self] in
            // A login shell that times out must not replace the app's last good PATH.
            let login = await Task.detached(priority: .userInitiated) { ShellEnvironment.loginPath(shell: ShellEnvironment.loginShell(environment: environment), environment: environment) }.value
            let path = login ?? ShellEnvironment.fallbackPath(environment: environment)
            async let claude = Task.detached(priority: .userInitiated) {
                AgentCheck.check(.claude, searchPath: path, environment: environment)
            }.value
            async let codex = Task.detached(priority: .userInitiated) {
                AgentCheck.check(.codex, searchPath: path, environment: environment)
            }.value
            let found: [AgentKind: AgentReadiness] = [.claude: await claude, .codex: await codex]
            guard let self else { return }
            self.readiness = found
            self.searchPath = path
            self.checking = false
            if login != nil { self.app?.useSearchPath(path) }
        }
    }

    func signIn(_ agent: AgentKind) {
        guard searchPath != nil else { return }
        signingIn = agent
    }

    /// The sheet closed (Done or Cancel): check again. The check also runs when the sign-in process
    /// exits, while the sheet is still open (SignInTerminalSheet.onExited); the `checking` guard
    /// makes the second call a no-op.
    func signInFinished() {
        guard signingIn != nil else { return }
        signingIn = nil
        checkAgents()
    }

    // MARK: Practice board

    func openPractice(from origin: PracticeOrigin) {
        guard practice == nil else { return }
        do {
            let session = try PracticeSession(origin: origin)
            practice = session
            screen = nil
            session.start()
        } catch {
            app?.notice = "Couldn't open the practice board: \(error.localizedDescription)"
        }
    }

    /// "Exit practice", or the end card. From the wizard this also ends the wizard.
    func closePractice() {
        guard let session = practice else { return }
        session.close()
        practice = nil
        if session.origin == .wizard { finish() }
    }

    /// ⌘Q: the sandbox goes, the wizard is not marked done (it shows again next launch).
    func closePracticeForQuit() {
        practice?.close()
        practice = nil
    }

    /// The wizard is over: remember it, and show what is under it (the launcher, or the open board).
    func finish() {
        screen = nil
        agentsOnly = false
        guard !state.welcomeDone else { return }
        state.welcomeDone = true
        state.doneAt = Date()
        save()
    }

    // MARK: Tips

    var tipsEnabled: Bool {
        get { state.tipsEnabled }
        set {
            guard app != nil else { return }
            state.tipsEnabled = newValue
            if !newValue { floatingTip = nil }
            save()
        }
    }

    func resetTips() {
        guard app != nil else { return }
        state.tipsShown = []
        state.tipsEnabled = true
        save()
    }

    func dismissFloatingTip() {
        tipHide?.cancel()
        floatingTip = nil
    }

    private func realBoardSignal(_ signal: BoardSignal) {
        // Doing the thing closes its tip.
        if (signal == .fitAll && floatingTip == .fitAll) || (signal == .resumedAll && floatingTip == .resume) {
            dismissFloatingTip()
        }
        guard screen == nil, practice == nil, let tip = TipBook.tip(for: signal, state: state) else { return }
        state = TipBook.marking(tip, in: state)
        save()
        switch (tip, signal) {
        case (.focusEsc, .spawned(let id, _, _)), (.needsYou, .status(let id, _)):
            app?.showCardTip(id, tip.text) // on the card itself, so it follows pan and zoom
        default:
            floatingTip = tip // fit-all next to the rail, resume next to the resume toast
            tipHide?.cancel()
            tipHide = Task { [weak self] in
                try? await Task.sleep(for: .seconds(12))
                guard !Task.isCancelled else { return }
                self?.floatingTip = nil
            }
        }
    }

    /// Does nothing before `start(app:)`: a second Hektro that is handing over must never write the
    /// running one's onboarding.json.
    func save() {
        guard app != nil else { return }
        do { try store.save(state) } catch {
            log.error("Couldn't save onboarding.json: \(error.localizedDescription, privacy: .public)")
        }
    }
}
