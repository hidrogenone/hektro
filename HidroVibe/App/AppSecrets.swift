import Foundation
import HidroVibeKit

/// Where Hektro keeps secrets. DEBUG `HEKTRO_SECRETS=memory` keeps
/// everything out of the Keychain (UI tests); otherwise the service is this build's bundle id, so a
/// Debug build (com.hidrogenone.Hektro.dev) never reads or replaces the installed app's items.
enum AppSecrets {
    static func store(environment: [String: String] = ProcessInfo.processInfo.environment) -> any SecretStore {
        #if DEBUG
        if environment["HEKTRO_SECRETS"] == "memory" { return MemorySecretStore() }
        #endif
        return KeychainSecretStore(service: Bundle.main.bundleIdentifier ?? KeychainSecretStore.defaultService)
    }
}
