import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Usage book file")
struct UsageBookFileTests {
    /// Whole seconds: the file keeps dates to the second.
    let t0 = Date(timeIntervalSince1970: 1_792_080_000)
    let cont2 = UUID()

    func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-usage-file-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func write(_ json: String, to root: URL) throws {
        try Data(json.utf8).write(to: root.appendingPathComponent(UsageBookFile.fileName))
    }

    @Test func numbersSurviveARestart() throws {
        let root = try folder()
        var book = UsageBook()
        book.record(UsageSnapshot(fiveHour: UsageWindow(percent: 19, resetsAt: t0 + 3600),
                                  sevenDay: UsageWindow(percent: 16, resetsAt: t0 + 86_400)), account: cont2, at: t0)
        book.record(UsageSnapshot(sevenDay: UsageWindow(percent: 100, resetsAt: t0 + 2 * 86_400),
                                  modelScoped: [ScopedUsageWindow(label: "Fable", window: UsageWindow(percent: 7))]),
                    account: nil, at: t0 + 5)
        try UsageBookFile.save(book, root: root)
        let loaded = UsageBookFile.load(root: root)
        #expect(loaded == book)
        #expect(loaded.order == [cont2, nil])
    }

    @Test func anAccountWithoutNumbersIsKept() throws {
        let root = try folder()
        var book = UsageBook()
        book.record(UsageSnapshot(), account: cont2, at: t0)
        try UsageBookFile.save(book, root: root)
        #expect(UsageBookFile.load(root: root) == book)
    }

    @Test func saveCreatesTheFolder() throws {
        let root = try folder().appendingPathComponent("not-yet")
        var book = UsageBook()
        book.record(UsageSnapshot(fiveHour: UsageWindow(percent: 5, resetsAt: t0)), account: nil, at: t0)
        try UsageBookFile.save(book, root: root)
        #expect(UsageBookFile.load(root: root) == book)
    }

    // The file is a cache of numbers Claude sends again: anything unreadable starts empty, never stops the app.
    @Test func noFileOrABadFileIsAnEmptyBook() throws {
        let root = try folder()
        #expect(UsageBookFile.load(root: root) == UsageBook())
        try write("not json", to: root)
        #expect(UsageBookFile.load(root: root) == UsageBook())
        try write(#"{"v": 2, "accounts": [{"fiveHour": {"percent": 5}}]}"#, to: root)
        #expect(UsageBookFile.load(root: root) == UsageBook())
    }

    // Hand-edited or damaged numbers get the same limits as a status line (UsageSnapshot.parse).
    @Test func loadKeepsTheStatusLineLimits() throws {
        let root = try folder()
        let id = cont2.uuidString
        try write("""
        {"v": 1, "accounts": [
          {"fiveHour": {"percent": 140}, "sevenDay": {"percent": -3},
           "modelScoped": [{"label": "\\u0007", "window": {"percent": 1}},
                           {"label": "A", "window": {"percent": 1}}, {"label": "B", "window": {"percent": 2}},
                           {"label": "C", "window": {"percent": 3}}, {"label": "D", "window": {"percent": 4}},
                           {"label": "E", "window": {"percent": 5}}]},
          {"account": "\(id)", "fiveHour": {"percent": 9}},
          {"account": "\(id)", "fiveHour": {"percent": 50}}
        ]}
        """, to: root)
        let book = UsageBookFile.load(root: root)
        #expect(book.order == [nil, cont2])
        #expect(book.accounts[nil]?.fiveHour?.percent == 100)
        #expect(book.accounts[nil]?.sevenDay?.percent == 0)
        #expect(book.accounts[nil]?.modelScoped.map(\.label) == ["A", "B", "C", "D"])
        #expect(book.accounts[cont2]?.fiveHour?.percent == 9) // a repeated account: the first entry wins
    }
}
