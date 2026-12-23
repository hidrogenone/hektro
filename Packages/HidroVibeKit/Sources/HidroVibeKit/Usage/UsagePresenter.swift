import Foundation

public enum UsageLevel: Equatable, Sendable {
    case normal, warning, critical
}

/// One account's part of the pill: `Main 42% 5h · 18% wk`, `Cont 2 —` before any numbers, or, when a window is full,
/// when the account is free again: `Main 100% wk → Sat 08:00`.
public struct UsageSegment: Equatable, Sendable, Identifiable {
    public var account: UUID?
    public var text: String
    public var level: UsageLevel
    public var id: String { account?.uuidString ?? "main" }
}

public struct UsageDetailRow: Equatable, Sendable, Identifiable {
    public var title: String
    /// "42%", "reset" or "—".
    public var value: String
    /// For the meter; nil when there is no current number.
    public var percent: Int?
    /// "resets 21:40 · in 3h 40m" / "resets Fri 09:00 · in 15h" / "resets 29 Oct, 08:00 · in 13d 15h"; nil when
    /// unknown or passed.
    public var reset: String?
    public var id: String { title }
}

public struct UsageAccountDetail: Equatable, Sendable, Identifiable {
    public var account: UUID?
    public var name: String
    public var rows: [UsageDetailRow]
    /// "updated just now", "updated 2 min ago", "updated 3 h ago" or "no numbers yet".
    public var updated: String
    public var id: String { account?.uuidString ?? "main" }
}

/// Turns a `UsageBook` into the pill and popover text. Pure: the clock, calendar and locale are inputs.
public enum UsagePresenter {
    public static let warningPercent = 80
    public static let criticalPercent = 95

    public static func level(_ percents: [Int?]) -> UsageLevel {
        let top = percents.compactMap { $0 }.max() ?? 0
        if top >= criticalPercent { return .critical }
        if top >= warningPercent { return .warning }
        return .normal
    }

    /// The accounts the pill lists: all of `accounts` (Main, then the token accounts in Settings order) once any Claude
    /// console has reported, even those with no console running; none before that, so the pill stays hidden.
    static func listed(_ book: UsageBook, _ accounts: [UUID?]) -> [UUID?] {
        guard !book.order.isEmpty else { return [] }
        var seen = Set<UUID?>()
        return accounts.filter { seen.insert($0).inserted }
    }

    public static func segments(_ book: UsageBook, accounts: [UUID?], names: (UUID?) -> String, now: Date,
                                calendar: Calendar = .current, locale: Locale = .current) -> [UsageSegment] {
        listed(book, accounts).map { account in
            let name = names(account)
            guard let usage = book.accounts[account],
                  usage.fiveHour != nil || usage.sevenDay != nil || !usage.modelScoped.isEmpty else {
                return UsageSegment(account: account, text: "\(name) —", level: .normal)
            }
            let windows = [("5h", usage.fiveHour), ("wk", usage.sevenDay)] + usage.modelScoped.map { ($0.label, $0.window) }
            let level = level(windows.map { current($0.1, now: now) })
            if level == .critical, let (short, window, reset) = blocking(windows, now: now) {
                let text = "\(name) \(window.percent)% \(short) → \(resetText(reset, now: now, calendar: calendar, locale: locale))"
                return UsageSegment(account: account, text: text, level: level)
            }
            let text = "\(name) \(value(usage.fiveHour, now: now)) 5h · \(value(usage.sevenDay, now: now)) wk"
            return UsageSegment(account: account, text: text, level: level)
        }
    }

    /// Of the full windows (at least `criticalPercent`), the one that resets last: the account is free only then.
    /// Nil when a full window has no reset time (when it frees is unknown).
    static func blocking(_ windows: [(String, UsageWindow?)], now: Date) -> (String, UsageWindow, Date)? {
        var latest: (String, UsageWindow, Date)?
        for (short, window) in windows {
            guard let window, let percent = current(window, now: now), percent >= criticalPercent else { continue }
            guard let reset = window.resetsAt else { return nil }
            if latest.map({ reset > $0.2 }) ?? true { latest = (short, window, reset) }
        }
        return latest
    }

    public static func details(_ book: UsageBook, accounts: [UUID?], names: (UUID?) -> String, now: Date,
                               calendar: Calendar = .current, locale: Locale = .current) -> [UsageAccountDetail] {
        listed(book, accounts).map { account in
            let usage = book.accounts[account] ?? AccountUsage()
            var rows = [row("Current session", usage.fiveHour, now: now, calendar: calendar, locale: locale),
                        row("Current week", usage.sevenDay, now: now, calendar: calendar, locale: locale)]
            for scoped in usage.modelScoped {
                let title = scoped.label.localizedCaseInsensitiveContains("week") ? scoped.label : "\(scoped.label) week"
                rows.append(row(title, scoped.window, now: now, calendar: calendar, locale: locale))
            }
            return UsageAccountDetail(account: account, name: names(account), rows: rows,
                                      updated: updated(usage.updatedAt, now: now))
        }
    }

    /// Same day → "21:40"; within the next 6 days → "Fri 09:00"; later → "29 Oct, 08:00". 24-hour clock.
    public static func resetText(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        if calendar.isDate(date, inSameDayAs: now) {
            formatter.setLocalizedDateFormatFromTemplate("Hm")
        } else if days < 7 {
            formatter.setLocalizedDateFormatFromTemplate("EEEHm")
        } else {
            formatter.setLocalizedDateFormatFromTemplate("dMMMHm")
        }
        return formatter.string(from: date)
    }

    /// "in 25 min", "in 3h 10m", "in 1d 9h". Minutes round up, so a reset ahead never reads "in 0 min".
    public static func countdown(to date: Date, now: Date) -> String {
        let minutes = max(1, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
        if minutes < 60 { return "in \(minutes) min" }
        let hours = minutes / 60
        if hours < 24 { return minutes % 60 == 0 ? "in \(hours)h" : "in \(hours)h \(minutes % 60)m" }
        return hours % 24 == 0 ? "in \(hours / 24)d" : "in \(hours / 24)d \(hours % 24)h"
    }

    public static func updated(_ date: Date?, now: Date) -> String {
        guard let date else { return "no numbers yet" }
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "updated just now" }
        if seconds < 3600 { return "updated \(Int(seconds / 60)) min ago" }
        return "updated \(Int(seconds / 3600)) h ago"
    }

    /// A window's current number: nil when it is missing or its reset time has passed.
    static func current(_ window: UsageWindow?, now: Date) -> Int? {
        guard let window else { return nil }
        if let reset = window.resetsAt, reset <= now { return nil }
        return window.percent
    }

    static func value(_ window: UsageWindow?, now: Date) -> String {
        guard let window else { return "—" }
        if let reset = window.resetsAt, reset <= now { return "reset" }
        return "\(window.percent)%"
    }

    static func row(_ title: String, _ window: UsageWindow?, now: Date, calendar: Calendar, locale: Locale) -> UsageDetailRow {
        let percent = current(window, now: now)
        let reset = percent == nil ? nil : window?.resetsAt.map {
            "resets \(resetText($0, now: now, calendar: calendar, locale: locale)) · \(countdown(to: $0, now: now))"
        }
        return UsageDetailRow(title: title, value: value(window, now: now), percent: percent, reset: reset)
    }
}
