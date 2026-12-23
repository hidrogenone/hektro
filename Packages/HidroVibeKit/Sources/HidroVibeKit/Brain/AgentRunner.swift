// Packages/HidroVibeKit/Sources/HidroVibeKit/Brain/AgentRunner.swift
import Darwin
import Foundation

/// Which of the user's own agents does the thinking (Settings → "Brain").
public enum BrainAgent: String, Codable, Sendable, CaseIterable {
    case claude, codex
    public var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        }
    }
}

public struct AgentRunRequest: Sendable {
    public var agent: BrainAgent
    public var systemPrompt: String
    public var prompt: String
    /// JSON Schema text of the answer.
    public var schema: String
    public var cwd: URL
    /// The goal judge may read files (Read, Glob, Grep / Codex read-only sandbox); the brain and handoff may not.
    public var readsRepository: Bool
    public var timeout: Duration

    public init(agent: BrainAgent, systemPrompt: String, prompt: String, schema: String, cwd: URL,
                readsRepository: Bool, timeout: Duration = .seconds(60)) {
        self.agent = agent; self.systemPrompt = systemPrompt; self.prompt = prompt; self.schema = schema
        self.cwd = cwd; self.readsRepository = readsRepository; self.timeout = timeout
    }
}

public enum AgentRunError: Error, Equatable, Sendable {
    case binaryMissing(String)
    case notLoggedIn(String)
    case timedOut
    case failed(code: Int32, message: String)
    case invalidOutput(String)

    /// For the orchestrator log and loop rows.
    public var message: String {
        switch self {
        case .binaryMissing(let name): "\(name) is not installed (not found on PATH)"
        case .notLoggedIn(let name): "\(name) is not logged in"
        case .timedOut: "no answer within the time limit"
        case .failed(let code, let message): message.isEmpty ? "it exited with code \(code)" : message
        case .invalidOutput: "the answer was not in the expected format"
        }
    }
}

/// One headless call to the user's own Claude Code or Codex. No session is kept.
public struct AgentRunner: Sendable {
    public static let claudeModel = "haiku"

    public var searchPath: String
    public var baseEnvironment: [String: String]
    public var claudeBinary: String
    public var codexBinary: String
    public let allowsProcessExecution: Bool

    public init(searchPath: String, baseEnvironment: [String: String], claudeBinary: String = "claude", codexBinary: String = "codex", allowsProcessExecution: Bool = true) {
        self.searchPath = searchPath; self.baseEnvironment = baseEnvironment
        self.claudeBinary = claudeBinary; self.codexBinary = codexBinary
        self.allowsProcessExecution = allowsProcessExecution
    }

    public func arguments(for request: AgentRunRequest, schemaFile: URL, outputFile: URL) -> [String] {
        switch request.agent {
        case .claude:
            return ["-p", "--safe-mode", "--no-session-persistence", "--model", Self.claudeModel,
                    "--output-format", "json", "--json-schema", request.schema, "--system-prompt", request.systemPrompt,
                    "--tools"] + (request.readsRepository ? ["Read", "Glob", "Grep"] : [""])
        case .codex:
            // `notify=[]`: the user's notify program must not run for our calls; it also inherits our pipes.
            return ["exec", "-c", "notify=[]", "--ephemeral", "--skip-git-repo-check", "--sandbox", "read-only",
                    "--output-schema", schemaFile.path, "-o", outputFile.path, "-"]
        }
    }

    public func run(_ request: AgentRunRequest) async -> Result<Data, AgentRunError> {
        guard allowsProcessExecution else {
            return .failure(.failed(code: 126, message: "Automation is unavailable on the practice board."))
        }
        let name = request.agent == .claude ? claudeBinary : codexBinary
        let displayName = request.agent == .claude ? "claude" : "codex"
        guard let path = AgentLauncher.resolve(name, searchPath: searchPath) else { return .failure(.binaryMissing(displayName)) }

        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-brain-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let schemaFile = scratch.appendingPathComponent("schema.json"), outputFile = scratch.appendingPathComponent("answer.json")
        try? Data(request.schema.utf8).write(to: schemaFile)

        var environment = AgentLauncher.scrubbed(baseEnvironment)
        if !searchPath.isEmpty { environment["PATH"] = searchPath }
        environment["NO_COLOR"] = "1"

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments(for: request, schemaFile: schemaFile, outputFile: outputFile)
        process.currentDirectoryURL = request.cwd
        process.environment = environment
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch { return .failure(.failed(code: 126, message: error.localizedDescription)) }

        // Blocking pipe reads run on GCD threads, never on the cooperative pool.
        let stdoutTask = PipeReader(output.fileHandleForReading)
        let stderrTask = PipeReader(errors.fileHandleForReading)
        let stdin = Data((request.agent == .codex ? request.systemPrompt + "\n\n" + request.prompt : request.prompt).utf8)
        // Write from a background thread so a child that never reads stdin cannot block the deadline.
        let writer = input.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        DispatchQueue.global().async {
            try? writer.write(contentsOf: stdin)
            try? writer.close()
        }

        let deadline = ContinuousClock.now + request.timeout
        while process.isRunning {
            // A cancelled caller gets the same kill sequence as a timeout, and `.timedOut` back.
            if Task.isCancelled || ContinuousClock.now >= deadline {
                await Self.kill(process)
                // Do not await the readers: a grandchild that inherited the pipes keeps them open
                // for its whole life. The detached readers finish on their own.
                return .failure(.timedOut)
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        // A helper the agent started can inherit the pipes and outlive it: take what was written by
        // EOF or within 2 s, whichever comes first, instead of waiting for the helper to exit.
        let drained = DispatchTime.now() + .seconds(2)
        let stdout = String(decoding: await stdoutTask.value(until: drained), as: UTF8.self)
        let stderr = String(decoding: await stderrTask.value(until: drained), as: UTF8.self)
        let code = process.terminationStatus
        let result: Result<Data, AgentRunError>
        switch request.agent {
        case .claude: result = Self.parseClaude(stdout: stdout, stderr: stderr, code: code)
        case .codex:
            if code != 0 {
                result = .failure(.failed(code: code, message: Self.lastLine(stderr.isEmpty ? stdout : stderr)))
            } else if let data = try? Data(contentsOf: outputFile), Self.isJSONObject(data) {
                result = .success(data)
            } else {
                result = .failure(.invalidOutput(Self.lastLine(stdout)))
            }
        }
        // Login text only matters when the run failed; a valid answer may mention "codex login".
        if case .failure(.failed) = result, Self.looksLoggedOut(stdout + "\n" + stderr) {
            return .failure(.notLoggedIn(displayName))
        }
        return result
    }

    static func looksLoggedOut(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("not logged in") || lower.contains("please run /login") || lower.contains("codex login")
    }

    /// SIGTERM, then SIGKILL after up to 2 s.
    static func kill(_ process: Process) async {
        process.terminate()
        let until = ContinuousClock.now + .seconds(2)
        while process.isRunning && ContinuousClock.now < until {
            if Task.isCancelled {
                // Task.sleep would throw at once in a cancelled task; wait on a GCD timer instead of blocking a pool thread.
                await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                    DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(50)) { c.resume() }
                }
            } else { try? await Task.sleep(for: .milliseconds(50)) }
        }
        if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
    }

    static func parseClaude(stdout: String, stderr: String, code: Int32) -> Result<Data, AgentRunError> {
        let trimmed = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let envelope = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [String: Any] else {
            if code != 0 { return .failure(.failed(code: code, message: lastLine(stderr.isEmpty ? stdout : stderr))) }
            return .failure(.invalidOutput(lastLine(trimmed)))
        }
        if envelope["is_error"] as? Bool == true {
            return .failure(.failed(code: code, message: (envelope["result"] as? String) ?? "error"))
        }
        if let structured = envelope["structured_output"], JSONSerialization.isValidJSONObject(structured),
           let data = try? JSONSerialization.data(withJSONObject: structured) {
            return .success(data)
        }
        if let text = envelope["result"] as? String, let data = text.data(using: .utf8), isJSONObject(data) {
            return .success(data)
        }
        return .failure(.invalidOutput(lastLine((envelope["result"] as? String) ?? trimmed)))
    }

    static func isJSONObject(_ data: Data) -> Bool {
        (try? JSONSerialization.jsonObject(with: data)) is [String: Any]
    }

    static func lastLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).last.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
    }
}


/// Reads a pipe to EOF on a GCD thread; `value(until:)` suspends without holding a cooperative-pool
/// thread and returns what has arrived by EOF or by the deadline, whichever is first.
final class PipeReader: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private var finished = false
    private var waiter: CheckedContinuation<Data, Never>?

    init(_ handle: FileHandle) {
        DispatchQueue.global().async { [self] in
            // read(2) returns as soon as some bytes arrive, so a pipe held open still hands over its data.
            var chunk = [UInt8](repeating: 0, count: 64 * 1024)
            while true {
                let count = chunk.withUnsafeMutableBytes { Darwin.read(handle.fileDescriptor, $0.baseAddress, $0.count) }
                if count < 0 && errno == EINTR { continue }
                lock.lock()
                guard count > 0 else {
                    finished = true
                    let w = waiter, bytes = buffer
                    waiter = nil
                    lock.unlock()
                    w?.resume(returning: bytes)
                    return
                }
                buffer.append(contentsOf: chunk[0..<count])
                lock.unlock()
            }
        }
    }

    func value(until deadline: DispatchTime) async -> Data {
        await withCheckedContinuation { (c: CheckedContinuation<Data, Never>) in
            lock.lock()
            if finished { let bytes = buffer; lock.unlock(); c.resume(returning: bytes); return }
            waiter = c
            lock.unlock()
            DispatchQueue.global().asyncAfter(deadline: deadline) { [self] in
                lock.lock()
                let w = waiter, bytes = buffer
                waiter = nil
                lock.unlock()
                w?.resume(returning: bytes)
            }
        }
    }
}
