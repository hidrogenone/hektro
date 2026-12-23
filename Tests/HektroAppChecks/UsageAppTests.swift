import Foundation
import HidroVibeKit
import Testing
@testable import HektroAppCore

@MainActor
@Suite("Usage pill in the app", .serialized)
struct UsageAppTests {
    func limits(_ percent: Int) -> UsageSnapshot {
        UsageSnapshot(fiveHour: UsageWindow(percent: percent, resetsAt: Date().addingTimeInterval(3600)))
    }

    func pill(_ h: AccountsHarness, _ model: AppModel? = nil) -> [String] {
        let model = model ?? h.model
        return UsagePresenter.segments(model.usage, accounts: model.usageAccounts, names: h.accounts.name(of:),
                                       now: Date()).map(\.text)
    }

    @Test func statusLinesLandOnTheirConsolesAccount() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let cont2 = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        let main = try #require(h.model.spawn(.claude, permission: nil, claudeAccount: .specific(nil)))
        let second = try #require(h.model.spawn(.claude, permission: nil, claudeAccount: .specific(cont2.id)))
        h.model.receiveStatusLine(StatusLineMessage(consoleId: main, snapshot: limits(42)))
        h.model.receiveStatusLine(StatusLineMessage(consoleId: second, snapshot: UsageSnapshot()))
        #expect(h.model.usage.order == [nil, cont2.id])
        #expect(h.model.usage.accounts[nil]?.fiveHour?.percent == 42)
        #expect(pill(h) == ["Main 42% 5h · — wk", "Cont 2 —"])
    }

    @Test func unknownAndNonClaudeConsolesAreIgnored() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let shell = try #require(h.model.spawn(.zsh, permission: nil))
        h.model.receiveStatusLine(StatusLineMessage(consoleId: shell, snapshot: limits(10)))
        h.model.receiveStatusLine(StatusLineMessage(consoleId: UUID(), snapshot: limits(10)))
        #expect(h.model.usage.order.isEmpty)
        #expect(pill(h).isEmpty)
    }

    // every subscription shows, even with no console running on it.
    @Test func everyAccountIsListedWithoutAConsole() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let cont2 = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        _ = try h.accounts.add(name: "Cont 3", token: AccountsHarness.token)
        let second = try #require(h.model.spawn(.claude, permission: nil, claudeAccount: .specific(cont2.id)))
        h.model.receiveStatusLine(StatusLineMessage(consoleId: second, snapshot: limits(19)))
        #expect(pill(h) == ["Main —", "Cont 2 19% 5h · — wk", "Cont 3 —"])
    }

    // a removed account's name falls back to "Main", so the pill read "Main … | Main …".
    @Test func aRemovedAccountLeavesThePill() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let cont2 = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        let second = try #require(h.model.spawn(.claude, permission: nil, claudeAccount: .specific(cont2.id)))
        h.model.receiveStatusLine(StatusLineMessage(consoleId: second, snapshot: limits(30)))
        #expect(pill(h) == ["Main —", "Cont 2 30% 5h · — wk"])
        try h.accounts.remove(cont2.id)
        #expect(pill(h) == ["Main —"])
    }

    @Test func numbersSurviveARestart() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        h.model.loadUsage()
        let cont2 = try h.accounts.add(name: "Cont 2", token: AccountsHarness.token)
        let main = try #require(h.model.spawn(.claude, permission: nil, claudeAccount: .specific(nil)))
        let second = try #require(h.model.spawn(.claude, permission: nil, claudeAccount: .specific(cont2.id)))
        h.model.receiveStatusLine(StatusLineMessage(consoleId: main, snapshot: limits(42)))
        h.model.receiveStatusLine(StatusLineMessage(consoleId: second, snapshot: limits(19)))

        let next = AppModel(store: WorkspaceStore(root: h.root), claudeAccounts: h.accounts)
        #expect(pill(h, next).isEmpty) // nothing before the load
        next.loadUsage()
        #expect(next.usage.accounts[nil]?.fiveHour?.percent == 42)
        #expect(pill(h, next) == ["Main 42% 5h · — wk", "Cont 2 19% 5h · — wk"])
    }

    // A practice board or a copy that hands over never calls loadUsage(): it must not write the user's file.
    @Test func nothingIsSavedBeforeTheLoad() throws {
        let h = try AccountsHarness()
        defer { h.model.stopLoops() }
        let main = try #require(h.model.spawn(.claude, permission: nil, claudeAccount: .specific(nil)))
        h.model.receiveStatusLine(StatusLineMessage(consoleId: main, snapshot: limits(42)))
        #expect(!FileManager.default.fileExists(atPath: h.root.appendingPathComponent(UsageBookFile.fileName).path))
    }
}
