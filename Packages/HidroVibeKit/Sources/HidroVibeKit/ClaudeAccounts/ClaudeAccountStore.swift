import Foundation

/// The token accounts: the list in `claude-accounts.json` in the data folder (no secret in
/// it), each token one item in `secrets` under `claude-account.<uuid>`. A token read once is kept in
/// memory for the run, so reopening a project reads the Keychain once per account, not per console.
public final class ClaudeAccountStore: @unchecked Sendable {
    public static let fileName = "claude-accounts.json"
    public static let mainName = "Main"
    /// Who a console's account is while the list can't be read.
    public static let unknownAccountName = "That Claude account"
    public static func secretKey(_ id: UUID) -> String { "claude-account.\(id.uuidString.lowercased())" }

    private struct File: Codable, Equatable {
        var accounts: [ClaudeAccount] = []
        var defaultAccountId: UUID?
    }

    private let file: URL
    private let secrets: any SecretStore
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var state: File
    /// The file exists but is not readable: it is moved aside before the first write.
    private var corrupt: Bool
    private var tokens: [UUID: String] = [:]

    public init(root: URL, secrets: any SecretStore, now: @escaping @Sendable () -> Date = { Date() }) {
        file = root.appendingPathComponent(Self.fileName)
        self.secrets = secrets
        self.now = now
        if let data = try? Data(contentsOf: file) {
            let decoded = try? WorkspaceStore.decoder.decode(File.self, from: data)
            state = decoded ?? File()
            corrupt = decoded == nil
        } else {
            state = File()
            // An existing file that cannot be read is not "no list": it is moved aside before the first write.
            corrupt = FileManager.default.fileExists(atPath: file.path)
        }
    }

    public var accounts: [ClaudeAccount] { lock.withLock { state.accounts } }
    /// `claude-accounts.json` exists but can't be read: every lookup is `.unreadable`, never
    /// `.removed`, until a write sets the file aside. Settings says so.
    public var listUnreadable: Bool { lock.withLock { corrupt } }
    /// The account new consoles use; nil = Main.
    public var defaultAccountId: UUID? { lock.withLock { state.defaultAccountId } }

    /// The account's name; "Main" for nil or an id that is not in the list.
    public func name(of id: UUID?) -> String {
        lock.withLock { id.flatMap { id in state.accounts.first { $0.id == id }?.name } ?? Self.mainName }
    }

    @discardableResult
    public func add(name: String, token: String) throws -> ClaudeAccount {
        try lock.withLock {
            let clean = try validName(name, excluding: nil)
            guard ClaudeToken.isPlausible(token) else { throw ClaudeAccountError.implausibleToken }
            let stamp = now()
            let account = ClaudeAccount(id: UUID(), name: clean, addedAt: stamp, tokenSavedAt: stamp)
            try secrets.write(Self.secretKey(account.id), Data(token.utf8))
            var next = state
            next.accounts.append(account)
            do { try write(next) } catch {
                try? secrets.delete(Self.secretKey(account.id))
                throw error
            }
            state = next
            tokens[account.id] = token
            return account
        }
    }

    public func rename(_ id: UUID, to name: String) throws {
        try lock.withLock {
            guard let index = state.accounts.firstIndex(where: { $0.id == id }) else { throw ClaudeAccountError.unknownAccount }
            var next = state
            next.accounts[index].name = try validName(name, excluding: id)
            try write(next)
            state = next
        }
    }

    public func replaceToken(_ id: UUID, token: String) throws {
        try lock.withLock {
            guard let index = state.accounts.firstIndex(where: { $0.id == id }) else { throw ClaudeAccountError.unknownAccount }
            guard ClaudeToken.isPlausible(token) else { throw ClaudeAccountError.implausibleToken }
            try secrets.write(Self.secretKey(id), Data(token.utf8))
            tokens[id] = token // the cache always matches the Keychain, even if the list write below fails
            var next = state
            next.accounts[index].tokenSavedAt = now()
            try write(next)
            state = next
        }
    }

    /// The list first, then the token: a failed delete leaves an orphan item, never a listed account without one.
    public func remove(_ id: UUID) throws {
        try lock.withLock {
            guard let index = state.accounts.firstIndex(where: { $0.id == id }) else { throw ClaudeAccountError.unknownAccount }
            var next = state
            next.accounts.remove(at: index)
            if next.defaultAccountId == id { next.defaultAccountId = nil }
            try write(next)
            state = next
            tokens[id] = nil
            try? secrets.delete(Self.secretKey(id))
        }
    }

    public func setDefault(_ id: UUID?) throws {
        try lock.withLock {
            if let id, !state.accounts.contains(where: { $0.id == id }) { throw ClaudeAccountError.unknownAccount }
            var next = state
            next.defaultAccountId = id
            try write(next)
            state = next
        }
    }

    /// While the list can't be read, every id is `.unreadable` (never `.removed`): a console that can't
    /// know its account must not move to Main or have its record rewritten.
    public func lookup(_ id: UUID) -> ClaudeCredentialLookup {
        lock.withLock {
            if corrupt {
                return .unreadable(accountName: state.accounts.first { $0.id == id }?.name ?? Self.unknownAccountName,
                                   reason: "\(Self.fileName) can't be read")
            }
            guard let account = state.accounts.first(where: { $0.id == id }) else { return .removed }
            if let cached = tokens[id] { return .token(cached) }
            do {
                guard let data = try secrets.read(Self.secretKey(id)),
                      let token = String(data: data, encoding: .utf8), !token.isEmpty else {
                    return .missing(accountName: account.name)
                }
                tokens[id] = token
                return .token(token)
            } catch {
                return .unreadable(accountName: account.name, reason: String(describing: error))
            }
        }
    }

    /// The cleaned name, or the error Add or Rename would throw, so the UI can check a name before the sign-in.
    public func validatedName(_ name: String, excluding id: UUID? = nil) throws -> String {
        try lock.withLock { try validName(name, excluding: id) }
    }

    // MARK: Private (call with the lock held)

    private func validName(_ name: String, excluding id: UUID?) throws -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw ClaudeAccountError.emptyName }
        if clean.lowercased() == Self.mainName.lowercased() { throw ClaudeAccountError.nameTaken(Self.mainName) }
        if let taken = state.accounts.first(where: { $0.id != id && $0.name.lowercased() == clean.lowercased() }) {
            throw ClaudeAccountError.nameTaken(taken.name)
        }
        return clean
    }

    private func write(_ next: File) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if corrupt, fm.fileExists(atPath: file.path) {
            let stamp = DateFormatter()
            stamp.locale = Locale(identifier: "en_US_POSIX")
            stamp.dateFormat = "yyyyMMdd-HHmmss"
            let backup = file.deletingLastPathComponent()
                .appendingPathComponent("\(Self.fileName).bak-\(stamp.string(from: Date()))")
            try? fm.removeItem(at: backup)
            try fm.moveItem(at: file, to: backup)
        }
        try WorkspaceStore.encoder.encode(next).write(to: file, options: .atomic)
        corrupt = false
    }
}
