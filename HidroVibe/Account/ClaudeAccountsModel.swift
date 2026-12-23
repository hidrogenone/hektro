import Foundation
import HidroVibeKit
import Observation

/// One account a Claude console can run on; `accountId` nil = Main.
struct ClaudeAccountChoice: Equatable, Identifiable {
    let accountId: UUID?
    let name: String
    var id: String { accountId?.uuidString ?? "main" }
}

/// Which account a new console gets. `.specific(nil)` = Main.
enum ClaudeAccountSelection: Equatable {
    case defaultAccount
    case specific(UUID?)
}

/// The token accounts for Settings, menus and card labels, over the kit's `ClaudeAccountStore`.
@Observable
@MainActor
final class ClaudeAccountsModel {
    @ObservationIgnored let store: ClaudeAccountStore
    private(set) var accounts: [ClaudeAccount] = []
    private(set) var defaultAccountId: UUID?
    /// `claude-accounts.json` can't be read: consoles on a token account don't start.
    private(set) var listUnreadable = false
    /// After every change (add, rename, renew, remove, default), so the board relabels its cards.
    @ObservationIgnored var onChange: (() -> Void)?

    init(store: ClaudeAccountStore) {
        self.store = store
        accounts = store.accounts
        defaultAccountId = store.defaultAccountId
        listUnreadable = store.listUnreadable
    }

    /// The data folder's list; tokens in the Keychain under this build's bundle id.
    static func live(root: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> ClaudeAccountsModel {
        ClaudeAccountsModel(store: ClaudeAccountStore(root: root, secrets: AppSecrets.store(environment: environment)))
    }

    var hasAccounts: Bool { !accounts.isEmpty }

    /// Main first, then the token accounts in the order they were added.
    var allChoices: [ClaudeAccountChoice] {
        [ClaudeAccountChoice(accountId: nil, name: ClaudeAccountStore.mainName)]
            + accounts.map { ClaudeAccountChoice(accountId: $0.id, name: $0.name) }
    }

    /// The accounts a console on `current` can continue on; empty while only Main exists.
    func choices(excluding current: UUID?) -> [ClaudeAccountChoice] {
        hasAccounts ? allChoices.filter { $0.accountId != current } : []
    }

    func name(of id: UUID?) -> String { store.name(of: id) }
    func resolve(_ selection: ClaudeAccountSelection) -> UUID? {
        switch selection {
        case .defaultAccount: defaultAccountId
        case .specific(let id): id
        }
    }
    func lookup(_ id: UUID) -> ClaudeCredentialLookup { store.lookup(id) }
    func validatedName(_ name: String, excluding id: UUID? = nil) throws -> String { try store.validatedName(name, excluding: id) }

    @discardableResult
    func add(name: String, token: String) throws -> ClaudeAccount {
        defer { reload() }
        return try store.add(name: name, token: token)
    }
    func rename(_ id: UUID, to name: String) throws { defer { reload() }; try store.rename(id, to: name) }
    func replaceToken(_ id: UUID, token: String) throws { defer { reload() }; try store.replaceToken(id, token: token) }
    func remove(_ id: UUID) throws { defer { reload() }; try store.remove(id) }
    func setDefault(_ id: UUID?) throws { defer { reload() }; try store.setDefault(id) }

    /// Remove, after the user confirms: the token is deleted from this Mac. `confirm` gets
    /// the question and the explanation and returns the answer; false = nothing changed.
    @discardableResult
    func remove(_ id: UUID, confirm: (_ message: String, _ informative: String) -> Bool) throws -> Bool {
        guard confirm("Remove \(name(of: id))?",
                      "Its token is deleted from this Mac; its consoles use Main at their next start.") else { return false }
        try remove(id)
        return true
    }

    private func reload() {
        accounts = store.accounts
        defaultAccountId = store.defaultAccountId
        listUnreadable = store.listUnreadable
        onChange?()
    }

    /// Why a lookup cannot launch a console; nil for a usable token.
    static func problem(_ lookup: ClaudeCredentialLookup) -> String? {
        switch lookup {
        case .token: nil
        case .removed: "That Claude account was removed."
        case .missing(let name): "\(name) has no token on this Mac — Settings ▸ Agents ▸ Renew token"
        case .unreadable(let name, let reason): "Couldn't read the token for \(name) (\(reason))"
        }
    }
}
