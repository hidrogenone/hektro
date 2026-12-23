import Foundation

public struct CodexRolloutMeta: Equatable, Sendable {
    public var id: String
    public var cwd: String
    public var isSubagent: Bool
    /// `source == "cli"`: written by the Codex TUI (Codex Desktop writes "vscode").
    public var isCli: Bool
}

/// Reads Codex rollout files: `$CODEX_HOME/sessions/YYYY/MM/DD/rollout-<ts>-<id>.jsonl`.
public enum CodexRollout {
    public static var defaultSessionsRoot: URL {
        let env = ProcessInfo.processInfo.environment
        let home = env["CODEX_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        return home.appendingPathComponent("sessions", isDirectory: true)
    }

    static func object(_ line: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: line) as? [String: Any]
    }

    public static func meta(fromLine line: Data) -> CodexRolloutMeta? {
        guard let record = object(line), record["type"] as? String == "session_meta",
              let payload = record["payload"] as? [String: Any],
              let id = payload["id"] as? String, let cwd = payload["cwd"] as? String else { return nil }
        let sessionId = payload["session_id"] as? String ?? id
        let isSubagent = sessionId != id || (payload["source"] as? [String: Any])?["subagent"] != nil
        return CodexRolloutMeta(id: id, cwd: cwd, isSubagent: isSubagent, isCli: payload["source"] as? String == "cli")
    }

    public static func event(fromLine line: Data) -> CodexLogEvent? {
        guard let record = object(line), let type = record["type"] as? String,
              let payload = record["payload"] as? [String: Any] else { return nil }
        switch type {
        case "session_meta":
            guard let id = payload["id"] as? String, let cwd = payload["cwd"] as? String else { return nil }
            return .sessionMeta(id: id, cwd: cwd)
        case "event_msg":
            switch payload["type"] as? String {
            case "task_started": return .taskStarted
            case "task_complete": return .taskComplete(lastMessage: payload["last_agent_message"] as? String)
            case "turn_aborted": return .turnAborted
            default: return nil // token_count etc. are not progress signals
            }
        case "response_item":
            // Tool CALL lines are written before the approval prompt; only OUTPUT lines mean a tool ran.
            guard let kind = payload["type"] as? String, kind.hasSuffix("_output") else { return nil }
            return .progress
        default:
            return nil
        }
    }

    public static func timestamp(fromLine line: Data) -> Date? {
        guard let text = object(line)?["timestamp"] as? String else { return nil }
        return try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)
    }

    /// Rollout lines are searched only in the first MiB of a file. Real rollouts have their first
    /// `task_started` within ~200 KB (measured on 457 files) and rollouts reach hundreds of MB, so
    /// whole-file reads must never happen on the tail's queue.
    static let headLimit = 1 << 20
    private static let chunkSize = 64 * 1024

    /// Timestamp of the first `task_started` line, if it is within the first MiB of the file.
    public static func firstTaskStartedAt(_ url: URL) -> Date? {
        var found: Date?
        scanHead(url) { line in
            guard event(fromLine: line) == .taskStarted else { return false }
            found = timestamp(fromLine: line)
            return true
        }
        return found
    }

    /// Streams the first `limit` bytes of a file line by line, until `body` returns true.
    /// A final unterminated line is passed too; a half-written one simply fails to parse.
    static func scanHead(_ url: URL, limit: Int = headLimit, _ body: (Data) -> Bool) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        var buffer = Data()
        var total = 0
        while total < limit {
            guard let chunk = try? handle.read(upToCount: min(chunkSize, limit - total)), !chunk.isEmpty else { break }
            total += chunk.count
            buffer.append(chunk)
            var start = buffer.startIndex
            while let newline = buffer[start...].firstIndex(of: 10) {
                if body(Data(buffer[start..<newline])) { return }
                start = buffer.index(after: newline)
            }
            buffer.removeSubrange(buffer.startIndex..<start)
        }
        if !buffer.isEmpty { _ = body(buffer) }
    }

    /// Rollout files in the three most recent day folders.
    public static func recentFiles(sessionsRoot: URL) -> [URL] {
        let fm = FileManager.default
        func children(_ url: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.hasDirectoryPath }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        }
        var days: [URL] = []
        outer: for year in children(sessionsRoot) {
            for month in children(year) {
                for day in children(month) {
                    days.append(day)
                    if days.count == 3 { break outer }
                }
            }
        }
        return days.flatMap { day in
            ((try? fm.contentsOfDirectory(at: day, includingPropertiesForKeys: [.creationDateKey])) ?? [])
                .filter { $0.lastPathComponent.hasPrefix("rollout-") && $0.pathExtension == "jsonl" }
        }
    }

    public static func file(forSessionId id: String, sessionsRoot: URL) -> URL? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: sessionsRoot, includingPropertiesForKeys: [.contentModificationDateKey]) else { return nil }
        var best: (URL, Date)?
        for case let url as URL in enumerator where url.lastPathComponent.hasSuffix("-\(id).jsonl") {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if best == nil || date > best!.1 { best = (url, date) }
        }
        return best?.0
    }

    public static func creationDate(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }

    /// The first line of the file (without its newline); nil if it is not complete within the first MiB.
    /// Real first lines reach ~24 KB (`session_meta` carries the instructions).
    public static func firstLine(_ url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var buffer = Data()
        while buffer.count < headLimit {
            guard let chunk = try? handle.read(upToCount: min(chunkSize, headLimit - buffer.count)), !chunk.isEmpty else { return nil }
            let searchFrom = buffer.endIndex
            buffer.append(chunk)
            if let newline = buffer[searchFrom...].firstIndex(of: 10) { return Data(buffer[buffer.startIndex..<newline]) }
        }
        return nil
    }
}
