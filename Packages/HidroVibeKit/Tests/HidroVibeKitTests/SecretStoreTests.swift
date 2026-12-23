import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Secret stores")
struct SecretStoreTests {
    @Test func memoryStoreReadsWritesAndDeletes() throws {
        let store = MemorySecretStore()
        #expect(try store.read("a") == nil)
        try store.write("a", Data([1, 2, 3]))
        try store.write("a", Data([4]))
        #expect(try store.read("a") == Data([4]))
        try store.delete("a")
        try store.delete("a") // deleting a missing key is not an error
        #expect(try store.read("a") == nil)
        #expect(store.keys.isEmpty)
    }

    /// Uses the real login keychain under a throwaway service name, and removes what it wrote.
    @Test func keychainStoreRoundTripsUnderItsOwnService() throws {
        let store = KeychainSecretStore(service: "com.hidrogenone.Hektro.tests.\(UUID().uuidString)")
        defer { try? store.delete("token") }
        #expect(try store.read("token") == nil)
        try store.write("token", Data("first".utf8))
        try store.write("token", Data("second".utf8)) // update in place
        #expect(try store.read("token") == Data("second".utf8))
        try store.delete("token")
        #expect(try store.read("token") == nil)
        try store.delete("token")
    }

    @Test func keychainStoreDefaultsToTheHektroService() {
        #expect(KeychainSecretStore().service == "com.hidrogenone.Hektro")
    }
}
