// Packages/HidroVibeKit/Sources/HidroVibeKit/Handoff/HandoffBrief.swift
import Foundation

/// The text typed into the receiving console. Never sent: the user presses Enter.
public enum HandoffBrief {
    public static let schema = #"{"type":"object","properties":{"brief":{"type":"string"}},"required":["brief"],"additionalProperties":false}"#
    public static let systemPrompt = """
    You write handoff briefs between coding agents. Another agent will continue the work from your brief alone. \
    Use exactly these headings: Goal, Done so far, Next step, Files touched, Watch out. At most 300 words. \
    Be concrete: names of files, functions, commands, errors. Answer with JSON only.
    """

    public static func prompt(turns: [DigestTurn], gitStatus: String, diffStat: String, sourceName: String, sourceAgent: AgentKind) -> String {
        let conversation = turns.map { "\($0.role == .user ? "USER" : "AGENT"): \($0.text)" }.joined(separator: "\n\n")
        return """
        Write the handoff brief for the work \(sourceName) (\(sourceAgent.displayName)) was doing.

        Conversation (oldest first):
        \(conversation.isEmpty ? "(no conversation found)" : conversation)

        git status --short:
        \(gitStatus.isEmpty ? "(not a git repository or no changes)" : gitStatus)

        git diff --stat:
        \(diffStat.isEmpty ? "(none)" : diffStat)
        """
    }

    public static func mechanical(turns: [DigestTurn], diffStat: String, sourceName: String, sourceAgent: AgentKind, reason: String) -> String {
        let requests = turns.filter { $0.role == .user }.suffix(3).enumerated().map { "\($0.offset + 1). \($0.element.text)" }
        return """
        Handoff from \(sourceName) (\(sourceAgent.displayName)) — no summary (\(reason)).

        Last requests:
        \(requests.isEmpty ? "(none found)" : requests.joined(separator: "\n"))

        Changed files:
        \(diffStat.isEmpty ? "(none)" : diffStat)
        """
    }

    public static func make(runner: AgentRunner, brain: BrainAgent, turns: [DigestTurn], gitStatus: String, diffStat: String,
                            sourceName: String, sourceAgent: AgentKind) async -> String {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-handoff-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        let request = AgentRunRequest(agent: brain, systemPrompt: systemPrompt,
                                      prompt: prompt(turns: turns, gitStatus: gitStatus, diffStat: diffStat,
                                                     sourceName: sourceName, sourceAgent: sourceAgent),
                                      schema: schema, cwd: empty, readsRepository: false)
        let reason: String
        switch await runner.run(request) {
        case .success(let data):
            if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let brief = (object["brief"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !brief.isEmpty {
                return "Handoff from \(sourceName) (\(sourceAgent.displayName)):\n\n\(brief)"
            }
            reason = AgentRunError.invalidOutput("").message
        case .failure(let error):
            reason = error.message
        }
        return mechanical(turns: turns, diffStat: diffStat, sourceName: sourceName, sourceAgent: sourceAgent, reason: reason)
    }

    /// `git status --short` and `git diff --stat` of the folder; empty strings when it is not a repo.
    public static func gitSummary(projectPath: String) async -> (status: String, diffStat: String) {
        async let status = git(["status", "--short"], in: projectPath)
        async let diff = git(["diff", "--stat"], in: projectPath)
        return (await status, await diff)
    }

    /// Runs git; a git still running after `gitTimeout` is terminated and yields "" (the reader is not
    /// waited for after the kill, so a stuck git can never block the handoff).
    static let gitTimeout: TimeInterval = 10

    private static func git(_ arguments: [String], in folder: String) async -> String {
        // The subprocess wait blocks, so it runs on a GCD thread rather than the cooperative pool.
        await withCheckedContinuation { (c: CheckedContinuation<String, Never>) in
            DispatchQueue.global().async { c.resume(returning: gitBlocking(arguments, in: folder)) }
        }
    }

    private static func gitBlocking(_ arguments: [String], in folder: String) -> String {
        do {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-C", folder] + arguments
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            let exited = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in exited.signal() }
            guard (try? process.run()) != nil else { return "" }
            let box = DataBox()
            let read = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                box.set(output.fileHandleForReading.readDataToEndOfFile())
                read.signal()
            }
            guard exited.wait(timeout: .now() + gitTimeout) == .success else {
                process.terminate()
                return ""
            }
            guard process.terminationStatus == 0, read.wait(timeout: .now() + 2) == .success else { return "" }
            return String(String(decoding: box.get(), as: UTF8.self).prefix(4000)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private final class DataBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func set(_ value: Data) { lock.withLock { data = value } }
        func get() -> Data { lock.withLock { data } }
    }
}
