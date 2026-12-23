import Foundation
import Testing
@testable import HidroVibeKit

/// A clock the test moves by hand: no test waits for midnight.
final class NotesTestClock {
    var date: Date
    init(_ date: Date) { self.date = date }
}

@Suite("Notes store")
struct NotesStoreTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Bucharest")!
        return calendar
    }()

    func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-notes-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// 2026-11-09 at `hour`:`minute`:`second` local time, plus `days`.
    func at(day days: Int = 0, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        let base = calendar.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: hour, minute: minute, second: second))!
        return calendar.date(byAdding: .day, value: days, to: base)!
    }

    /// An outside editor's write has the real clock's modification time; the store is driven by a fake clock, so
    /// the test stamps the file with the fake time. Without this the tests only pass on the day they were written
    /// (2026-11-09), because the store names a daily copy by the file's modification day.
    func stampOutsideWrite(_ store: NotesStore, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: store.fileURL.path)
    }

    func store(_ root: URL, _ clock: NotesTestClock) -> NotesStore {
        NotesStore(root: root, now: { clock.date }, calendar: calendar)
    }

    /// The whole-version copies in history/ (not the removed log, not hidden temp files).
    func history(_ store: NotesStore) -> [String: String] {
        var result: [String: String] = [:]
        for (name, text) in historyFiles(store)
        where !name.hasPrefix(NotesStore.removedLogPrefix) && !name.hasPrefix(".") { result[name] = text }
        return result
    }

    func historyFiles(_ store: NotesStore) -> [String: String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: store.historyURL, includingPropertiesForKeys: nil)) ?? []
        var result: [String: String] = [:]
        for file in files { result[file.lastPathComponent] = try? String(contentsOf: file, encoding: .utf8) }
        return result
    }

    /// Every removed-<day>.txt, by name.
    func removedLogs(_ store: NotesStore) -> [String: String] {
        historyFiles(store).filter { $0.key.hasPrefix(NotesStore.removedLogPrefix) }
    }

    /// The text of every file under notes/: the note, the whole copies, the removed log.
    func everything(_ store: NotesStore) -> [String] {
        [(try? onDisk(store)) ?? ""] + historyFiles(store).values
    }

    func onDisk(_ store: NotesStore) throws -> String { try String(contentsOf: store.fileURL, encoding: .utf8) }

    @Test func aNoteSurvivesARestart() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let first = store(root, clock)
        #expect(first.load() == .loaded(""))
        #expect(first.isWritable)
        let text = "Line one\nșir cu diacritice ✓\n\n  indented\n"
        try first.save(text)
        #expect(first.fileURL.path == root.appendingPathComponent("notes/notes.txt").path)
        #expect(try onDisk(first) == text)
        #expect(store(root, clock).load() == .loaded(text))
    }

    @Test func theDataFolderComesFromHVDataDir() throws {
        let dir = try folder()
        let home = try folder()
        let isolated = WorkspaceStore.defaultRoot(bundleId: WorkspaceStore.releaseBundleId,
                                                  environment: ["HV_DATA_DIR": dir.path], home: home)
        let notes = NotesStore(root: WorkspaceStore(root: isolated).root)
        #expect(notes.fileURL.standardizedFileURL.path == dir.appendingPathComponent("notes/notes.txt").standardizedFileURL.path)
        _ = notes.load()
        try notes.save("isolated")
        #expect(try String(contentsOf: dir.appendingPathComponent("notes/notes.txt"), encoding: .utf8) == "isolated")
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("Library").path))

        let real = WorkspaceStore.defaultRoot(bundleId: WorkspaceStore.releaseBundleId, environment: [:], home: home)
        #expect(NotesStore(root: real).fileURL.path
            == home.appendingPathComponent("Library/Application Support/Hektro/notes/notes.txt").path)
    }

    /// The new text goes to a temp file renamed over the old one: a new inode, and nothing left beside it.
    @Test func aWriteIsAtomic() throws {
        let root = try folder()
        let notes = store(root, NotesTestClock(at(10)))
        _ = notes.load()
        try notes.save("first version")
        let before = try FileManager.default.attributesOfItem(atPath: notes.fileURL.path)[.systemFileNumber] as? Int
        try notes.save("first version, longer")
        let after = try FileManager.default.attributesOfItem(atPath: notes.fileURL.path)[.systemFileNumber] as? Int
        #expect(before != nil && after != nil && before != after, "written in place, not renamed over")
        let names = try FileManager.default.contentsOfDirectory(atPath: notes.directory.path)
        #expect(names == ["notes.txt"], "leftovers: \(names)")
        #expect(try onDisk(notes) == "first version, longer")
    }

    /// A write that cannot finish (the folder is read-only) leaves the previous file whole.
    @Test func aFailedWriteKeepsThePreviousFile() throws {
        let root = try folder()
        let notes = store(root, NotesTestClock(at(10)))
        _ = notes.load()
        try notes.save("keep me")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: notes.directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notes.directory.path) }
        #expect(throws: NotesStore.SaveError.self) { try notes.save("keep me, edited") }
        #expect(try onDisk(notes) == "keep me")
    }

    @Test func anUnreadableFileIsNeverWrittenOver() throws {
        let root = try folder()
        let notes = store(root, NotesTestClock(at(10)))
        try FileManager.default.createDirectory(at: notes.directory, withIntermediateDirectories: true)
        try Data("precious".utf8).write(to: notes.fileURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: notes.fileURL.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: notes.fileURL.path) }

        guard case .unreadable(let message) = notes.load() else { Issue.record("an unreadable file loaded"); return }
        #expect(message.contains("will not write over it"))
        #expect(!notes.isWritable)
        #expect(throws: NotesStore.SaveError.unreadable(message)) { try notes.save("") }
        #expect(throws: NotesStore.SaveError.unreadable(message)) { try notes.save("replacement") }

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: notes.fileURL.path)
        #expect(try onDisk(notes) == "precious")
        #expect(history(notes).isEmpty)
        // Once it can be read, it loads and saves again.
        #expect(notes.load() == .loaded("precious"))
        try notes.save("precious and more")
        #expect(try onDisk(notes) == "precious and more")
    }

    @Test func aFileThatIsNotUTF8IsNeverWrittenOver() throws {
        let root = try folder()
        let notes = store(root, NotesTestClock(at(10)))
        try FileManager.default.createDirectory(at: notes.directory, withIntermediateDirectories: true)
        let bytes = Data([0x6E, 0x6F, 0xFF, 0xFE, 0xC3])
        try bytes.write(to: notes.fileURL)
        guard case .unreadable = notes.load() else { Issue.record("binary loaded"); return }
        #expect(throws: NotesStore.SaveError.self) { try notes.save("text") }
        #expect(try Data(contentsOf: notes.fileURL) == bytes)
    }

    @Test func aFolderWhereTheFileShouldBeIsLeftAlone() throws {
        let root = try folder()
        let notes = store(root, NotesTestClock(at(10)))
        try FileManager.default.createDirectory(at: notes.fileURL, withIntermediateDirectories: true)
        try Data("inside".utf8).write(to: notes.fileURL.appendingPathComponent("keep.txt"))
        guard case .unreadable = notes.load() else { Issue.record("a folder loaded as a note"); return }
        #expect(throws: NotesStore.SaveError.self) { try notes.save("text") }
        #expect(try String(contentsOf: notes.fileURL.appendingPathComponent("keep.txt"), encoding: .utf8) == "inside")
    }

    /// Saving before any load would write over a file nobody has seen.
    @Test func noSaveBeforeALoad() throws {
        let root = try folder()
        let notes = store(root, NotesTestClock(at(10)))
        try FileManager.default.createDirectory(at: notes.directory, withIntermediateDirectories: true)
        try Data("unseen".utf8).write(to: notes.fileURL)
        #expect(throws: NotesStore.SaveError.notLoaded) { try notes.save("blind") }
        #expect(try onDisk(notes) == "unseen")
    }

    /// The file turned unreadable after it loaded: the save leaves it alone.
    @Test func aFileThatTurnsUnreadableIsLeftAlone() throws {
        let root = try folder()
        let notes = store(root, NotesTestClock(at(10)))
        _ = notes.load()
        try notes.save("loaded fine")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: notes.fileURL.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: notes.fileURL.path) }
        #expect(throws: NotesStore.SaveError.self) { try notes.save("") }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: notes.fileURL.path)
        #expect(try onDisk(notes) == "loaded fine")
    }

    @Test func theFirstSaveOfADayKeepsTheDayBefore() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save("monday")
        clock.date = at(23, 59, 58)
        try notes.save("monday, late")
        #expect(history(notes).isEmpty, "no copy within one day")

        clock.date = at(day: 1, 0, 0, 1)
        try notes.save("monday, late; tuesday")
        #expect(history(notes) == ["notes-2026-11-09.txt": "monday, late"])
        clock.date = at(day: 1, 15)
        try notes.save("monday, late; tuesday, more")
        #expect(history(notes).count == 1, "one copy per day")

        // Days with no save are skipped: the copy is named by the day the previous version was written.
        clock.date = at(day: 5, 9)
        try notes.save("monday, late; tuesday, more; saturday")
        #expect(history(notes) == ["notes-2026-11-09.txt": "monday, late",
                                   "notes-2026-11-10.txt": "monday, late; tuesday, more"])
        #expect(try onDisk(notes) == "monday, late; tuesday, more; saturday")
    }

    @Test func aDailyCopyIsNeverWrittenOver() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save("version A")
        try FileManager.default.createDirectory(at: notes.historyURL, withIntermediateDirectories: true)
        try Data("kept earlier".utf8).write(to: notes.historyURL.appendingPathComponent("notes-2026-11-09.txt"))
        clock.date = at(day: 1, 10)
        try notes.save("version A, B")
        #expect(history(notes) == ["notes-2026-11-09.txt": "kept earlier"])
        #expect(try onDisk(notes) == "version A, B")
    }

    @Test func emptyingTheNoteKeepsItFirst() throws {
        let root = try folder()
        let clock = NotesTestClock(at(14, 30, 5))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save("a long note that must not vanish")
        try notes.save("")
        #expect(history(notes) == ["notes-2026-11-09-143005.txt": "a long note that must not vanish"])
        #expect(try onDisk(notes) == "")
        #expect(store(root, clock).load() == .loaded(""))
    }

    @Test func cuttingBelowHalfKeepsItFirst() throws {
        let root = try folder()
        let clock = NotesTestClock(at(9))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save(String(repeating: "x", count: 100))
        clock.date = at(9, 1)
        try notes.save(String(repeating: "x", count: 60)) // 60 % of it: an ordinary edit
        #expect(history(notes).isEmpty)
        clock.date = at(9, 2)
        try notes.save(String(repeating: "x", count: 29)) // under half of 60
        #expect(history(notes) == ["notes-2026-11-09-090200.txt": String(repeating: "x", count: 60)])
        // Two cuts in the same second: the second copy gets its own name.
        try notes.save(String(repeating: "x", count: 10))
        try notes.save("")
        #expect(history(notes) == ["notes-2026-11-09-090200.txt": String(repeating: "x", count: 60),
                                   "notes-2026-11-09-090200-2.txt": String(repeating: "x", count: 29),
                                   "notes-2026-11-09-090200-3.txt": String(repeating: "x", count: 10)])
    }

    /// Someone edited notes.txt outside Hektro: their version is kept before Hektro's replaces it.
    @Test func anOutsideEditIsKeptBeforeItIsReplaced() throws {
        let root = try folder()
        let clock = NotesTestClock(at(11))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save("from Hektro")
        try Data("from another editor".utf8).write(to: notes.fileURL)
        try stampOutsideWrite(notes, clock.date)
        clock.date = at(11, 5)
        try notes.save("from Hektro, edited")
        #expect(history(notes) == ["notes-2026-11-09-110500.txt": "from another editor"])
    }

    @Test func savingTheSameTextWritesNothing() throws {
        let root = try folder()
        let clock = NotesTestClock(at(11))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save("same")
        let before = try FileManager.default.attributesOfItem(atPath: notes.fileURL.path)[.systemFileNumber] as? Int
        clock.date = at(day: 1, 11)
        try notes.save("same")
        let after = try FileManager.default.attributesOfItem(atPath: notes.fileURL.path)[.systemFileNumber] as? Int
        #expect(before == after)
        #expect(history(notes).isEmpty)
    }

    /// History is never pruned: sixty days of saves (a daily copy on some, an emptied note on others) leave every copy in place.
    @Test func historyIsNeverPruned() throws {
        let root = try folder()
        let clock = NotesTestClock(at(8))
        let notes = store(root, clock)
        _ = notes.load()
        var expected: [String: String] = [:]
        var last = ""
        for day in 0..<60 {
            clock.date = at(day: day, 8)
            let text = "day \(day): " + String(repeating: "note ", count: 10)
            try notes.save(text)
            // The day before ended with text: its last version is kept under its day (empty ones have nothing to keep).
            if day > 0, !last.isEmpty { expected["notes-\(stamp(day: day - 1)).txt"] = last }
            last = text
            if day.isMultiple(of: 2) {
                clock.date = at(day: day, 20)
                try notes.save("")
                expected["notes-\(stamp(day: day))-200000.txt"] = text
                last = ""
            }
        }
        let kept = history(notes)
        #expect(expected.count == 59)
        #expect(kept == expected)
    }

    func stamp(day: Int) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: at(day: day, 12))
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    // MARK: Copies before big cuts (fix round 1)

    func text(_ count: Int, _ letter: Character = "x") -> String { String(repeating: letter, count: count) }

    /// Scenario A: a 1000-character note, ⌘A then ⌘V of a 600-character clipboard. Not "below half", but all of
    /// the note is gone: it is kept first. The same for a longer paste.
    @Test func aNotePastedOverIsKeptFirst() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save(text(1000, "a"))
        clock.date = at(10, 1)
        try notes.save(text(600, "b"))
        #expect(history(notes) == ["notes-2026-11-09-100100.txt": text(1000, "a")])
        clock.date = at(10, 2)
        try notes.save(text(1200, "c"))
        #expect(history(notes)["notes-2026-11-09-100200.txt"] == text(600, "b"))
    }

    /// Scenario B: cuts of 40 % each (1000 → 600 → 360) never fall below half of the version before, yet most of the
    /// note goes. Each cut is kept first.
    @Test func stepByStepCutsAreKept() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save(text(1000))
        clock.date = at(10, 1)
        try notes.save(text(600))
        clock.date = at(10, 2)
        try notes.save(text(360))
        #expect(history(notes) == ["notes-2026-11-09-100100.txt": text(1000), "notes-2026-11-09-100200.txt": text(600)])
    }

    /// The same 40 % cuts on a short note stay under 200 removed characters: half of the note, summed over the
    /// saves since the last copy, makes the copy (100 → 60 removes 40; → 36 makes 64 of 100).
    @Test func smallCutsAddUpOnAShortNote() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save(text(100))
        clock.date = at(10, 1)
        try notes.save(text(60))
        #expect(history(notes).isEmpty, "40 of 100: an ordinary edit")
        clock.date = at(10, 2)
        try notes.save(text(36))
        #expect(history(notes) == ["notes-2026-11-09-100200.txt": text(60)])
    }

    /// Text typed today, then trimmed 150 bytes at a time down to 100: no single save removes much, and the whole
    /// copy made when the total passes 200 lacks what the first trim took. Every trimmed byte is still in some file.
    @Test func everyByteTrimmedInStepsCanBeRecovered() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        let full = (1...10).map { "line \(String(format: "%02d", $0)) " + String(repeating: "abcdefghij", count: 9) + "k\n" }.joined()
        #expect(full.utf8.count == 1000)
        try notes.save(full)
        var length = 1000
        var step = 0
        while length > 100 {
            step += 1
            let cut = min(150, length - 100)
            clock.date = at(10, step)
            try notes.save(String(full.prefix(length - cut)))
            let trimmed = String(full.dropFirst(length - cut).prefix(cut))
            #expect(everything(notes).contains { $0.contains(trimmed) }, "bytes \(length - cut)..<\(length) are in no file")
            length -= cut
        }
        // The removed log holds each trim, newest last, exactly.
        let log = try #require(removedLogs(notes)["removed-2026-11-09.txt"])
        #expect(log.hasPrefix("--- 2026-11-09 10:01:00 removed 150 bytes\n" + String(full.dropFirst(850)) + "\n"))
        #expect(log.components(separatedBy: "\n--- ").count == step)
    }

    /// The reviewer's case: a 2000-byte note, a 150-byte line written and then deleted, ten times, each its own save.
    /// Each of the ten lines is in some file under notes/.
    @Test func aLineWrittenThenDeletedTenTimesIsAlwaysKept() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        let base = String(repeating: "base text line.\n", count: 125)
        try notes.save(base)
        let lines = (1...10).map { "SCRATCH-\($0) " + String(repeating: "x", count: 138) + "\n" }
        for (index, line) in lines.enumerated() {
            clock.date = at(10, 1, index * 2)
            try notes.save(base + line)
            clock.date = at(10, 1, index * 2 + 1)
            try notes.save(base)
        }
        let files = everything(notes)
        for (index, line) in lines.enumerated() {
            #expect(files.contains { $0.contains(line) }, "line \(index + 1) is in no file")
        }
    }

    @Test func theRemovedLogRecordsEachCutExactly() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save("keep\nremove me\nkeep too")
        clock.date = at(10, 1)
        try notes.save("keep\nkeep too")
        let first = "--- 2026-11-09 10:01:00 removed 10 bytes\nremove me\n\n"
        #expect(removedLogs(notes) == ["removed-2026-11-09.txt": first])
        clock.date = at(10, 2, 30)
        try notes.save("keep")
        #expect(removedLogs(notes) == ["removed-2026-11-09.txt": first + "--- 2026-11-09 10:02:30 removed 9 bytes\n\nkeep too\n"],
                "appended; the earlier entry stays")
        clock.date = at(day: 1, 9)
        try notes.save("")
        #expect(removedLogs(notes)["removed-2026-11-10.txt"] == "--- 2026-11-10 09:00:00 removed 4 bytes\nkeep\n",
                "a new day, a new file")
        #expect(removedLogs(notes).count == 2)
    }

    /// Only removals are logged: typing at the end or in the middle adds nothing to history.
    @Test func addingTextLogsNothing() throws {
        let root = try folder()
        let notes = store(root, NotesTestClock(at(10)))
        _ = notes.load()
        try notes.save("start end")
        try notes.save("start middle end")
        try notes.save("start middle end, and more")
        #expect(historyFiles(notes).isEmpty)
    }

    /// The span never splits a character, so the log stays readable text (ă → ą share their first byte).
    @Test func theRemovedLogStaysValidText() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save("mașină ăb")
        clock.date = at(10, 1)
        try notes.save("mașină ąb")
        let log = try Data(contentsOf: notes.historyURL.appendingPathComponent("removed-2026-11-09.txt"))
        #expect(String(data: log, encoding: .utf8) == "--- 2026-11-09 10:01:00 removed 2 bytes\nă\n")
    }

    /// The user deletes a line (still pending) while an outside tool deletes notes.txt, or empties it: the deleted
    /// line was only in Hektro's last saved version, so the save logs it from there.
    @Test(arguments: ["deleted", "emptied"])
    func aDeletionPendingWhenTheFileGoesOutsideIsLogged(outside: String) throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save("A\nSECRET-B\nC")
        if outside == "deleted" {
            #expect(Foundation.unlink(notes.fileURL.path) == 0)
        } else {
            try Data().write(to: notes.fileURL)
        }
        clock.date = at(10, 1)
        try notes.save("A\nC")
        #expect(try onDisk(notes) == "A\nC")
        let log = try #require(removedLogs(notes)["removed-2026-11-09.txt"])
        #expect(log.contains("\nSECRET-B\n"), "the B line is in no file")
    }

    /// Each header's byte count is followed by exactly that many bytes and a newline.
    func entriesAreHonest(_ log: Data) -> Bool {
        var index = log.startIndex
        while index < log.endIndex {
            guard let newline = log[index...].firstIndex(of: 0x0A),
                  let header = String(data: log[index..<newline], encoding: .utf8), header.hasPrefix("--- "),
                  let range = header.range(of: #"removed (\d+) bytes"#, options: .regularExpression),
                  let count = Int(header[range].split(separator: " ")[1]) else { return false }
            let end = newline + 1 + count
            guard end < log.endIndex, log[end] == 0x0A else { return false }
            index = end + 1
        }
        return true
    }

    /// A full disk stops the append half-way: the bytes it wrote are taken back, so the log is exactly as before and
    /// every header stays true. The save is refused; the next one logs normally.
    @Test func aFailedAppendLeavesTheLogAsItWas() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save("one\ntwo\nthree")
        clock.date = at(10, 1)
        try notes.save("one\nthree")
        let log = notes.historyURL.appendingPathComponent("removed-2026-11-09.txt")
        let before = try Data(contentsOf: log)
        let normal = notes.appendEntry
        notes.appendEntry = { handle, entry in
            try handle.write(contentsOf: entry.prefix(entry.count / 2))
            throw POSIXError(.ENOSPC)
        }
        clock.date = at(10, 2)
        #expect {
            try notes.save("one")
        } throws: { error in
            guard case NotesStore.SaveError.removedLogFailed = error else { return false }
            return true
        }
        #expect(try Data(contentsOf: log) == before, "half an entry was left in the log")
        #expect(try onDisk(notes) == "one\nthree")
        notes.appendEntry = normal
        try notes.save("one")
        let after = try Data(contentsOf: log)
        #expect(after.count > before.count)
        #expect(entriesAreHonest(after))
        #expect(String(data: after, encoding: .utf8)?.hasSuffix("removed 6 bytes\n\nthree\n") == true)
    }

    /// The log cannot be written: the save is refused and the note is left as it was.
    @Test func aRemovedLogThatCannotBeWrittenBlocksTheSave() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save("one\ntwo")
        clock.date = at(10, 1)
        try notes.save("one")
        let log = notes.historyURL.appendingPathComponent("removed-2026-11-09.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: log.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path) }
        clock.date = at(10, 2)
        #expect {
            try notes.save("")
        } throws: { error in
            guard case NotesStore.SaveError.removedLogFailed = error else { return false }
            return true
        }
        #expect(try onDisk(notes) == "one")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        try notes.save("")
        #expect(try String(contentsOf: log, encoding: .utf8).hasSuffix("removed 3 bytes\none\n"))
    }

    /// A save every 0.5 s holds one edit: typo fixes all over a long note, deleted characters and lines added at its
    /// end make no copies. (Two edits far apart in one save count the text between them: an extra copy, never a loss.)
    @Test func ordinaryEditingMakesNoCopies() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        var lines = (0..<60).map { "line \($0): some notes about the project" }
        try notes.save(lines.joined(separator: "\n"))
        for step in 0..<90 {
            clock.date = at(10, 1 + step / 60, step % 60)
            switch step % 3 {
            case 0: lines.append("added line \(step)")
            case 1: lines[(step * 7) % lines.count] += "!" // a fix somewhere
            default: lines[(step * 11) % lines.count].removeLast() // a deleted character
            }
            try notes.save(lines.joined(separator: "\n"))
        }
        #expect(history(notes).isEmpty)
    }

    /// A save that copied the old version but then failed to write tries again without a second copy.
    @Test func aRetriedSaveDoesNotCopyTwice() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save(text(300))
        try FileManager.default.createDirectory(at: notes.historyURL, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: notes.directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notes.directory.path) }
        clock.date = at(10, 1)
        #expect(throws: NotesStore.SaveError.self) { try notes.save("") }
        clock.date = at(10, 2)
        #expect(throws: NotesStore.SaveError.self) { try notes.save("") }
        #expect(history(notes) == ["notes-2026-11-09-100100.txt": text(300)])
        #expect(removedLogs(notes) == ["removed-2026-11-09.txt": "--- 2026-11-09 10:01:00 removed 300 bytes\n\(text(300))\n"],
                "logged once, not once per try")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notes.directory.path)
        try notes.save("")
        #expect(try onDisk(notes) == "")
        #expect(history(notes).count == 1)
        #expect(removedLogs(notes)["removed-2026-11-09.txt"]?.components(separatedBy: "--- ").count == 2)
    }

    /// A copy that failed half-way (a full disk) left a 0-byte daily file: the next save makes it again, whole.
    @Test func aZeroByteDailyCopyIsMadeAgain() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save("monday's notes")
        try FileManager.default.createDirectory(at: notes.historyURL, withIntermediateDirectories: true)
        try Data().write(to: notes.historyURL.appendingPathComponent("notes-2026-11-09.txt"))
        clock.date = at(day: 1, 9)
        try notes.save("monday's notes; tuesday")
        #expect(history(notes) == ["notes-2026-11-09.txt": "monday's notes"])
    }

    /// Five megabytes of notes save well under a second, and saving them again unchanged writes nothing.
    @Test func aFiveMegabyteNoteSavesQuickly() throws {
        let root = try folder()
        let notes = store(root, NotesTestClock(at(10)))
        _ = notes.load()
        let big = String(repeating: "a line of notes, a path /usr/local/bin and ăîșț\n", count: 100_000)
        #expect(big.utf8.count > 5_000_000)
        var middle = big
        middle.insert(contentsOf: "an edit in the middle", at: middle.index(middle.startIndex, offsetBy: 2_500_000))
        for version in [big, middle, middle] {
            let start = Date()
            try notes.save(version)
            #expect(Date().timeIntervalSince(start) < 1, "a save took \(Date().timeIntervalSince(start)) s")
        }
        #expect(try onDisk(notes) == middle)
    }

    @Test func removedBytesCountsTheChangedSpan() {
        func removed(_ old: String, _ new: String) -> Int { NotesStore.removedBytes(from: Data(old.utf8), to: Data(new.utf8)) }
        #expect(removed("", "") == 0)
        #expect(removed("abc", "abc") == 0)
        #expect(removed("abc", "abcdef") == 0, "added at the end")
        #expect(removed("abc", "xabc") == 0, "added at the start")
        #expect(removed("abcdef", "abef") == 2)
        #expect(removed("abcdef", "") == 6)
        #expect(removed("aaaa", "aa") == 2, "the common start and end never overlap")
        #expect(removed("abcdef", "aXcdeY") == 5, "two edits apart count the span between them")
        let long = String(repeating: "0123456789", count: 2_000)
        var cut = long
        cut.removeSubrange(cut.index(cut.startIndex, offsetBy: 9_000)..<cut.index(cut.startIndex, offsetBy: 9_100))
        #expect(removed(long, cut) == 100, "across the 4 KB chunks")
    }

    // MARK: Changes made outside Hektro

    @Test func anOutsideAppendReloadsWithoutACopy() throws {
        let root = try folder()
        let notes = store(root, NotesTestClock(at(10)))
        _ = notes.load()
        try notes.save("A")
        #expect(!notes.changedOutside())
        #expect(try notes.reloadIfChangedOutside() == .unchanged)
        try Data("A\nB".utf8).write(to: notes.fileURL)
        try stampOutsideWrite(notes, at(10))
        #expect(notes.changedOutside())
        #expect(try notes.reloadIfChangedOutside() == .reloaded("A\nB", keptAt: nil))
        #expect(!notes.changedOutside())
        #expect(history(notes).isEmpty)
        try notes.save("A\nB\nC")
        #expect(history(notes).isEmpty, "the reloaded text is what Hektro knows now")
    }

    /// An outside change that removes any of Hektro's text: Hektro's version goes to history before the reload.
    @Test func anOutsideCutKeepsHektrosVersionFirst() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save("Hektro's long version")
        try Data("short".utf8).write(to: notes.fileURL)
        clock.date = at(10, 5)
        let kept = notes.historyURL.appendingPathComponent("notes-2026-11-09-100500.txt")
        #expect(try notes.reloadIfChangedOutside() == .reloaded("short", keptAt: kept))
        #expect(history(notes) == ["notes-2026-11-09-100500.txt": "Hektro's long version"])
    }

    @Test func anOutsideFileThatCannotBeReadKeepsHektrosVersion() throws {
        let root = try folder()
        let clock = NotesTestClock(at(10))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save("Hektro's text")
        try Data([0xFF, 0xFE, 0x00]).write(to: notes.fileURL)
        guard case .unreadable(_, let keptAt) = try notes.reloadIfChangedOutside() else {
            Issue.record("binary bytes reloaded as text"); return
        }
        #expect(keptAt != nil)
        #expect(history(notes).values.contains("Hektro's text"))
        #expect(!notes.isWritable)
    }

    /// notes.txt deleted outside Hektro: Hektro's version goes to history, then the note reads as empty.
    @Test func aDeletedFileKeepsHektrosVersion() throws {
        let root = try folder()
        let notes = store(root, NotesTestClock(at(10)))
        _ = notes.load()
        try notes.save("Hektro's text")
        let path = notes.fileURL.path
        #expect(Foundation.unlink(path) == 0)
        #expect(notes.changedOutside())
        guard case .reloaded("", let keptAt) = try notes.reloadIfChangedOutside(), let keptAt else {
            Issue.record("no copy of Hektro's version"); return
        }
        #expect(try String(contentsOf: keptAt, encoding: .utf8) == "Hektro's text")
    }

    /// A save over an outside change says which history file holds that change.
    @Test func aSaveOverAnOutsideChangeNamesTheCopy() throws {
        let root = try folder()
        let clock = NotesTestClock(at(11))
        let notes = store(root, clock)
        _ = notes.load()
        try notes.save("from Hektro")
        try Data("from another editor".utf8).write(to: notes.fileURL)
        try stampOutsideWrite(notes, clock.date)
        clock.date = at(11, 5)
        let outcome = try notes.save("from Hektro, edited")
        #expect(outcome.outsideVersionKeptAt?.lastPathComponent == "notes-2026-11-09-110500.txt")
        #expect(outcome.copies == [notes.historyURL.appendingPathComponent("notes-2026-11-09-110500.txt")])
    }

    /// Nothing in the store can delete or move a file.
    @Test func theStoreHasNoWayToDelete() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/HidroVibeKit/Notes")
        for name in ["NotesStore.swift", "NotesAutosave.swift"] {
            let text = try String(contentsOf: source.appendingPathComponent(name), encoding: .utf8)
            // The one allowed shortening: a removed-log append that failed takes back only the bytes it wrote.
            let allowed = "try? handle.truncate(atOffset: sizeBefore)"
            #expect(text.components(separatedBy: allowed).count == (name == "NotesStore.swift" ? 2 : 1))
            let rest = text.replacingOccurrences(of: allowed, with: "")
            for call in ["removeItem", "trashItem", "moveItem", "replaceItem", "unlink(", "truncate", "O_TRUNC", "createFile("] {
                #expect(!rest.contains(call), "\(name) calls \(call)")
            }
        }
    }
}

@MainActor
@Suite("Notes autosave")
struct NotesAutosaveTests {
    func loadedStore() throws -> NotesStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-notes-autosave-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = NotesStore(root: root)
        _ = store.load()
        return store
    }

    func onDisk(_ store: NotesStore) -> String? { try? String(contentsOf: store.fileURL, encoding: .utf8) }

    @Test func anEditIsSavedShortlyAfter() async throws {
        let store = try loadedStore()
        let autosave = NotesAutosave(store: store, delay: .milliseconds(20))
        autosave.edited("h")
        autosave.edited("hi")
        #expect(onDisk(store) == nil, "written before the delay")
        let deadline = Date().addingTimeInterval(5)
        while onDisk(store) != "hi", Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(onDisk(store) == "hi")
        #expect(autosave.pending == nil)
    }

    /// History file names are yyyy-MM-dd whatever calendar the Mac uses (Buddhist, Japanese …), in local time.
    @Test func historyNamesUseTheGregorianCalendar() {
        #expect(NotesStore.localCalendar.identifier == .gregorian)
        #expect(NotesStore.localCalendar.timeZone == TimeZone.autoupdatingCurrent)
    }

    /// Typing without a pause still saves: later edits do not push the save back.
    @Test func steadyTypingStillSaves() async throws {
        let store = try loadedStore()
        let autosave = NotesAutosave(store: store, delay: .milliseconds(50))
        let start = Date()
        var typed = ""
        while Date().timeIntervalSince(start) < 2, onDisk(store) == nil {
            typed += "a"
            autosave.edited(typed)
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(onDisk(store) != nil, "nothing saved during 2 s of steady typing")
        #expect(Date().timeIntervalSince(start) < 1, "the save waited for a pause")
    }

    @Test func flushSavesNow() throws {
        let store = try loadedStore()
        let autosave = NotesAutosave(store: store, delay: .seconds(60))
        var results: [Bool] = []
        autosave.onResult = { results.append((try? $0.get()) != nil) }
        autosave.edited("closing the panel")
        #expect(autosave.flush() == nil)
        #expect(onDisk(store) == "closing the panel")
        #expect(results == [true])
        #expect(autosave.flush() == nil, "nothing pending")
        #expect(results == [true])
    }

    @Test func aFailedSaveIsTriedAgain() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-notes-autosave-\(UUID())")
        let store = NotesStore(root: root) // not loaded yet: saving is refused
        let autosave = NotesAutosave(store: store, delay: .seconds(60))
        autosave.edited("kept in memory")
        #expect(autosave.flush() != nil)
        #expect(autosave.hasUnsavedText, "the text waits for the next try")
        _ = autosave.load()
        #expect(autosave.flush() == nil, "a flush with no new edit retries it")
        #expect(onDisk(store) == "kept in memory")
        #expect(!autosave.hasUnsavedText)
    }

    /// The timer's save runs on the autosave queue, not on the main thread where the editor types.
    @Test func savesRunOffTheMainThread() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-notes-autosave-\(UUID())")
        let log = ThreadLog()
        let store = NotesStore(root: root, now: { log.add(pthread_main_np() != 0); return Date() })
        _ = store.load()
        let autosave = NotesAutosave(store: store, delay: .milliseconds(20))
        autosave.edited("typed")
        let deadline = Date().addingTimeInterval(5)
        while onDisk(store) != "typed", Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(onDisk(store) == "typed")
        #expect(!log.values.isEmpty)
        #expect(!log.values.contains(true), "a save ran on the main thread")
    }

    /// Five megabytes: handing an edit over costs nothing, and flushing it (close, quit) stays under a second.
    @Test func aFiveMegabyteNoteKeepsTheEditorFree() throws {
        let store = try loadedStore()
        let autosave = NotesAutosave(store: store, delay: .seconds(60))
        let big = String(repeating: "a line of notes, a path /usr/local/bin and ăîșț\n", count: 100_000)
        var start = Date()
        autosave.edited(big)
        #expect(Date().timeIntervalSince(start) < 0.05)
        start = Date()
        #expect(autosave.flush() == nil)
        #expect(Date().timeIntervalSince(start) < 1)
        #expect(onDisk(store) == big)
    }

    @Test func anOutsideAppendIsReloadedWhenNothingIsPending() throws {
        let store = try loadedStore()
        let autosave = NotesAutosave(store: store, delay: .seconds(60))
        autosave.edited("A")
        autosave.flush()
        #expect(try autosave.refreshFromDisk() == .unchanged)
        try Data("A\nB".utf8).write(to: store.fileURL)
        #expect(try autosave.refreshFromDisk() == .reloaded("A\nB", keptAt: nil))
        #expect(try autosave.refreshFromDisk() == .unchanged)
    }

    /// Edits waiting when the outside change is found: they are saved now, and the outside version is in history.
    @Test func pendingEditsAreSavedAfterTheOutsideVersionIsKept() throws {
        let store = try loadedStore()
        let autosave = NotesAutosave(store: store, delay: .seconds(60))
        autosave.edited("A")
        autosave.flush()
        try Data("A\nB".utf8).write(to: store.fileURL)
        var outcomes: [NotesStore.SaveOutcome] = []
        autosave.onResult = { if let outcome = try? $0.get() { outcomes.append(outcome) } }
        autosave.edited("A typed")
        #expect(try autosave.refreshFromDisk() == .savedOver)
        #expect(onDisk(store) == "A typed")
        let kept = try #require(outcomes.last?.outsideVersionKeptAt)
        #expect(try String(contentsOf: kept, encoding: .utf8) == "A\nB")
        #expect(!autosave.hasUnsavedText)
    }
}

/// Which threads ran a closure, safe to fill from any of them.
final class ThreadLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Bool] = []
    func add(_ value: Bool) { lock.withLock { stored.append(value) } }
    var values: [Bool] { lock.withLock { stored } }
}
