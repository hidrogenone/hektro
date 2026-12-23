// Packages/HidroVibeKit/Sources/HidroVibeKit/Fleet/LiveCaption.swift
import Foundation

/// "What is this console working on", in one short line: the last thing the user asked it, read from
/// the agent's own conversation file. No model call, so it costs nothing and is never invented.
public enum LiveCaption {
    public static let limit = 120
    /// The conversation's tail is read first; a turn buried under more tool output than this is looked
    /// for once more in a larger tail.
    static let tails = [512 * 1024, 8 * 1024 * 1024]

    /// Lines the agent writes as the user that nobody typed: Esc ("[Request interrupted by user]", also
    /// "… for tool use") and the summary `/compact` leaves at the top of the continued conversation.
    static let notPrompts = ["[Request interrupted", "This session is being continued"]

    /// A prompt shorter than this ("da", "fă direct") says nothing about the work on its own.
    public static let shortPrompt = 20

    /// The newest user turn on one line: whitespace collapsed, cut at `limit` characters with an ellipsis.
    /// When the newest turn is only a short go-ahead, the task is the last longer prompt before it, and the
    /// go-ahead follows it after an arrow.
    public static func line(from turns: [DigestTurn], limit: Int = limit) -> String? {
        let prompts = turns.filter { $0.role == .user }.map { $0.text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { text in !text.isEmpty && !notPrompts.contains { text.hasPrefix($0) } }
        guard let last = prompts.last else { return nil }
        var flat = last
        if last.count < shortPrompt, let task = prompts.dropLast().last(where: { $0.count >= shortPrompt }) {
            let room = max(limit - last.count - 3, shortPrompt)
            flat = cut(task, to: room) + " → " + last
        }
        return cut(flat, to: limit)
    }

    private static func cut(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        return text.prefix(max(limit - 1, 0)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Reads the caption from disk. Nil for a shell, a console with no conversation yet, or no user turn.
    public static func read(agent: AgentKind, sessionId: String?,
                            claudeProjectsDir: URL = TranscriptLocator.defaultClaudeProjectsDir,
                            codexSessionsRoot: URL = CodexRollout.defaultSessionsRoot) -> String? {
        guard let sessionId, !sessionId.isEmpty else { return nil }
        let url: URL?
        switch agent {
        case .zsh: return nil
        case .claude: url = TranscriptDigest.claudeTranscript(sessionId: sessionId, projectsDir: claudeProjectsDir)
        case .codex: url = CodexRollout.file(forSessionId: sessionId, sessionsRoot: codexSessionsRoot)
        }
        guard let url else { return nil }
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
        return read(agent: agent, url: url, size: size)
    }

    /// The caption of one conversation file of `size` bytes.
    static func read(agent: AgentKind, url: URL, size: Int) -> String? {
        for tail in tails {
            let data = TranscriptDigest.tailData(of: url, maxBytes: tail)
            let turns = agent == .claude ? TranscriptDigest.claudeTurns(jsonl: data) : TranscriptDigest.codexTurns(jsonl: data)
            if let line = line(from: turns) { return line }
            if size <= tail { break } // the whole file was already read
        }
        return nil
    }
}

/// Remembers each conversation's file and caption, so the 2 s refresh re-reads a file only when it grew
/// or changed: finding a file means listing folders, and a long run means megabytes to parse.
public final class LiveCaptionCache: @unchecked Sendable {
    private struct Entry { var url: URL; var size: Int; var modified: Date; var line: String? }
    private let lock = NSLock()
    private var entries: [String: Entry] = [:] // guarded by lock
    /// How many times a file was actually parsed (tests read it).
    public private(set) var parses = 0

    public init() {}

    public func caption(agent: AgentKind, sessionId: String?,
                        claudeProjectsDir: URL = TranscriptLocator.defaultClaudeProjectsDir,
                        codexSessionsRoot: URL = CodexRollout.defaultSessionsRoot) -> String? {
        guard agent != .zsh, let sessionId, !sessionId.isEmpty else { return nil }
        let key = "\(agent.rawValue):\(sessionId)"
        let cached = lock.withLock { entries[key] }
        let fm = FileManager.default
        var url = cached?.url
        if url == nil || !fm.fileExists(atPath: url!.path) {
            url = agent == .claude ? TranscriptDigest.claudeTranscript(sessionId: sessionId, projectsDir: claudeProjectsDir)
                                   : CodexRollout.file(forSessionId: sessionId, sessionsRoot: codexSessionsRoot)
        }
        guard let url, let attributes = try? fm.attributesOfItem(atPath: url.path) else { return nil }
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        let modified = attributes[.modificationDate] as? Date ?? .distantPast
        if let cached, cached.url == url, cached.size == size, cached.modified == modified { return cached.line }
        let line = LiveCaption.read(agent: agent, url: url, size: size)
        lock.withLock {
            parses += 1
            entries[key] = Entry(url: url, size: size, modified: modified, line: line)
        }
        return line
    }
}
