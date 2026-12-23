import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Usage book")
struct UsageBookTests {
    let t0 = Date(timeIntervalSince1970: 1_792_080_000)
    let cont2 = UUID()

    func w(_ percent: Int, _ resetOffset: TimeInterval?) -> UsageWindow {
        UsageWindow(percent: percent, resetsAt: resetOffset.map { t0.addingTimeInterval($0) })
    }
    func snap(_ five: UsageWindow?, _ week: UsageWindow? = nil) -> UsageSnapshot {
        UsageSnapshot(fiveHour: five, sevenDay: week)
    }

    @Test func accountsAppearOnTheirFirstStatusLineEvenWithoutNumbers() {
        var book = UsageBook()
        book.record(UsageSnapshot(), account: cont2, at: t0)
        book.record(snap(w(10, 3600)), account: nil, at: t0)
        book.record(UsageSnapshot(), account: cont2, at: t0 + 5)
        #expect(book.order == [cont2, nil])
        #expect(book.accounts[cont2] == AccountUsage())
        #expect(book.accounts[nil]?.fiveHour == w(10, 3600))
        #expect(book.accounts[nil]?.updatedAt == t0)
    }

    @Test func anIdleConsoleResendingOldNumbersDoesNotWin() {
        var book = UsageBook()
        book.record(snap(w(40, 3600)), account: nil, at: t0)      // the busy console
        book.record(snap(w(25, 3600)), account: nil, at: t0 + 30) // an idle one, same window, older number
        #expect(book.accounts[nil]?.fiveHour?.percent == 40)
        #expect(book.accounts[nil]?.updatedAt == t0)               // nothing changed
    }

    @Test func aLaterWindowReplacesAnEarlierOne() {
        var book = UsageBook()
        book.record(snap(w(90, 60)), account: nil, at: t0)
        book.record(snap(w(3, 5 * 3600 + 600)), account: nil, at: t0 + 120) // a new window after the reset
        #expect(book.accounts[nil]?.fiveHour == w(3, 5 * 3600 + 600))
        book.record(snap(w(90, 60)), account: nil, at: t0 + 150)            // the idle console again
        #expect(book.accounts[nil]?.fiveHour == w(3, 5 * 3600 + 600))
        #expect(book.accounts[nil]?.updatedAt == t0 + 120)
    }

    @Test func jitteredResetStampsAreOneWindow() {
        var book = UsageBook()
        book.record(snap(w(40, 3600)), account: nil, at: t0)
        book.record(snap(w(20, 3601)), account: nil, at: t0 + 1)
        #expect(book.accounts[nil]?.fiveHour == w(40, 3601))
    }

    @Test func missingWindowsKeepWhatWeHadAndAccountsStaySeparate() {
        var book = UsageBook()
        book.record(snap(w(40, 3600), w(10, 86_400)), account: nil, at: t0)
        book.record(snap(nil, w(11, 86_400)), account: nil, at: t0 + 5)
        book.record(snap(w(70, 3600)), account: cont2, at: t0 + 6)
        #expect(book.accounts[nil]?.fiveHour?.percent == 40)
        #expect(book.accounts[nil]?.sevenDay?.percent == 11)
        #expect(book.accounts[cont2]?.fiveHour?.percent == 70)
        #expect(book.accounts[cont2]?.sevenDay == nil)
    }

    @Test func aWindowWithAResetBeatsOneWithout() {
        #expect(UsageBook.merge(w(50, nil), w(10, 3600)) == w(10, 3600))
        #expect(UsageBook.merge(w(10, 3600), w(50, nil)) == w(10, 3600))
        #expect(UsageBook.merge(w(10, nil), w(5, nil)) == w(5, nil))
        #expect(UsageBook.merge(nil, w(5, nil)) == w(5, nil))
        #expect(UsageBook.merge(w(5, nil), nil) == w(5, nil))
        #expect(UsageBook.merge(nil, nil) == nil)
    }

    @Test func scopedWindowsMergeByLabel() {
        var book = UsageBook()
        func fable(_ percent: Int) -> UsageSnapshot {
            UsageSnapshot(modelScoped: [ScopedUsageWindow(label: "Fable", window: w(percent, 86_400))])
        }
        book.record(fable(7), account: nil, at: t0)
        book.record(fable(5), account: nil, at: t0 + 1)
        book.record(fable(9), account: nil, at: t0 + 2)
        #expect(book.accounts[nil]?.modelScoped == [ScopedUsageWindow(label: "Fable", window: w(9, 86_400))])
        #expect(book.accounts[nil]?.updatedAt == t0 + 2)
    }
}
