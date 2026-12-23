import Foundation

/// What one Claude account's consoles have reported.
public struct AccountUsage: Equatable, Sendable {
    public var fiveHour: UsageWindow?
    public var sevenDay: UsageWindow?
    public var modelScoped: [ScopedUsageWindow]
    /// When a status line last changed one of the numbers; nil until the first limits arrive.
    public var updatedAt: Date?

    public init(fiveHour: UsageWindow? = nil, sevenDay: UsageWindow? = nil, modelScoped: [ScopedUsageWindow] = [],
                updatedAt: Date? = nil) {
        self.fiveHour = fiveHour; self.sevenDay = sevenDay; self.modelScoped = modelScoped; self.updatedAt = updatedAt
    }
}

/// Usage per Claude account (nil = Main), merged across that account's consoles.
public struct UsageBook: Equatable, Sendable {
    /// Two reset times this close are one window: Claude's reset stamps can move a little between responses, while a
    /// new window always resets hours after the old one.
    public static let sameWindowTolerance: TimeInterval = 10 * 60

    public private(set) var accounts: [UUID?: AccountUsage] = [:]
    /// Accounts in the order their first status line arrived.
    public private(set) var order: [UUID?] = []

    public init() {}

    /// A book read back from `usage.json` (UsageBookFile); `order` lists each key of `accounts` once.
    init(order: [UUID?], accounts: [UUID?: AccountUsage]) {
        self.order = order; self.accounts = accounts
    }

    /// Every status line of a Claude console lands here, with or without limits: an account is listed as soon as one
    /// of its consoles runs (shown as `—` until numbers arrive).
    public mutating func record(_ snapshot: UsageSnapshot, account: UUID?, at now: Date) {
        if accounts[account] == nil {
            accounts[account] = AccountUsage()
            order.append(account)
        }
        guard snapshot.hasLimits, var usage = accounts[account] else { return }
        let before = usage
        usage.fiveHour = Self.merge(usage.fiveHour, snapshot.fiveHour)
        usage.sevenDay = Self.merge(usage.sevenDay, snapshot.sevenDay)
        for scoped in snapshot.modelScoped {
            if let index = usage.modelScoped.firstIndex(where: { $0.label == scoped.label }) {
                usage.modelScoped[index].window = Self.merge(usage.modelScoped[index].window, scoped.window) ?? scoped.window
            } else if usage.modelScoped.count < UsageSnapshot.maxScopedWindows {
                usage.modelScoped.append(scoped)
            }
        }
        if usage != before { usage.updatedAt = now }
        accounts[account] = usage
    }

    /// The later window wins; inside one window usage only grows, so the higher percent wins. A window with a reset time
    /// beats one without; between two without, the newer arrival wins.
    public static func merge(_ old: UsageWindow?, _ new: UsageWindow?) -> UsageWindow? {
        guard let new else { return old }
        guard let old else { return new }
        switch (old.resetsAt, new.resetsAt) {
        case let (oldReset?, newReset?):
            if abs(newReset.timeIntervalSince(oldReset)) <= sameWindowTolerance {
                return UsageWindow(percent: max(old.percent, new.percent), resetsAt: max(oldReset, newReset))
            }
            return newReset > oldReset ? new : old
        case (nil, .some):
            return new
        case (.some, nil):
            return old
        case (nil, nil):
            return new
        }
    }
}
