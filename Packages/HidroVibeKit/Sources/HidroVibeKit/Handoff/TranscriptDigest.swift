// Packages/HidroVibeKit/Sources/HidroVibeKit/Handoff/TranscriptDigest.swift
import Foundation

public struct DigestTurn: Equatable, Sendable {
    public enum Role: String, Sendable { case user, assistant }
    public var role: Role
    public var text: String
    public init(role: Role, text: String) { self.role = role; self.text = text }
}

/// The human-readable turns of a conversation file: tool calls, tool results, thinking,
/// meta lines, sub-agents and injected context are left out.
public enum TranscriptDigest {
    public static let maxTurns = 20
    public static let maxCharacters = 30_000

    public static func claudeTurns(jsonl: Data) -> [DigestTurn] {
        lines(jsonl).compactMap { object -> DigestTurn? in
            guard let type = object["type"] as? String, type == "user" || type == "assistant",
                  object["isMeta"] as? Bool != true, object["isSidechain"] as? Bool != true,
                  let message = object["message"] as? [String: Any] else { return nil }
            let text: String
            if let string = message["content"] as? String {
                text = string
            } else if let items = message["content"] as? [[String: Any]] {
                text = items.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
            } else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("<") else { return nil }
            return DigestTurn(role: type == "user" ? .user : .assistant, text: trimmed)
        }
    }

    public static func codexTurns(jsonl: Data) -> [DigestTurn] {
        lines(jsonl).compactMap { object -> DigestTurn? in
            guard object["type"] as? String == "response_item", let payload = object["payload"] as? [String: Any],
                  payload["type"] as? String == "message", let role = payload["role"] as? String,
                  role == "user" || role == "assistant", let items = payload["content"] as? [[String: Any]] else { return nil }
            let text = items.compactMap { $0["text"] as? String }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !text.hasPrefix("<"), !text.hasPrefix("# AGENTS.md instructions") else { return nil }
            return DigestTurn(role: role == "user" ? .user : .assistant, text: text)
        }
    }

    /// The newest `maxTurns` turns whose text fits `maxCharacters`; the newest turn is cut from its
    /// start if it alone is too long.
    public static func trimmed(_ turns: [DigestTurn]) -> [DigestTurn] {
        var kept: [DigestTurn] = []
        var total = 0
        for turn in turns.suffix(maxTurns).reversed() {
            if total + turn.text.count <= maxCharacters {
                kept.append(turn)
                total += turn.text.count
            } else {
                if kept.isEmpty { kept.append(DigestTurn(role: turn.role, text: String(turn.text.suffix(maxCharacters)))) }
                break
            }
        }
        return kept.reversed()
    }

    public static func claudeTranscript(sessionId: String, projectsDir: URL) -> URL? {
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(at: projectsDir, includingPropertiesForKeys: nil) else { return nil }
        return folders.map { $0.appendingPathComponent("\(sessionId).jsonl") }.first { fm.fileExists(atPath: $0.path) }
    }

    /// The last `maxBytes` of a file, starting at a line boundary (the first partial line is dropped).
    public static func tailData(of url: URL, maxBytes: Int) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return Data() }
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        guard (try? handle.seek(toOffset: start)) != nil, let data = try? handle.readToEnd() else { return Data() }
        guard start > 0 else { return data }
        // A cut that lands exactly on a line start keeps that line.
        if let before = try? { () throws -> Data? in
            try handle.seek(toOffset: start - 1); return try handle.read(upToCount: 1)
        }(), before == Data([0x0A]) { return data }
        guard let newline = data.firstIndex(of: 0x0A) else { return Data() }
        return data.suffix(from: data.index(after: newline))
    }

    private static func lines(_ data: Data) -> [[String: Any]] {
        String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
        }
    }
}
