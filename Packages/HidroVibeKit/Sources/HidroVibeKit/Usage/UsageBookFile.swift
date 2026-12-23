import Foundation

/// The usage book on disk, `usage.json` in the data folder: every account keeps its last numbers and reset times
/// across launches, so an account with no console running still shows them. It only caches
/// numbers Claude sends again, so a missing or unreadable file is an empty book, never an error.
public enum UsageBookFile {
    public static let fileName = "usage.json"
    static let version = 1

    private struct File: Codable {
        var v: Int
        var accounts: [Entry]
    }

    /// One account; no `account` key = Main.
    private struct Entry: Codable {
        var account: UUID?
        var fiveHour: UsageWindow?
        var sevenDay: UsageWindow?
        var modelScoped: [ScopedUsageWindow]?
        var updatedAt: Date?
    }

    public static func load(root: URL) -> UsageBook {
        guard let data = try? Data(contentsOf: root.appendingPathComponent(fileName)),
              let file = try? WorkspaceStore.decoder.decode(File.self, from: data),
              file.v == version else { return UsageBook() }
        var accounts: [UUID?: AccountUsage] = [:]
        var order: [UUID?] = []
        for entry in file.accounts where accounts[entry.account] == nil {
            var scoped: [ScopedUsageWindow] = []
            for item in entry.modelScoped ?? [] where scoped.count < UsageSnapshot.maxScopedWindows {
                guard let label = UsageSnapshot.cleanLabel(item.label), !scoped.contains(where: { $0.label == label })
                else { continue }
                scoped.append(ScopedUsageWindow(label: label, window: clamped(item.window)))
            }
            accounts[entry.account] = AccountUsage(fiveHour: entry.fiveHour.map(clamped), sevenDay: entry.sevenDay.map(clamped),
                                                   modelScoped: scoped, updatedAt: entry.updatedAt)
            order.append(entry.account)
        }
        return UsageBook(order: order, accounts: accounts)
    }

    public static func save(_ book: UsageBook, root: URL) throws {
        let entries = book.order.compactMap { account in
            book.accounts[account].map {
                Entry(account: account, fiveHour: $0.fiveHour, sevenDay: $0.sevenDay, modelScoped: $0.modelScoped,
                      updatedAt: $0.updatedAt)
            }
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try WorkspaceStore.encoder.encode(File(v: version, accounts: entries))
            .write(to: root.appendingPathComponent(fileName), options: .atomic)
    }

    /// The 0...100 a status line is held to (UsageSnapshot.percent).
    private static func clamped(_ window: UsageWindow) -> UsageWindow {
        UsageWindow(percent: min(100, max(0, window.percent)), resetsAt: window.resetsAt)
    }
}
