import AppKit
import Foundation
import HidroVibeKit
import Testing
@testable import HektroAppCore

/// A process that never ends and does nothing: the console stays running, so hooks reach it.
final class AccountsIdleHandle: PTYHandle, @unchecked Sendable {
    let pid: pid_t
    private let lock = NSLock()
    private var running = true
    init(pid: pid_t) { self.pid = pid }
    var isRunning: Bool { lock.withLock { running } }
    func write(_ bytes: [UInt8]) {}
    func resize(_ size: PTYSize) {}
    func terminate() { lock.withLock { running = false } }
    func kill9() { lock.withLock { running = false } }
    func sendSignal(_ signal: Int32) {}
}

/// Records every launch and hands back an idle process.
final class AccountsCapturingSpawner: PTYSpawning, @unchecked Sendable {
    private let lock = NSLock()
    private var list: [LaunchSpec] = []
    var specs: [LaunchSpec] { lock.withLock { list } }
    func spawn(_ spec: LaunchSpec, size: PTYSize, onOutput: @escaping @Sendable (ArraySlice<UInt8>) -> Void,
               onExit: @escaping @Sendable (Int32) -> Void) throws -> any PTYHandle {
        lock.withLock {
            list.append(spec)
            return AccountsIdleHandle(pid: pid_t(60_000 + list.count))
        }
    }
}

@MainActor
struct AccountsHarness {
    static let token = "sk-ant-oat01-" + String(repeating: "t", count: 40)
    let root: URL
    let secrets = MemorySecretStore()
    let accounts: ClaudeAccountsModel
    let spawner = AccountsCapturingSpawner()
    let model: AppModel

    init() throws {
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-accounts-check-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let bin = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["claude", "codex"] {
            let file = bin.appendingPathComponent(name)
            try "#!/bin/sh\nexit 0\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        accounts = ClaudeAccountsModel(store: ClaudeAccountStore(root: root, secrets: secrets))
        model = AppModel(store: WorkspaceStore(root: root), spawner: spawner, claudeAccounts: accounts)
        model.useSearchPath(bin.path)
        model.openProject(root.path)
        // Never the user's ~/.claude/projects: tests that need a conversation on disk say so.
        model.transcriptExistsOverride = { _ in false }
    }

    func record(of id: UUID?) -> ConsoleRecord? {
        guard let id else { return nil }
        return model.activeWorkspace?.consoles.first { $0.id == id }
    }
}

@MainActor
@Suite("Claude accounts in the app", .serialized)
struct ClaudeAccountsAppTests {
    @Test func withNoAccountNothingChanges() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let id = h.model.spawn(.claude, permission: nil)
        #expect(h.record(of: id)?.claudeAccountId == nil)
        #expect(h.spawner.specs.last?.environment["CLAUDE_CODE_OAUTH_TOKEN"] == nil)
        #expect(h.accounts.choices(excluding: nil).isEmpty)
    }

    @Test func newConsolesTakeTheDefaultAccountAndItsToken() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let cont2 = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        try h.accounts.setDefault(cont2.id)
        let claude = h.model.spawn(.claude, permission: nil)
        #expect(h.record(of: claude)?.claudeAccountId == cont2.id)
        #expect(h.spawner.specs.last?.environment["CLAUDE_CODE_OAUTH_TOKEN"] == AccountsHarness.token)
        let codex = h.model.spawn(.codex, permission: nil)
        #expect(h.record(of: codex)?.claudeAccountId == nil)
        #expect(h.spawner.specs.last?.environment["CLAUDE_CODE_OAUTH_TOKEN"] == nil)
    }

    @Test func aChosenAccountWinsAndDuplicateKeepsTheSourceAccount() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let cont2 = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        try h.accounts.setDefault(cont2.id)
        let main = try #require(h.model.spawn(.claude, permission: nil, claudeAccount: .specific(nil)))
        #expect(h.record(of: main)?.claudeAccountId == nil)
        let before = h.model.activeWorkspace?.consoles.count ?? 0
        h.model.duplicate(main)
        let copy = try #require(h.model.activeWorkspace?.consoles.last)
        #expect((h.model.activeWorkspace?.consoles.count ?? 0) == before + 1)
        #expect(copy.claudeAccountId == nil)
    }

    @Test func teamsTakeTheDefaultAccount() async throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let cont2 = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        try h.accounts.setDefault(cont2.id)
        let request = TeamRequest(name: "Review", role: .review, seats: [.init(agent: .claude, permissionMode: nil),
                                                                        .init(agent: .zsh, permissionMode: nil)])
        #expect(h.model.spawnTeam(request) != nil)
        let consoles = h.model.activeWorkspace?.consoles ?? []
        #expect(consoles.first { $0.agent == .claude }?.claudeAccountId == cont2.id)
        #expect(consoles.first { $0.agent == .zsh }?.claudeAccountId == nil)
    }

    @Test func removingTheDefaultAccountSendsNewConsolesToMain() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let cont2 = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        try h.accounts.setDefault(cont2.id)
        try h.accounts.remove(cont2.id)
        #expect(h.accounts.defaultAccountId == nil)
        let id = h.model.spawn(.claude, permission: nil)
        #expect(h.record(of: id)?.claudeAccountId == nil)
    }

    @Test func practiceConsolesNeverCarryAnAccount() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let cont2 = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        let record = ConsoleRecord(id: UUID(), agent: .claude, name: "Ada", colorDot: "#e8a33c",
                                   frame: BoardRect(x: 0, y: 0, w: 640, h: 420), cwd: h.root.path, sessionId: nil,
                                   permissionMode: nil, createdAt: Date(), lastState: .ready)
        #expect(h.model.stampedForNewConsole(record, .specific(cont2.id), practice: true).claudeAccountId == nil)
        #expect(h.model.stampedForNewConsole(record, .specific(cont2.id), practice: false).claudeAccountId == cont2.id)
    }

    func restoredClaude(_ h: AccountsHarness, sessionId: String, account: UUID?) throws -> UUID {
        let workspace = try #require(h.model.activeWorkspace)
        let record = ConsoleRecord(id: UUID(), agent: .claude, name: "Ren", colorDot: "#e8a33c",
                                   frame: BoardRect(x: 0, y: 0, w: 640, h: 420), cwd: h.root.path, sessionId: sessionId,
                                   permissionMode: nil, createdAt: Date(), lastState: .ready).withClaudeAccount(account)
        let index = try #require(h.model.workspaces.firstIndex { $0.id == workspace.id })
        h.model.workspaces[index].consoles.append(record)
        let slot = h.model.makeSlot(record: record, workspaceId: workspace.id)
        slot.controller.start(.resume)
        return record.id
    }

    @Test func continueOnResumesTheSameConversationOnTheOtherAccount() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let cont2 = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        let id = try restoredClaude(h, sessionId: "abc-session", account: nil)
        h.model.transcriptExistsOverride = { $0 == "abc-session" }
        h.model.continueOn(id, account: cont2.id)
        let last = try #require(h.spawner.specs.last)
        #expect(last.arguments.starts(with: ["--resume", "abc-session"]))
        #expect(last.environment["CLAUDE_CODE_OAUTH_TOKEN"] == AccountsHarness.token)
        #expect(h.record(of: id)?.claudeAccountId == cont2.id)
    }

    @Test func continueOnWithoutAConversationStartsFresh() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let cont2 = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        let id = try restoredClaude(h, sessionId: "never-used", account: nil)
        h.model.transcriptExistsOverride = { _ in false }
        h.model.continueOn(id, account: cont2.id)
        #expect(h.spawner.specs.last?.arguments.first == "--session-id")
    }

    // a restored console starts fresh, so its record's session id is a new, unused one and
    // the real conversation is the pending offer. Continue on must resume THAT one, not drop it.
    @Test func continueOnResumesThePendingOfferedConversation() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let cont2 = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        let workspace = try #require(h.model.activeWorkspace)
        let record = ConsoleRecord(id: UUID(), agent: .claude, name: "Ren", colorDot: "#e8a33c",
                                   frame: BoardRect(x: 0, y: 0, w: 640, h: 420), cwd: h.root.path,
                                   sessionId: "earlier-conversation", permissionMode: nil, createdAt: Date(), lastState: .ready)
        let index = try #require(h.model.workspaces.firstIndex { $0.id == workspace.id })
        h.model.workspaces[index].consoles.append(record)
        let slot = h.model.makeSlot(record: record, workspaceId: workspace.id)
        h.model.resumeOffers[record.id] = "earlier-conversation"
        h.model.startRestored(slot)
        #expect(h.spawner.specs.last?.arguments.first == "--session-id") // the fresh start of a restore
        #expect(slot.card.isShowingResumeToast)
        h.model.continueOn(record.id, account: cont2.id)
        let last = try #require(h.spawner.specs.last)
        #expect(last.arguments.starts(with: ["--resume", "earlier-conversation"]))
        #expect(last.environment["CLAUDE_CODE_OAUTH_TOKEN"] == AccountsHarness.token)
        #expect(h.model.resumeOffers[record.id] == nil)
        #expect(!slot.card.isShowingResumeToast)
        #expect(slot.controller.record.claudeAccountId == cont2.id)
        #expect(slot.controller.record.resumeSessionId == nil)
    }

    // the sign-in sheet waits for this before it starts `claude setup-token`.
    @Test func theLoginSearchPathIsTheResolvedOne() async throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        #expect(await h.model.loginSearchPath() == h.root.appendingPathComponent("bin").path)
    }

    @Test func theLimitToastOffersOnlyOtherAccountsAndNeverAnEmptyOne() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let id = try restoredClaude(h, sessionId: "s1", account: nil)
        let slot = try #require(h.model.slots[id])
        slot.controller.receiveHook(HookEvent(name: "StopFailure", error: "rate_limit"))
        #expect(!slot.card.isShowingLimitToast) // only Main exists
        _ = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        slot.controller.receiveHook(HookEvent(name: "UserPromptSubmit"))
        slot.controller.receiveHook(HookEvent(name: "StopFailure", error: "rate_limit"))
        #expect(slot.card.isShowingLimitToast)
        slot.controller.receiveHook(HookEvent(name: "UserPromptSubmit"))
        #expect(!slot.card.isShowingLimitToast) // the next prompt clears it
        slot.controller.receiveHook(HookEvent(name: "StopFailure", error: "overloaded"))
        #expect(!slot.card.isShowingLimitToast)
    }

    @Test func continueOnAMissingTokenChangesNothing() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let cont2 = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        // Same data folder, empty Keychain: the list names Cont 2, the token is gone.
        let moved = ClaudeAccountsModel(store: ClaudeAccountStore(root: h.root, secrets: MemorySecretStore()))
        let model = AppModel(store: WorkspaceStore(root: h.root), spawner: h.spawner, claudeAccounts: moved)
        model.useSearchPath(h.root.appendingPathComponent("bin").path)
        model.openProject(h.root.path)
        defer { model.stopLoops() }
        let id = try #require(model.spawn(.claude, permission: nil, claudeAccount: .specific(nil)))
        let launches = h.spawner.specs.count
        model.continueOn(id, account: cont2.id)
        #expect(h.spawner.specs.count == launches)
        #expect(model.activeWorkspace?.consoles.first { $0.id == id }?.claudeAccountId == nil)
    }

    @Test func theCardLabelAppearsOnlyOnceATokenAccountExists() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let id = try #require(h.model.spawn(.claude, permission: nil))
        let codex = try #require(h.model.spawn(.codex, permission: nil))
        #expect(h.model.accountLabel(for: try #require(h.record(of: id))) == nil)
        let cont2 = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        #expect(h.model.accountLabel(for: try #require(h.record(of: id))) == "Main")
        #expect(h.model.accountLabel(for: try #require(h.record(of: codex))) == nil)
        #expect(h.model.slots[id]?.card.titleBarAccountText == "· Main")
        try h.accounts.rename(cont2.id, to: "Personal")
        h.model.continueOn(id, account: cont2.id)
        #expect(h.model.slots[id]?.card.titleBarAccountText == "· Personal")
    }

    @Test func aLongNameIsNotClippedBesideTheAccountLabel() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let id = try #require(h.model.spawn(.claude, permission: nil))
        _ = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        let card = try #require(h.model.slots[id]?.card)
        card.setAccountLabel("Main")
        card.setName("Ren")
        let bar = card.titleBar
        bar.frame = CGRect(x: 0, y: 0, width: 640, height: 32)
        bar.layoutSubtreeIfNeeded()
        card.setName("Renovation backend")
        bar.layoutSubtreeIfNeeded()
        #expect(bar.nameField.frame.width >= bar.nameField.intrinsicContentSize.width)
        #expect(bar.accountField.frame.minX >= bar.nameField.frame.maxX)
        #expect(!bar.accountField.isHidden)
    }

    @Test func editingTheNameTakesTheFullWidthAndHidesTheAccountLabel() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let id = try #require(h.model.spawn(.claude, permission: nil))
        let card = try #require(h.model.slots[id]?.card)
        card.setAccountLabel("Main")
        let bar = card.titleBar
        bar.frame = CGRect(x: 0, y: 0, width: 640, height: 32)
        bar.layoutSubtreeIfNeeded()
        let normal = bar.nameField.frame.width
        bar.nameField.isEditable = true   // the state beginRename() sets, without a pointer
        bar.needsLayout = true
        bar.layoutSubtreeIfNeeded()
        #expect(bar.accountField.isHidden)
        #expect(bar.nameField.frame.width > normal)
        bar.nameField.isEditable = false
        bar.needsLayout = true
        bar.layoutSubtreeIfNeeded()
        #expect(!bar.accountField.isHidden)
    }
}
