import Foundation

/// The one global note behind the Notes panel (⌘4): `<data folder>/notes/notes.txt`, plain UTF-8, the same
/// text in every project. The user's ask is a note that "is never deleted", so this type is built to never lose it:
/// - every write is atomic (a temp file renamed over the old one), so a crash mid-write leaves the old file whole;
/// - a file that exists but cannot be read (permissions, not UTF-8, a folder in its place) is never written over:
///   `load` reports it and every `save` refuses until a later `load` succeeds;
/// - every save that removes text first appends exactly what it removed (the span between the common start and the
///   common end of the version on disk and the new text) to `history/removed-<yyyy-MM-dd>.txt`, an append-only log:
///   `--- <yyyy-MM-dd HH:mm:ss> removed <N> bytes`, a newline, the N removed bytes, a newline. If that append fails
///   the save writes nothing. So every byte a save takes away can be found again, however it was taken;
/// - `history/` also keeps whole versions, for convenience:
///   - the last version of every earlier day (`notes-<yyyy-MM-dd>.txt`, named by that version's modification day);
///   - the version on disk when the saves since the last whole copy have removed, in total, `removalLimit` bytes or
///     more, or half of the longest the note has been since then (`notes-<yyyy-MM-dd-HHmmss>.txt`). Earlier small
///     removals of that run are not in it; they are in the removed log;
///   - a version that was changed outside Hektro, before Hektro's text replaces it (same stamped name);
///   - Hektro's own version, before a reload takes an outside change that removed any of it;
/// - a whole copy appears complete or not at all (written to a hidden temp name, then renamed into place without
///   replacing anything); nothing here deletes, shortens or overwrites a file under `history/` (the one exception: a
///   removed-log append that fails half-way takes back the bytes it wrote), and history is never pruned.
/// The data folder is outside the app bundle, so app updates (Sparkle swaps the bundle) never touch it.
///
/// Not thread-safe: `NotesAutosave` confines every call to one serial queue, off the main thread.
public final class NotesStore: @unchecked Sendable {
    public static let folderName = "notes"
    public static let fileName = "notes.txt"
    public static let historyFolderName = "history"
    /// Removed bytes (UTF-8: never fewer than characters) that make a history copy whatever the note's length.
    public static let removalLimit = 200
    /// The removed-text log's name before its day: `removed-<yyyy-MM-dd>.txt` in `history/`.
    public static let removedLogPrefix = "removed-"

    public enum LoadResult: Equatable, Sendable {
        /// The note (empty when there is no file yet). Saving is allowed.
        case loaded(String)
        /// The file is there but could not be read; the note is read-only until a later load succeeds.
        case unreadable(String)
    }

    /// What a save did, for the panel.
    public struct SaveOutcome: Equatable, Sendable {
        /// False when the file already held the text.
        public var wroteFile = false
        /// History copies this save made, oldest first.
        public var copies: [URL] = []
        /// notes.txt had been changed outside Hektro; that version is kept here (made by this save or an earlier
        /// attempt of it that failed to write).
        public var outsideVersionKeptAt: URL?

        public init(wroteFile: Bool = false, copies: [URL] = [], outsideVersionKeptAt: URL? = nil) {
            self.wroteFile = wroteFile
            self.copies = copies
            self.outsideVersionKeptAt = outsideVersionKeptAt
        }
    }

    /// The file compared with what Hektro last read or wrote, for the panel's reload.
    public enum Reload: Equatable, Sendable {
        case unchanged
        /// Changed outside Hektro; this is its text now. `keptAt`: Hektro's version, kept first because the change
        /// removed some of it.
        case reloaded(String, keptAt: URL?)
        /// Changed into something that cannot be read; the note is read-only now. `keptAt` as above.
        case unreadable(String, keptAt: URL?)
    }

    public enum SaveError: Error, Equatable, LocalizedError {
        /// No successful `load` yet: the file on disk has not been seen, so it is not written over.
        case notLoaded
        /// The last `load` failed; its message.
        case unreadable(String)
        /// The file could not be read just before writing, so it was left alone.
        case readFailed(String)
        /// A history copy could not be made, so the file was left alone (it would have been the only copy).
        case historyFailed(String)
        /// The removed text could not be added to the removed log, so the file was left alone.
        case removedLogFailed(String)
        /// The write itself failed; the previous file is untouched (atomic write).
        case writeFailed(String)

        public var errorDescription: String? {
            switch self {
            case .notLoaded: "Notes haven't been read yet, so nothing was saved."
            case .unreadable(let message): message
            case .readFailed(let message): "Couldn't read notes.txt before saving, so it was left as it is: \(message)"
            case .historyFailed(let message): "Couldn't keep a copy of the previous notes, so nothing was saved: \(message)"
            case .removedLogFailed(let message): "Couldn't record the removed text in history, so nothing was saved: \(message)"
            case .writeFailed(let message): "Couldn't save notes: \(message)"
            }
        }
    }

    public let directory: URL
    public var fileURL: URL { directory.appendingPathComponent(Self.fileName) }
    public var historyURL: URL { directory.appendingPathComponent(Self.historyFolderName, isDirectory: true) }

    private let now: () -> Date
    private let calendar: Calendar
    private let fileManager: FileManager
    /// The bytes the file held after the last successful load or save; nil until a load succeeds (and after one fails).
    private var known: Data?
    /// Why the last load failed; `save` repeats it.
    private var loadFailure: String?
    /// The most recent history copy this store made: a version equal to it is in history already.
    private var kept: (data: Data, url: URL)?
    /// Bytes the saves since the last history copy (or load) removed, summed save by save.
    private var removedSinceCopy = 0
    /// The longest the note has been since then: "half the note" is measured against it.
    private var highWater = 0
    /// Removals the last save attempts logged (source bytes and range): a retry after a failed write logs them once.
    private var logged: [(source: Data, range: Range<Int>)] = []
    /// Writes one removed-log entry at the end of the open log. Replaced in tests to fail half-way (a full disk).
    var appendEntry: (FileHandle, Data) throws -> Void = { handle, entry in try handle.write(contentsOf: entry) }

    /// Gregorian in the Mac's current time zone: the file names stay yyyy-MM-dd whatever calendar the user picked.
    public static var localCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    /// `root` is the data folder (`WorkspaceStore.root`, which honours `HV_DATA_DIR`). `now` and `calendar` (its time
    /// zone decides where a day ends) are injectable so tests never wait for midnight.
    public init(root: URL, now: @escaping () -> Date = Date.init, calendar: Calendar = NotesStore.localCalendar,
                fileManager: FileManager = .default) {
        directory = root.appendingPathComponent(Self.folderName, isDirectory: true)
        self.now = now
        self.calendar = calendar
        self.fileManager = fileManager
    }

    /// True after a load that succeeded: only then may `save` write.
    public var isWritable: Bool { known != nil }

    /// Reads the note. No file yet is an empty note; any other failure makes the note read-only.
    public func load() -> LoadResult {
        known = nil
        loadFailure = nil
        let data: Data
        switch readDisk() {
        case .missing:
            data = Data()
        case .failed(let error):
            return failed("notes.txt exists but couldn't be read, so Hektro will not write over it: "
                + "\(error.localizedDescription) Fix the file, then close and reopen Notes (⌘4).")
        case .data(let bytes):
            data = bytes
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return failed("notes.txt isn't UTF-8 text, so Hektro will not write over it. "
                + "Fix the file, then close and reopen Notes (⌘4).")
        }
        known = data
        removedSinceCopy = 0
        highWater = data.count
        return .loaded(text)
    }

    private func failed(_ message: String) -> LoadResult {
        loadFailure = message
        return .unreadable(message)
    }

    /// True when notes.txt no longer holds what the last load or save saw (another app or an agent changed it).
    public func changedOutside() -> Bool {
        guard let known else { return false }
        switch readDisk() {
        case .missing: return !known.isEmpty
        case .data(let data): return data != known
        case .failed: return true
        }
    }

    /// Takes an outside change to notes.txt: Hektro's last version goes to history first when the change removed any
    /// of it, then the file is read again. Throws (and reads nothing) when that copy cannot be made.
    public func reloadIfChangedOutside() throws -> Reload {
        guard let known else { return .unchanged }
        let disk: Data?
        switch readDisk() {
        case .missing: disk = Data()
        case .data(let data): disk = data
        case .failed: disk = nil
        }
        if disk == known { return .unchanged }
        var keptAt: URL?
        if !known.isEmpty, known != kept?.data {
            let removesText = disk.map { String(data: $0, encoding: .utf8) == nil || Self.removedBytes(from: known, to: $0) > 0 } ?? true
            if removesText { keptAt = try keepStampedCopy(of: known, at: now()) }
        }
        switch load() {
        case .loaded(let text): return .reloaded(text, keptAt: keptAt)
        case .unreadable(let message): return .unreadable(message, keptAt: keptAt)
        }
    }

    /// Writes `text` as the note, first keeping in `history/` whatever version it would replace (see the type).
    @discardableResult
    public func save(_ text: String) throws -> SaveOutcome {
        guard let known else { throw loadFailure.map(SaveError.unreadable) ?? .notLoaded }
        let new = Data(text.utf8)
        let previous: Data?
        switch readDisk() {
        case .missing: previous = nil
        case .data(let data): previous = data
        case .failed(let error): throw SaveError.readFailed(error.localizedDescription)
        }
        if previous == new {
            self.known = new
            return SaveOutcome()
        }
        let date = now()
        var outcome = SaveOutcome(wroteFile: true)
        // Whether the version being replaced is in history (so nothing this save removes can be lost).
        var previousIsKept = false
        var removed = 0
        if previous?.isEmpty ?? true, !known.isEmpty {
            // notes.txt was deleted or emptied outside Hektro: what the new text drops from Hektro's last saved version
            // (a deletion the user made meanwhile) is in no file on disk, so it goes to the removed log first.
            try logRemoval(of: Self.removedRange(from: known, to: new), in: known, at: date,
                           note: " from Hektro's last saved version (notes.txt had been deleted or emptied outside Hektro)")
        }
        if let previous, !previous.isEmpty {
            let changedOutside = previous != known
            // What this save takes away goes to the removed log first: nothing removed is ever only in memory.
            let removal = Self.removedRange(from: previous, to: new)
            removed = removal.count
            try logRemoval(of: removal, in: previous, at: date)
            if changedOutside {
                // Hektro's own last version was replaced outside; what the new text drops from it is logged too.
                try logRemoval(of: Self.removedRange(from: known, to: new), in: known, at: date,
                               note: " from Hektro's last saved version (notes.txt had changed outside Hektro)")
            }
            if previous == kept?.data {
                previousIsKept = true
            } else if let daily = try keepDailyCopy(of: previous, today: date) {
                outcome.copies.append(daily)
                previousIsKept = true
            }
            if changedOutside {
                if !previousIsKept { outcome.copies.append(try keepStampedCopy(of: previous, at: date)) }
                outcome.outsideVersionKeptAt = kept?.url
                previousIsKept = true
            } else if !previousIsKept {
                let total = removedSinceCopy + removed
                if removed > 0, total >= Self.removalLimit || total * 2 >= max(highWater, previous.count) {
                    outcome.copies.append(try keepStampedCopy(of: previous, at: date))
                    previousIsKept = true
                }
            }
        }
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try new.write(to: fileURL, options: .atomic)
        } catch {
            throw SaveError.writeFailed(error.localizedDescription)
        }
        // The file's date is the clock's, so the day rule reads the same clock (tests inject one).
        try? fileManager.setAttributes([.modificationDate: date], ofItemAtPath: fileURL.path)
        self.known = new
        if previousIsKept {
            // Everything before this save is in history: losses count from here.
            removedSinceCopy = 0
            highWater = new.count
        } else {
            removedSinceCopy += removed
            highWater = max(highWater, new.count)
        }
        return outcome
    }

    /// Appends `source[range]` to today's removed log (see the type): opened for appending only (never cut short),
    /// written at its end and synced to disk. A removal logged by an earlier attempt of the same save is not repeated.
    private func logRemoval(of range: Range<Int>, in source: Data, at date: Date, note: String = "") throws {
        guard !range.isEmpty, !logged.contains(where: { $0.range == range && $0.source == source }) else { return }
        let bytes = source.subdata(in: (source.startIndex + range.lowerBound)..<(source.startIndex + range.upperBound))
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        let time = String(format: "%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
        var entry = Data("--- \(day(date)) \(time) removed \(bytes.count) bytes\(note)\n".utf8)
        entry.append(bytes)
        entry.append(0x0A)
        let log = historyURL.appendingPathComponent("\(Self.removedLogPrefix)\(day(date)).txt")
        do {
            try fileManager.createDirectory(at: historyURL, withIntermediateDirectories: true)
            let (descriptor, code) = log.withUnsafeFileSystemRepresentation { path in
                let descriptor = open(path!, O_WRONLY | O_APPEND | O_CREAT, 0o644)
                return (descriptor, errno)
            }
            guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            let sizeBefore = try handle.seekToEnd()
            do {
                try appendEntry(handle, entry)
                try handle.synchronize()
            } catch {
                // A full disk can stop the write half-way: the bytes this call wrote go again (and only those), so no
                // header in the log ever claims more bytes than follow it.
                try? handle.truncate(atOffset: sizeBefore)
                try? handle.synchronize()
                throw error
            }
            try handle.close()
        } catch {
            throw SaveError.removedLogFailed(error.localizedDescription)
        }
        logged = Array((logged + [(source, range)]).suffix(2))
    }

    /// The first save of a day keeps the previous version under the day it was last written, unless that day is kept
    /// already. A 0-byte file under that name is a copy that failed half-way (daily copies are never of an empty
    /// note), so it is made again.
    private func keepDailyCopy(of previous: Data, today: Date) throws -> URL? {
        let modified = (try? fileManager.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date
        guard let modified, !calendar.isDate(modified, inSameDayAs: today) else { return nil }
        let copy = historyURL.appendingPathComponent("notes-\(day(modified)).txt")
        let existingSize = (try? fileManager.attributesOfItem(atPath: copy.path))?[.size] as? Int
        if let existingSize, existingSize > 0 { return nil }
        do {
            let temp = try writeTemp(previous)
            guard try move(temp, to: copy, replacingEmpty: existingSize == 0) else { return nil }
        } catch {
            throw SaveError.historyFailed(error.localizedDescription)
        }
        kept = (previous, copy)
        return copy
    }

    /// A copy named by the second; a second copy in the same second gets `-2`, `-3`… (never written over).
    private func keepStampedCopy(of data: Data, at date: Date) throws -> URL {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        let stamp = "notes-\(day(date))-" + String(format: "%02d%02d%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
        do {
            let temp = try writeTemp(data)
            var counter = 1
            while true {
                let copy = historyURL.appendingPathComponent(counter == 1 ? "\(stamp).txt" : "\(stamp)-\(counter).txt")
                if try move(temp, to: copy) {
                    kept = (data, copy)
                    return copy
                }
                counter += 1
            }
        } catch {
            throw SaveError.historyFailed(error.localizedDescription)
        }
    }

    /// The copy's bytes under a hidden name in `history/`, written atomically: a full disk leaves no partial file.
    private func writeTemp(_ data: Data) throws -> URL {
        try fileManager.createDirectory(at: historyURL, withIntermediateDirectories: true)
        let temp = historyURL.appendingPathComponent(".copy-\(UUID().uuidString).tmp")
        try data.write(to: temp, options: .atomic)
        return temp
    }

    /// Renames the finished temp file to its history name. False when that name is taken (the temp stays, hidden);
    /// with `replacingEmpty` the name holds a 0-byte leftover, which the copy replaces.
    private func move(_ temp: URL, to target: URL, replacingEmpty: Bool = false) throws -> Bool {
        let (status, code) = temp.withUnsafeFileSystemRepresentation { from in
            target.withUnsafeFileSystemRepresentation { to in
                let status = replacingEmpty ? rename(from!, to!) : renamex_np(from!, to!, UInt32(RENAME_EXCL))
                return (status, errno)
            }
        }
        if status == 0 { return true }
        if code == EEXIST { return false }
        throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }

    private func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private enum Disk {
        case missing
        case data(Data)
        case failed(Error)
    }

    private func readDisk() -> Disk {
        do {
            return .data(try Data(contentsOf: fileURL))
        } catch where Self.isMissing(error) {
            return .missing
        } catch {
            return .failed(error)
        }
    }

    /// Bytes of `old` that `new` does not keep, counted as the one span between their common start and common end.
    /// Two edits far apart count everything between them, so it can count too much but never too little.
    static func removedBytes(from old: Data, to new: Data) -> Int { removedRange(from: old, to: new).count }

    /// That span, as offsets into `old`, widened to whole UTF-8 characters (so the removed log stays valid text).
    /// Empty when `new` only adds to `old`.
    static func removedRange(from old: Data, to new: Data) -> Range<Int> {
        old.withUnsafeBytes { a in
            new.withUnsafeBytes { b in
                let limit = min(a.count, b.count)
                let prefix = commonPrefix(a, b, limit: limit)
                let suffix = commonSuffix(a, b, limit: limit - prefix)
                var start = prefix
                var end = a.count - suffix
                guard start < end else { return start..<start }
                // A UTF-8 continuation byte is 10xxxxxx: never start or end the span inside a character.
                while start > 0, a[start] & 0xC0 == 0x80 { start -= 1 }
                while end < a.count, a[end] & 0xC0 == 0x80 { end += 1 }
                return start..<end
            }
        }
    }

    private static let chunk = 4096

    private static func commonPrefix(_ a: UnsafeRawBufferPointer, _ b: UnsafeRawBufferPointer, limit: Int) -> Int {
        var count = 0
        while count + chunk <= limit, memcmp(a.baseAddress! + count, b.baseAddress! + count, chunk) == 0 { count += chunk }
        while count < limit, a[count] == b[count] { count += 1 }
        return count
    }

    private static func commonSuffix(_ a: UnsafeRawBufferPointer, _ b: UnsafeRawBufferPointer, limit: Int) -> Int {
        var count = 0
        while count + chunk <= limit,
              memcmp(a.baseAddress! + (a.count - count - chunk), b.baseAddress! + (b.count - count - chunk), chunk) == 0 {
            count += chunk
        }
        while count < limit, a[a.count - 1 - count] == b[b.count - 1 - count] { count += 1 }
        return count
    }

    private static func isMissing(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == CocoaError.fileReadNoSuchFile.rawValue
            || error.code == CocoaError.fileNoSuchFile.rawValue {
            return true
        }
        return error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT)
    }
}
