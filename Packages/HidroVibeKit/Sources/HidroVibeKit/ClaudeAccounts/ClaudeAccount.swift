import Foundation

/// A Claude subscription added in Settings ▸ Agents. Main — the existing
/// `~/.claude` sign-in — is not an entry: a console with no account id runs on Main.
public struct ClaudeAccount: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var addedAt: Date
    public var tokenSavedAt: Date

    public init(id: UUID, name: String, addedAt: Date, tokenSavedAt: Date) {
        self.id = id; self.name = name; self.addedAt = addedAt; self.tokenSavedAt = tokenSavedAt
    }

    /// `claude setup-token` tokens last one year (code.claude.com/docs/en/authentication).
    public var renewBy: Date {
        Calendar(identifier: .gregorian).date(byAdding: .year, value: 1, to: tokenSavedAt) ?? tokenSavedAt
    }
}

/// What a console gets for its account at launch. Only `.removed` falls back to Main.
public enum ClaudeCredentialLookup: Equatable, Sendable {
    case token(String)
    /// No such account in the list: the user removed it.
    case removed
    /// The account is listed but its Keychain item is gone (e.g. the Keychain came from another Mac).
    case missing(accountName: String)
    /// The Keychain refused (locked, access prompt denied).
    case unreadable(accountName: String, reason: String)
}

public enum ClaudeAccountError: Error, Equatable, CustomStringConvertible {
    case emptyName
    case nameTaken(String)
    case unknownAccount
    case implausibleToken

    public var description: String {
        switch self {
        case .emptyName: "Give the account a name."
        case .nameTaken(let name): "There is already an account named \(name)."
        case .unknownAccount: "That account no longer exists."
        case .implausibleToken: "That isn't a Claude token (it starts with \(ClaudeToken.prefix))."
        }
    }
}

/// The token `claude setup-token` prints.
public enum ClaudeToken {
    public static let prefix = "sk-ant-oat01-"
    /// Measured on real setup-token output.
    public static let expectedLength = 108
    static let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")

    public static func isPlausible(_ token: String) -> Bool {
        token.hasPrefix(prefix) && token.count >= prefix.count + 20 && token.allSatisfy { allowed.contains($0) }
    }
}
