import Foundation

/// Why a Claude turn ended on an API error: the `error` of a `StopFailure` hook
/// (code.claude.com/docs/en/hooks lists the values).
public enum StopFailureKind: Equatable, Sendable {
    /// The account reached a usage or rate limit: the card offers "Continue on <other account>".
    case usageLimit
    /// The credential no longer works, e.g. an expired or revoked token.
    case authentication
    case other(String)

    public static let usageLimitErrors: Set<String> = ["rate_limit"]
    public static let authenticationErrors: Set<String> = ["authentication_failed", "oauth_org_not_allowed"]

    public init(error: String?) {
        let value = error ?? "unknown"
        if Self.usageLimitErrors.contains(value) { self = .usageLimit }
        else if Self.authenticationErrors.contains(value) { self = .authentication }
        else { self = .other(value) }
    }
}
