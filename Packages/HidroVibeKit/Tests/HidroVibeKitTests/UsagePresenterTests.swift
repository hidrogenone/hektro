import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Usage presenter")
struct UsagePresenterTests {
    let cont2 = UUID()
    let locale = Locale(identifier: "en_GB")
    /// Thu 15 Oct 2026, 18:00 in Bucharest (EEST, UTC+3).
    let now = ISO8601DateFormatter().date(from: "2026-10-15T15:00:00Z")!
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Bucharest")!
        return c
    }
    var both: [UUID?] { [nil, cont2] }
    func names(_ id: UUID?) -> String { id == nil ? "Main" : "Cont 2" }
    func book(_ entries: [(UUID?, UsageSnapshot)]) -> UsageBook {
        var b = UsageBook()
        for (account, snapshot) in entries { b.record(snapshot, account: account, at: now) }
        return b
    }
    func pill(_ b: UsageBook, _ accounts: [UUID?]) -> [UsageSegment] {
        UsagePresenter.segments(b, accounts: accounts, names: names, now: now, calendar: calendar, locale: locale)
    }
    func popover(_ b: UsageBook, _ accounts: [UUID?]) -> [UsageAccountDetail] {
        UsagePresenter.details(b, accounts: accounts, names: names, now: now, calendar: calendar, locale: locale)
    }

    @Test func pillReadsLikeTheDesign() {
        let b = book([(nil, UsageSnapshot(fiveHour: UsageWindow(percent: 42, resetsAt: now + 3600),
                                          sevenDay: UsageWindow(percent: 18, resetsAt: now + 86_400))),
                      (cont2, UsageSnapshot())])
        let s = pill(b, both)
        #expect(s.map(\.text) == ["Main 42% 5h · 18% wk", "Cont 2 —"])
        #expect(s.map(\.level) == [.normal, .normal])
        #expect(pill(UsageBook(), both).isEmpty)
    }

    // every subscription, even one with no console running; Main first, then Settings order.
    @Test func everyAccountIsListedOnceAnyConsoleReported() {
        let b = book([(cont2, UsageSnapshot(fiveHour: UsageWindow(percent: 19, resetsAt: now + 3600)))])
        #expect(pill(b, both).map(\.text) == ["Main —", "Cont 2 19% 5h · — wk"])
        #expect(pill(b, [nil, cont2, nil]).map(\.text) == ["Main —", "Cont 2 19% 5h · — wk"])
        let d = popover(b, both)
        #expect(d.map(\.name) == ["Main", "Cont 2"])
        #expect(d.first?.rows.map(\.value) == ["—", "—"])
        #expect(d.first?.updated == "no numbers yet")
        #expect(popover(UsageBook(), both).isEmpty)
    }

    @Test func thresholdsUseTheHighestCurrentNumber() {
        #expect(UsagePresenter.level([79, nil]) == .normal)
        #expect(UsagePresenter.level([10, 80]) == .warning)
        #expect(UsagePresenter.level([94, 3]) == .warning)
        #expect(UsagePresenter.level([95]) == .critical)
        #expect(UsagePresenter.level([nil, nil]) == .normal)
        let b = book([(nil, UsageSnapshot(fiveHour: UsageWindow(percent: 10, resetsAt: now + 60),
                                          modelScoped: [ScopedUsageWindow(label: "Fable",
                                                                          window: UsageWindow(percent: 97, resetsAt: now + 9000))]))])
        #expect(pill(b, [nil]).first?.level == .critical)
    }

    // A blocked account says when it is free again.
    @Test func aBlockedAccountShowsWhenItIsFreeAgain() {
        let tonight = ISO8601DateFormatter().date(from: "2026-10-15T18:40:00Z")!  // 21:40 in Bucharest
        let saturday = ISO8601DateFormatter().date(from: "2026-10-17T05:00:00Z")! // Sat 08:00
        let both100 = book([(nil, UsageSnapshot(fiveHour: UsageWindow(percent: 100, resetsAt: tonight),
                                                sevenDay: UsageWindow(percent: 100, resetsAt: saturday)))])
        #expect(pill(both100, [nil]).first == UsageSegment(account: nil, text: "Main 100% wk → Sat 08:00", level: .critical))
        let session = book([(nil, UsageSnapshot(fiveHour: UsageWindow(percent: 97, resetsAt: tonight),
                                                sevenDay: UsageWindow(percent: 30, resetsAt: saturday)))])
        #expect(pill(session, [nil]).first?.text == "Main 97% 5h → 21:40")
        let model = book([(nil, UsageSnapshot(fiveHour: UsageWindow(percent: 10, resetsAt: tonight),
                                              modelScoped: [ScopedUsageWindow(label: "Fable",
                                                                              window: UsageWindow(percent: 96, resetsAt: saturday))]))])
        #expect(pill(model, [nil]).first?.text == "Main 96% Fable → Sat 08:00")
        // No reset time known for a full window: the usual numbers, still red.
        let unknown = book([(nil, UsageSnapshot(fiveHour: UsageWindow(percent: 99), sevenDay: UsageWindow(percent: 20)))])
        #expect(pill(unknown, [nil]).first == UsageSegment(account: nil, text: "Main 99% 5h · 20% wk", level: .critical))
        // 80–94 % stays the usual text.
        let warning = book([(nil, UsageSnapshot(fiveHour: UsageWindow(percent: 90, resetsAt: tonight)))])
        #expect(pill(warning, [nil]).first?.text == "Main 90% 5h · — wk")
    }

    @Test func aPassedResetShowsResetNotTheOldNumber() {
        let b = book([(nil, UsageSnapshot(fiveHour: UsageWindow(percent: 99, resetsAt: now - 1),
                                          sevenDay: UsageWindow(percent: 50, resetsAt: now + 86_400)))])
        let s = pill(b, [nil])
        #expect(s.first?.text == "Main reset 5h · 50% wk")
        #expect(s.first?.level == .normal)
        #expect(popover(b, [nil]).first?.rows.first == UsageDetailRow(title: "Current session", value: "reset", percent: nil, reset: nil))
    }

    @Test func popoverRowsAndResetTimes() throws {
        let laterToday = ISO8601DateFormatter().date(from: "2026-10-15T18:40:00Z")! // 21:40 in Bucharest
        let tomorrow = ISO8601DateFormatter().date(from: "2026-10-16T06:00:00Z")!   // Fri 09:00
        let b = book([(nil, UsageSnapshot(fiveHour: UsageWindow(percent: 42, resetsAt: laterToday),
                                          sevenDay: UsageWindow(percent: 18, resetsAt: tomorrow),
                                          modelScoped: [ScopedUsageWindow(label: "Fable", window: UsageWindow(percent: 7))])),
                      (cont2, UsageSnapshot())])
        let d = popover(b, both)
        let main = try #require(d.first)
        #expect(main.name == "Main")
        #expect(main.rows.map(\.title) == ["Current session", "Current week", "Fable week"])
        #expect(main.rows[0] == UsageDetailRow(title: "Current session", value: "42%", percent: 42,
                                               reset: "resets 21:40 · in 3h 40m"))
        #expect(main.rows[1].reset == "resets Fri 09:00 · in 15h")
        #expect(main.rows[2] == UsageDetailRow(title: "Fable week", value: "7%", percent: 7, reset: nil))
        #expect(main.updated == "updated just now")
        let other = try #require(d.last)
        #expect(other.name == "Cont 2")
        #expect(other.rows.map(\.value) == ["—", "—"])
        #expect(other.updated == "no numbers yet")
    }

    @Test func countdowns() {
        #expect(UsagePresenter.countdown(to: now + 1, now: now) == "in 1 min")
        #expect(UsagePresenter.countdown(to: now + 25 * 60, now: now) == "in 25 min")
        #expect(UsagePresenter.countdown(to: now + 59 * 60 + 1, now: now) == "in 1h")
        #expect(UsagePresenter.countdown(to: now + 3 * 3600, now: now) == "in 3h")
        #expect(UsagePresenter.countdown(to: now + 3 * 3600 + 10 * 60, now: now) == "in 3h 10m")
        #expect(UsagePresenter.countdown(to: now + 33 * 3600, now: now) == "in 1d 9h")
        #expect(UsagePresenter.countdown(to: now + 48 * 3600, now: now) == "in 2d")
    }

    @Test func aLabelThatAlreadySaysWeekIsKept() throws {
        let b = book([(nil, UsageSnapshot(modelScoped: [ScopedUsageWindow(label: "Current week (Fable)",
                                                                          window: UsageWindow(percent: 7))]))])
        let main = try #require(popover(b, [nil]).first)
        #expect(main.rows.map(\.title) == ["Current session", "Current week", "Current week (Fable)"])
    }

    @Test func farResetsShowTheDate() {
        let far = ISO8601DateFormatter().date(from: "2026-10-29T06:00:00Z")! // after DST ends: 08:00 EET
        let text = UsagePresenter.resetText(far, now: now, calendar: calendar, locale: locale)
        #expect(text.contains("29") && text.contains("Oct") && text.contains("08:00"), "\(text)")
    }

    @Test func updatedTexts() {
        #expect(UsagePresenter.updated(nil, now: now) == "no numbers yet")
        #expect(UsagePresenter.updated(now - 59, now: now) == "updated just now")
        #expect(UsagePresenter.updated(now - 120, now: now) == "updated 2 min ago")
        #expect(UsagePresenter.updated(now - 3 * 3600 - 5, now: now) == "updated 3 h ago")
        #expect(UsagePresenter.updated(now + 30, now: now) == "updated just now") // clock skew
    }
}
