import Darwin
import Foundation

public struct ConsoleEnvironment: Sendable {
    public var socketPath: String
    public var claudeSettingsPath: String
    public var baseEnvironment: [String: String]
    public var searchPath: String
    public var codexSessionsRoot: URL
    public var claudeSessionsDir: URL
    public var claudeProjectsDir: URL
    public var resumeFailureWindow: TimeInterval
    public var claudeBinary: String
    public var codexBinary: String
    /// Whether the Settings opt-in for auto-approve (Claude bypass / Codex YOLO) is on for an agent.
    /// Read at every launch, so a changed toggle applies to the next start, restart or resume.
    public var allowsAutoApprove: @Sendable (AgentKind) -> Bool
    /// The token for a Claude account, asked at every start of a Claude
    /// console that has one. Main consoles never ask.
    public var claudeCredential: @Sendable (UUID) -> ClaudeCredentialLookup
    /// The user's status line for a folder, asked at every start of a Claude console.
    public var ownerStatusLine: @Sendable (String) -> OwnerStatusLine?

    public init(socketPath: String, claudeSettingsPath: String, baseEnvironment: [String: String], searchPath: String,
                codexSessionsRoot: URL = CodexRollout.defaultSessionsRoot,
                claudeSessionsDir: URL = ClaudeLiveSessions.defaultDirectory,
                claudeProjectsDir: URL = TranscriptLocator.defaultClaudeProjectsDir,
                resumeFailureWindow: TimeInterval = 8, claudeBinary: String = "claude", codexBinary: String = "codex",
                allowsAutoApprove: @escaping @Sendable (AgentKind) -> Bool = { _ in false },
                claudeCredential: @escaping @Sendable (UUID) -> ClaudeCredentialLookup = { _ in .removed },
                ownerStatusLine: @escaping @Sendable (String) -> OwnerStatusLine? = { _ in nil }) {
        self.socketPath = socketPath; self.claudeSettingsPath = claudeSettingsPath; self.baseEnvironment = baseEnvironment
        self.searchPath = searchPath; self.codexSessionsRoot = codexSessionsRoot; self.claudeSessionsDir = claudeSessionsDir
        self.claudeProjectsDir = claudeProjectsDir; self.resumeFailureWindow = resumeFailureWindow
        self.claudeBinary = claudeBinary; self.codexBinary = codexBinary
        self.allowsAutoApprove = allowsAutoApprove
        self.claudeCredential = claudeCredential
        self.ownerStatusLine = ownerStatusLine
    }
}

/// One console's life: launch command, PTY, status sources and the resume rules.
@MainActor
public final class ConsoleController {
    public enum StartMode: Equatable, Sendable { case fresh, resume }

    public private(set) var record: ConsoleRecord
    public private(set) var status: StatusModel
    public private(set) var isRunning = false
    public private(set) var isPaused = false
    /// When `status.state` last changed (the map shows "for 12m").
    public private(set) var stateChangedAt = Date()
    /// When `sendPrompt` last typed into this console (the output-loop echo guard reads it).
    public private(set) var lastPromptSentAt: Date?
    /// A brief typed with `sendPrompt(_:submit: false)` and not yet sent by the user's Enter: loops and
    /// broadcasts skip the console (their Enter would submit it). A restart or an exit drops it.
    public private(set) var hasUnsentDraft = false
    /// Plain-text tap on this console's output for output-triggered loops.
    public let outputWatcher = OutputWatcher()
    public private(set) var resumeUnavailableReason: String?
    public var onChange: ((ConsoleController) -> Void)?
    public var onNeedsYou: ((ConsoleController) -> Void)?
    /// A turn ended: a hook, log or terminal status event moved the console from working to ready.
    /// Never for a start, a restart, Codex `/new` or an exit (those reset the status, no turn finished).
    public var onFinished: ((ConsoleController) -> Void)?
    /// User-visible one-liners; the card shows them as an overlay (the terminal line may be
    /// hidden by the agent's alternate screen).
    public var onNotice: ((String) -> Void)?

    private let environment: ConsoleEnvironment
    private let spawner: any PTYSpawning
    private let output: any ConsoleOutput
    private let matcher: RolloutMatcher
    /// Shared by every console of the app: processes this controller sent SIGHUP to (process/F2).
    public let retiring: RetiringProcesses
    private let enter = EnterTracker()
    private var pty: (any PTYHandle)?
    private var codexTail: CodexLogTail?
    private var detector = ResumeFailureDetector(active: false, sessionId: nil)
    private var size = PTYSize(cols: 88, rows: 26)
    private var generation = 0
    private var typedLine: [UInt8] = []
    private var codexTailToken = UUID()

    public init(record: ConsoleRecord, environment: ConsoleEnvironment, spawner: any PTYSpawning,
                output: any ConsoleOutput, matcher: RolloutMatcher, retiring: RetiringProcesses = RetiringProcesses()) {
        self.record = record
        self.retiring = retiring
        self.environment = environment
        self.spawner = spawner
        self.output = output
        self.matcher = matcher
        status = StatusModel(agent: record.agent, sessionId: record.sessionId)
    }

    private func notify(_ text: String) {
        output.printNotice(text)
        onNotice?(text)
    }

    /// Resume a specific conversation (the "Continue where you left off?" path).
    public func resume(sessionId: String) {
        record.sessionId = sessionId
        record.resumeSessionId = nil
        start(.resume)
    }

    /// Persist (or clear) the conversation a pending "Resume …?" offer points at.
    public func setResumeTarget(_ sessionId: String?) {
        guard record.resumeSessionId != sessionId else { return }
        record.resumeSessionId = sessionId
        onChange?(self)
    }

    /// Runs this Claude console on `account` from its next start (nil = Main).
    public func setClaudeAccount(_ account: UUID?) {
        guard record.agent == .claude, record.claudeAccountId != account else { return }
        record.claudeAccountId = account
        onChange?(self)
    }

    /// "Continue on <account>": relaunch on `account` with the same conversation when it exists
    /// on disk (`resumeConversation`, decided by the caller from the transcript), else a fresh one.
    public func continueOn(account: UUID?, resumeConversation: Bool) {
        setClaudeAccount(account)
        start(resumeConversation ? .resume : .fresh)
    }

    private enum Credential { case launch(token: String?), blocked(String) }

    /// The token for this console's account. Only a removed account falls back to Main.
    private func credential() -> Credential {
        guard record.agent == .claude, let account = record.claudeAccountId else { return .launch(token: nil) }
        switch environment.claudeCredential(account) {
        case .token(let token):
            return .launch(token: token)
        case .removed:
            record.claudeAccountId = nil
            notify("That Claude account was removed — this console now uses Main.")
            return .launch(token: nil)
        case .missing(let name):
            return .blocked("\(name) has no token on this Mac — Settings ▸ Agents ▸ Renew token")
        case .unreadable(let name, let reason):
            return .blocked("Couldn't read the token for \(name) (\(reason))")
        }
    }

    public func start(_ mode: StartMode) {
        // Our own process is only sent SIGHUP below and may still be in Claude's live registry.
        let stoppingPid = pty?.pid
        stopProcess()
        generation += 1
        let generation = self.generation
        let plan = launchPlan(mode, excludingPid: stoppingPid)
        status = StatusModel(agent: record.agent, sessionId: record.sessionId)
        // A fresh model is already .ready, so .processStarted below reports no change: record it here.
        record.lastState = status.state
        stateChangedAt = Date()
        resumeUnavailableReason = nil
        typedLine.removeAll()
        hasUnsentDraft = false

        let token: String?
        switch credential() {
        case .launch(let value):
            token = value
        case .blocked(let reason):
            apply(.launchFailed(reason: reason))
            return
        }
        let context = LaunchContext(consoleId: record.id, name: record.name, cwd: record.cwd,
                                    socketPath: environment.socketPath, claudeSettingsPath: environment.claudeSettingsPath,
                                    baseEnvironment: environment.baseEnvironment, searchPath: environment.searchPath,
                                    claudeBinary: environment.claudeBinary, codexBinary: environment.codexBinary,
                                    claudeOAuthToken: token,
                                    statusLineCommand: record.agent == .claude ? environment.ownerStatusLine(record.cwd)?.command : nil)
        // P1: the stored mode only while its Settings opt-in is on; the record keeps the stored one.
        let permission = AutoApprove.effective(record.permissionMode, allowed: environment.allowsAutoApprove(record.agent))
        let spec: LaunchSpec
        do {
            spec = try AgentLauncher.spec(agent: record.agent, intent: plan.intent, permissionMode: permission.mode,
                                          context: context)
        } catch {
            apply(.processExited(code: 127)) // detail: "<agent> not found on PATH"
            onChange?(self)
            return
        }

        let resumedId: String? = {
            switch plan.intent {
            case .resume(let id): id
            case .fork(let from, _): from
            case .fresh: nil
            }
        }()
        let detector = ResumeFailureDetector(active: resumedId != nil, sessionId: resumedId,
                                             window: environment.resumeFailureWindow)
        self.detector = detector
        let output = self.output
        let watcher = outputWatcher
        let spawnedAt = Date()

        do {
            pty = try spawner.spawn(spec, size: size, onOutput: { bytes in
                output.feed(bytes)
                detector.observe(bytes)
                watcher.feed(bytes)
            }, onExit: { [weak self, retiring] code in
                retiring.prune() // a retired process that exits leaves the set
                Task { @MainActor in self?.processExited(code: code, generation: generation) }
            })
        } catch {
            notify("Couldn't start \(record.agent.displayName): \(error)")
            apply(.processExited(code: 126))
            onChange?(self)
            return
        }
        // Launched: only now does the record name the conversation this process holds.
        record.sessionId = plan.sessionId
        status = StatusModel(agent: record.agent, sessionId: plan.sessionId)
        if case .fork = plan.intent {
            notify("This conversation is open in another terminal — continuing in a copy.")
        }
        if permission.downgraded { notify(AutoApprove.offNotice) }
        isRunning = true
        apply(.processStarted)
        onChange?(self)
        if record.agent == .codex {
            startCodexTail(intent: plan.intent, spawnedAt: spawnedAt, generation: generation)
        }
    }

    /// What to launch and the session id the process will have. No side effects: the record changes
    /// only once the spawn succeeded.
    private func launchPlan(_ mode: StartMode, excludingPid: pid_t?) -> (intent: LaunchIntent, sessionId: String?) {
        switch record.agent {
        case .zsh:
            return (.fresh(newSessionId: nil), record.sessionId)
        case .codex:
            if mode == .resume, let id = record.sessionId { return (.resume(sessionId: id), id) }
            return (.fresh(newSessionId: nil), nil) // learned from the rollout file after the first prompt
        case .claude:
            if mode == .resume, let id = record.sessionId {
                if ClaudeLiveSessions.isLive(sessionId: id, directory: environment.claudeSessionsDir,
                                             excludingPid: excludingPid) {
                    let copy = UUID().uuidString.lowercased()
                    return (.fork(fromSessionId: id, newSessionId: copy), copy)
                }
                return (.resume(sessionId: id), id)
            }
            let id = UUID().uuidString.lowercased()
            return (.fresh(newSessionId: id), id)
        }
    }

    private func startCodexTail(intent: LaunchIntent, spawnedAt: Date, generation: Int) {
        let mode: CodexLogTail.Mode
        if case .resume(let id) = intent {
            mode = .followExisting(sessionId: id)
        } else {
            mode = .discoverNew(cwd: record.cwd, spawnedAt: spawnedAt)
        }
        let token = UUID()
        codexTailToken = token
        let tail = CodexLogTail(sessionsRoot: environment.codexSessionsRoot, mode: mode, matcher: matcher,
                                enterTimes: enter.reader,
                                onEvent: { [weak self] event in
                                    Task { @MainActor in
                                        guard let self, generation == self.generation, token == self.codexTailToken else { return }
                                        self.apply(.codexLog(event))
                                    }
                                })
        codexTail = tail
        tail.start()
    }

    private func processExited(code: Int32, generation: Int) {
        guard generation == self.generation else { return }
        isRunning = false
        isPaused = false
        hasUnsentDraft = false
        pty = nil
        let bound = codexTail?.isBound ?? false
        codexTail?.stop()
        codexTail = nil
        if detector.isResumeFailure(agent: record.agent, exitCode: code) {
            resumeFailed(generation: generation)
            return
        }
        // Not while a resume target is pending: the card's toast still offers that conversation.
        if record.agent == .codex && !bound && record.sessionId == nil && record.resumeSessionId == nil {
            resumeUnavailableReason = "Codex wrote no session log for this card, so it can't be resumed."
        }
        apply(.processExited(code: code))
        onChange?(self)
    }

    private func resumeFailed(generation: Int) {
        guard generation == self.generation else { return }
        detector.disarm()
        // Kept as the resume target: the app re-offers it later only if its transcript still exists.
        record.resumeSessionId = detector.sessionId
        notify("Couldn't resume — started fresh")
        start(.fresh)
    }

    // MARK: Inputs from the outside

    /// OSC 7501 / OSC 9 from the terminal. Ignored while no process runs (late output after stop or exit).
    public func handle(_ event: StatusEvent) {
        guard isRunning else { return }
        apply(event)
    }

    /// A Claude hook for this console. Ignored while no process runs (hooks are async and can arrive late).
    public func receiveHook(_ event: HookEvent) {
        guard isRunning else { return }
        apply(.hook(event))
    }

    /// Keys and pastes from the user's terminal view.
    public func userInput(_ bytes: [UInt8]) {
        input(bytes, fromUser: true)
    }

    private func input(_ bytes: [UInt8], fromUser: Bool) {
        pty?.write(bytes)
        if record.agent == .codex { trackTypedLine(bytes) }
        if bytes.contains(0x0D) {
            // Only the user's Enter sends a waiting brief for sure: ours may answer a dialog instead.
            if fromUser { hasUnsentDraft = false }
            enter.press()
            if record.agent == .codex, let tail = codexTail { tail.promptSubmitted() }
        }
    }

    /// The Codex prompt line as typed, to notice `/new` (the card kept
    /// the old rollout). Backspace edits it; ESC, arrows and other controls make it unknown.
    private func trackTypedLine(_ bytes: [UInt8]) {
        for byte in bytes {
            switch byte {
            case 0x0D:
                let line = String(decoding: typedLine, as: UTF8.self).trimmingCharacters(in: .whitespaces)
                typedLine.removeAll()
                if line == "/new" { startNewCodexConversation() }
            case 0x7F, 0x08:
                if !typedLine.isEmpty { typedLine.removeLast() }
            case 0x20...0x7E, 0x80...0xFF:
                typedLine.append(byte)
            default:
                typedLine.removeAll()
            }
        }
    }

    /// `/new`: the next rollout file belongs to this card; the old conversation is no longer its own.
    private func startNewCodexConversation() {
        guard isRunning, record.agent == .codex else { return }
        codexTail?.stop()
        codexTail = nil
        record.sessionId = nil
        // The status model keeps the old id and apply() copies it back into the record: drop it too.
        status = StatusModel(agent: record.agent, sessionId: nil)
        if record.lastState != status.state { record.lastState = status.state; stateChangedAt = Date() }
        startCodexTail(intent: .fresh(newSessionId: nil), spawnedAt: Date(), generation: generation)
        onChange?(self)
    }

    /// SIGSTOP to the console's process group. The card shows PAUSED; hooks may still arrive late.
    public func pause() {
        guard isRunning, !isPaused, let pty else { return }
        pty.sendSignal(SIGSTOP)
        isPaused = true
        onChange?(self)
    }

    public func unpause() {
        guard isPaused else { return }
        pty?.sendSignal(SIGCONT)
        isPaused = false
        onChange?(self)
    }

    /// Types `text` as one paste; with `submit`, presses Enter `submitDelay` later, only if this
    /// is still the same process. False when there is no process to type into.
    @discardableResult
    public func sendPrompt(_ text: String, submit: Bool, submitDelay: Duration = PromptSender.submitDelay) -> Bool {
        // Never type into a shell; a stopped child stops reading and the paste end marker would be dropped.
        guard isRunning, !isPaused, record.agent != .zsh, pty != nil else { return false }
        input(PromptSender.pasteBytes(text), fromUser: false)
        lastPromptSentAt = Date()
        guard submit else {
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { hasUnsentDraft = true }
            return true
        }
        let generation = self.generation
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: submitDelay)
            guard let self, self.generation == generation, self.isRunning else { return }
            self.input([0x0D], fromUser: false)
        }
        return true
    }

    public func setTeam(_ id: UUID?) {
        guard record.teamId != id else { return }
        record.teamId = id
        onChange?(self)
    }

    public func resize(_ size: PTYSize) {
        self.size = size
        pty?.resize(size)
    }

    public func rename(_ name: String) {
        record.name = name
        onChange?(self)
    }

    /// The card reports a plain rect: unknown fields a newer Hektro wrote into the frame are kept.
    public func move(to frame: BoardRect) {
        var frame = frame
        frame.extra = record.frame.extra.merging(frame.extra) { _, new in new }
        record.frame = frame
        onChange?(self)
    }

    public func setPermissionMode(_ mode: PermissionMode?) {
        record.permissionMode = mode
        onChange?(self)
    }

    /// Stops the process for good (card closed, project closed).
    public func stop() {
        generation += 1
        stopProcess()
        hasUnsentDraft = false
    }

    /// Like stop(), but returns the handle so the app can wait for it and SIGKILL survivors on quit.
    public func stopForQuit() -> (any PTYHandle)? {
        let handle = pty
        stop()
        return handle
    }

    /// SIGHUP; the handle stays in `retiring` until it exits, so the quit path can still kill it.
    private func stopProcess() {
        if isPaused { pty?.sendSignal(SIGCONT) } // a stopped process would hold SIGHUP until continued
        isPaused = false
        if let pty {
            pty.terminate()
            retiring.add(pty)
        }
        pty = nil
        codexTail?.stop()
        codexTail = nil
        isRunning = false
    }

    private func apply(_ event: StatusEvent) {
        let previous = status.state
        guard status.apply(event) else { return }
        if let id = status.sessionId, id != record.sessionId { record.sessionId = id }
        record.lastState = status.state
        if status.state != previous { stateChangedAt = Date() }
        if status.state == .needsYou && previous != .needsYou { onNeedsYou?(self) }
        onChange?(self)
        // A process start or exit is not the end of a turn (start() resets the status before it anyway).
        let lifecycle: Bool = switch event {
        case .processStarted, .processExited: true
        default: false
        }
        if !lifecycle && previous == .working && status.state == .ready { onFinished?(self) }
    }
}
