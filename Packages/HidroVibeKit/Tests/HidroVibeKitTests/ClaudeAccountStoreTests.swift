import Foundation
import Testing
@testable import HidroVibeKit

private final class CountingSecretStore: SecretStore, @unchecked Sendable {
    let inner = MemorySecretStore()
    private let lock = NSLock()
    private var count = 0
    var reads: Int { lock.withLock { count } }
    func read(_ key: String) throws -> Data? { lock.withLock { count += 1 }; return try inner.read(key) }
    func write(_ key: String, _ value: Data) throws { try inner.write(key, value) }
    func delete(_ key: String) throws { try inner.delete(key) }
}

private struct FailingSecretStore: SecretStore {
    func read(_ key: String) throws -> Data? { throw KeychainError(status: -25293) }
    func write(_ key: String, _ value: Data) throws {}
    func delete(_ key: String) throws {}
}

@Suite("ClaudeAccountStore")
struct ClaudeAccountStoreTests {
    static let tokenA = "sk-ant-oat01-" + String(repeating: "a", count: 40)
    static let tokenB = "sk-ant-oat01-" + String(repeating: "b", count: 40)
    let clock = Date(timeIntervalSince1970: 1_760_000_000)

    func store(_ root: URL, _ secrets: any SecretStore = MemorySecretStore()) -> ClaudeAccountStore {
        let fixed = clock
        return ClaudeAccountStore(root: root, secrets: secrets, now: { fixed })
    }

    @Test func addKeepsTheTokenInSecretsAndOnlyTheListOnDisk() throws {
        let root = try makeTempDir(), secrets = MemorySecretStore()
        let account = try store(root, secrets).add(name: "  Cont 2 ", token: Self.tokenA)
        #expect(account.name == "Cont 2")
        #expect(secrets.keys == [ClaudeAccountStore.secretKey(account.id)])
        let file = try String(contentsOf: root.appendingPathComponent("claude-accounts.json"), encoding: .utf8)
        #expect(!file.contains(Self.tokenA))
        let reloaded = store(root, secrets)
        #expect(reloaded.accounts == [account])
        #expect(reloaded.lookup(account.id) == .token(Self.tokenA))
        #expect(account.renewBy == Calendar(identifier: .gregorian).date(byAdding: .year, value: 1, to: clock))
    }

    @Test func namesAreRequiredUniqueAndNeverMain() throws {
        let s = store(try makeTempDir())
        #expect(throws: ClaudeAccountError.emptyName) { try s.add(name: "   ", token: Self.tokenA) }
        #expect(throws: ClaudeAccountError.nameTaken("Main")) { try s.add(name: "main", token: Self.tokenA) }
        let first = try s.add(name: "Cont 2", token: Self.tokenA)
        #expect(throws: ClaudeAccountError.nameTaken("Cont 2")) { try s.add(name: "cont 2", token: Self.tokenB) }
        let second = try s.add(name: "Cont 3", token: Self.tokenB)
        #expect(throws: ClaudeAccountError.nameTaken("Cont 2")) { try s.rename(second.id, to: "CONT 2") }
        try s.rename(first.id, to: "Personal")
        try s.rename(first.id, to: "personal") // its own name in another case is fine
        #expect(s.name(of: first.id) == "personal")
        #expect(s.name(of: nil) == "Main")
        #expect(s.name(of: UUID()) == "Main")
        #expect(try s.validatedName("  Work ") == "Work")
        #expect(throws: ClaudeAccountError.nameTaken("Cont 3")) { try s.validatedName("cont 3") }
        #expect(try s.validatedName("Cont 3", excluding: second.id) == "Cont 3")
    }

    @Test func anImplausibleTokenSavesNothing() throws {
        let root = try makeTempDir(), secrets = MemorySecretStore()
        let s = store(root, secrets)
        #expect(throws: ClaudeAccountError.implausibleToken) { try s.add(name: "Cont 2", token: "hello") }
        #expect(s.accounts.isEmpty)
        #expect(secrets.keys.isEmpty)
    }

    @Test func removeDeletesTheTokenAndResetsTheDefault() throws {
        let secrets = MemorySecretStore()
        let s = store(try makeTempDir(), secrets)
        let account = try s.add(name: "Cont 2", token: Self.tokenA)
        try s.setDefault(account.id)
        #expect(s.defaultAccountId == account.id)
        try s.remove(account.id)
        #expect(s.accounts.isEmpty)
        #expect(s.defaultAccountId == nil)
        #expect(secrets.keys.isEmpty)
        #expect(s.lookup(account.id) == .removed)
        #expect(throws: ClaudeAccountError.unknownAccount) { try s.setDefault(account.id) }
    }

    // the list came over to another Mac, the Keychain item did not.
    @Test func aListEntryWithoutItsKeychainItemIsMissingNotRemoved() throws {
        let root = try makeTempDir(), secrets = MemorySecretStore()
        let account = try store(root, secrets).add(name: "Cont 2", token: Self.tokenA)
        try secrets.delete(ClaudeAccountStore.secretKey(account.id))
        #expect(store(root, secrets).lookup(account.id) == .missing(accountName: "Cont 2"))
    }

    @Test func aKeychainErrorIsUnreadable() throws {
        let root = try makeTempDir()
        let account = try store(root).add(name: "Cont 2", token: Self.tokenA)
        #expect(store(root, FailingSecretStore()).lookup(account.id)
                == .unreadable(accountName: "Cont 2", reason: "Keychain error -25293"))
    }

    @Test func theKeychainIsReadOncePerAccountPerRun() throws {
        let root = try makeTempDir(), counting = CountingSecretStore()
        let account = try store(root, counting).add(name: "Cont 2", token: Self.tokenA)
        let fresh = store(root, counting)
        _ = fresh.lookup(account.id); _ = fresh.lookup(account.id); _ = fresh.lookup(account.id)
        #expect(counting.reads == 1)
    }

    @Test func replaceTokenUpdatesTheDateAndTheCachedToken() throws {
        let root = try makeTempDir(), secrets = MemorySecretStore()
        let now = Box(clock)
        let s = ClaudeAccountStore(root: root, secrets: secrets, now: { now.value })
        let account = try s.add(name: "Cont 2", token: Self.tokenA)
        #expect(s.lookup(account.id) == .token(Self.tokenA))
        now.value = clock.addingTimeInterval(86_400)
        try s.replaceToken(account.id, token: Self.tokenB)
        #expect(s.lookup(account.id) == .token(Self.tokenB))
        #expect(s.accounts.first?.tokenSavedAt == clock.addingTimeInterval(86_400))
        #expect(throws: ClaudeAccountError.unknownAccount) { try s.replaceToken(UUID(), token: Self.tokenB) }
    }

    @Test func aCorruptListIsBackedUpBeforeTheFirstWrite() throws {
        let root = try makeTempDir()
        let file = root.appendingPathComponent("claude-accounts.json")
        try Data("not json".utf8).write(to: file)
        let s = store(root)
        #expect(s.accounts.isEmpty)
        try s.add(name: "Cont 2", token: Self.tokenA)
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(names.contains { $0.hasPrefix("claude-accounts.json.bak-") })
        #expect(store(root).accounts.count == 1)
    }

    @Test func anUnreadableListIsBackedUpNotReplaced() throws {
        let root = try makeTempDir()
        try store(root).add(name: "Cont 2", token: Self.tokenA)
        let file = root.appendingPathComponent("claude-accounts.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        let s = store(root)
        #expect(s.accounts.isEmpty)
        try s.add(name: "Cont 3", token: Self.tokenB)
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(names.contains { $0.hasPrefix("claude-accounts.json.bak-") })
    }

    // A list that can't be read is not a list without accounts: no console may fall back to Main, and no
    // record may be rewritten, until the user's next write sets the file aside.
    @Test func whileTheListIsCorruptEveryAccountIsUnreadableNeverRemoved() throws {
        let root = try makeTempDir(), secrets = MemorySecretStore()
        let account = try store(root, secrets).add(name: "Cont 2", token: Self.tokenA)
        try Data("not json".utf8).write(to: root.appendingPathComponent("claude-accounts.json"))
        let s = store(root, secrets)
        #expect(s.listUnreadable)
        let unreadable = ClaudeCredentialLookup.unreadable(accountName: "That Claude account",
                                                           reason: "claude-accounts.json can't be read")
        #expect(s.lookup(account.id) == unreadable)
        #expect(s.lookup(UUID()) == unreadable)
        // The user's next write backs the file up; from then on the list is the truth again.
        let added = try s.add(name: "Cont 3", token: Self.tokenB)
        #expect(!s.listUnreadable)
        #expect(s.lookup(added.id) == .token(Self.tokenB))
        #expect(s.lookup(account.id) == .removed)
        #expect(!store(root, secrets).listUnreadable)
    }

    @Test func whileTheListCannotBeOpenedEveryAccountIsUnreadable() throws {
        let root = try makeTempDir()
        let account = try store(root).add(name: "Cont 2", token: Self.tokenA)
        let file = root.appendingPathComponent("claude-accounts.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        let s = store(root)
        #expect(s.listUnreadable)
        #expect(s.lookup(account.id) == .unreadable(accountName: "That Claude account",
                                                     reason: "claude-accounts.json can't be read"))
    }

    @Test func aReadableListIsNotUnreadable() throws {
        let root = try makeTempDir()
        #expect(!store(root).listUnreadable) // no file yet
        try store(root).add(name: "Cont 2", token: Self.tokenA)
        #expect(!store(root).listUnreadable)
    }

    @Test func replaceTokenKeepsTheCacheInStepWithTheKeychainWhenTheListWriteFails() throws {
        let root = try makeTempDir(), secrets = MemorySecretStore()
        let s = store(root, secrets)
        let account = try s.add(name: "Cont 2", token: Self.tokenA)
        let file = root.appendingPathComponent("claude-accounts.json")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(throws: (any Error).self) { try s.replaceToken(account.id, token: Self.tokenB) }
        #expect(s.lookup(account.id) == .token(Self.tokenB))
        #expect(s.accounts.first?.tokenSavedAt == clock)
    }

    @Test func plausibleTokens() {
        #expect(ClaudeToken.isPlausible(Self.tokenA))
        #expect(!ClaudeToken.isPlausible("sk-ant-oat01-short"))
        #expect(!ClaudeToken.isPlausible("sk-ant-api03-" + String(repeating: "a", count: 40)))
        #expect(!ClaudeToken.isPlausible(Self.tokenA + " "))
    }
}
