import Foundation
import HidroVibeKit
import OSLog

extension AppModel {
    /// A Claude console's status line: its numbers go to that console's account (nil = Main).
    /// Consoles that are gone, or not Claude, are ignored. A change is saved once `loadUsage()` ran.
    func receiveStatusLine(_ message: StatusLineMessage, at now: Date = Date()) {
        guard let record = slots[message.consoleId]?.controller.record, record.agent == .claude else { return }
        let before = usage
        usage.record(message.snapshot, account: record.claudeAccountId, at: now)
        if usage != before { saveUsage() }
    }

    /// What the pill lists: Main, then every token account in Settings order, with or without a console
    /// running. A removed account is not here, so its old numbers never show under the name "Main".
    var usageAccounts: [UUID?] { [nil] + claudeAccounts.accounts.map(\.id) }

    /// The last numbers saved in the data folder, so an idle account keeps them across launches. Called once
    /// by the copy that owns the data folder; from then on every change is saved. Numbers already in memory win.
    func loadUsage() {
        usageRoot = store.root
        if usage.order.isEmpty { usage = UsageBookFile.load(root: store.root) }
    }

    private func saveUsage() {
        guard let usageRoot else { return }
        do {
            try UsageBookFile.save(usage, root: usageRoot)
        } catch {
            Logger(subsystem: AppModel.logSubsystem, category: "usage")
                .error("Couldn't save \(UsageBookFile.fileName, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
