import Foundation
import Security

/// Small secrets kept between launches: the tokens of added Claude accounts. Values are opaque bytes.
public protocol SecretStore: Sendable {
    func read(_ key: String) throws -> Data?
    func write(_ key: String, _ value: Data) throws
    func delete(_ key: String) throws
}

public struct KeychainError: Error, Equatable, CustomStringConvertible {
    public let status: OSStatus
    public init(status: OSStatus) { self.status = status }
    public var description: String { "Keychain error \(status)" }
}

/// Generic-password items in the file-based login keychain, one per key, all under one service.
/// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` is NOT enforced there on macOS (it needs the
/// data-protection keychain, which this store does not use), so these items can migrate to another Mac
/// (Migration Assistant, Time Machine).
public struct KeychainSecretStore: SecretStore {
    public static let defaultService = "com.hidrogenone.Hektro"
    public let service: String

    public init(service: String = KeychainSecretStore.defaultService) {
        self.service = service
    }

    private func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: key]
    }

    public func read(_ key: String) throws -> Data? {
        var query = query(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return result as? Data
    }

    public func write(_ key: String, _ value: Data) throws {
        let updated = SecItemUpdate(query(key) as CFDictionary, [kSecValueData as String: value] as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw KeychainError(status: updated) }
        var add = query(key)
        add[kSecValueData as String] = value
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func delete(_ key: String) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}

/// In-memory store for tests and for DEBUG UI checks (`HEKTRO_SECRETS=memory`).
public final class MemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data]

    public init(_ values: [String: Data] = [:]) {
        self.values = values
    }

    public func read(_ key: String) throws -> Data? {
        lock.withLock { values[key] }
    }

    public func write(_ key: String, _ value: Data) throws {
        lock.withLock { values[key] = value }
    }

    public func delete(_ key: String) throws {
        lock.withLock { values[key] = nil }
    }

    public var keys: Set<String> {
        lock.withLock { Set(values.keys) }
    }
}
