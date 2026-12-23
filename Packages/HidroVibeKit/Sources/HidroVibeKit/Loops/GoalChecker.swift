import Darwin
import Foundation

/// Answers "is the loop's goal reached?".
public struct GoalChecker: Sendable {
    public var runner: AgentRunner
    public var shell: String
    public var commandTimeout: Duration

    public init(runner: AgentRunner, shell: String = "/bin/zsh", commandTimeout: Duration = .seconds(600)) {
        self.runner = runner; self.shell = shell; self.commandTimeout = commandTimeout
    }

    public static let judgeSchema = #"{"type":"object","properties":{"met":{"type":"boolean"},"reason":{"type":"string"}},"required":["met","reason"],"additionalProperties":false}"#

    public func check(_ goal: LoopGoal, projectPath: String, brain: BrainAgent) async -> GoalVerdict {
        guard runner.allowsProcessExecution else { return .failed("Automation is unavailable on the practice board.") }
        switch goal {
        case .commandPasses(let command): return await runCommand(command, projectPath: projectPath)
        case .agentJudges(let question): return await judge(question, projectPath: projectPath, brain: brain)
        }
    }

    /// Collects a pipe's output on a GCD thread (never a cooperative-pool thread), so a
    /// grandchild that keeps the pipe open can't block anything we await. Keeps only the
    /// last `cap` bytes: the verdict needs just the last line.
    final class OutputCollector: @unchecked Sendable {
        static let cap = 64 * 1024
        private let lock = NSLock()
        private var data = Data()
        private var finished = false
        private var peak = 0
        init(_ handle: FileHandle) {
            DispatchQueue.global().async { [self] in
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    lock.lock()
                    data.append(chunk)
                    if data.count > Self.cap { data = Data(data.suffix(Self.cap)) }
                    peak = max(peak, data.count)
                    lock.unlock()
                }
                lock.lock(); finished = true; lock.unlock()
            }
        }
        var isFinished: Bool { lock.lock(); defer { lock.unlock() }; return finished }
        var snapshot: Data { lock.lock(); defer { lock.unlock() }; return data }
        /// Largest number of bytes held at once (after trimming).
        var peakStoredBytes: Int { lock.lock(); defer { lock.unlock() }; return peak }
    }

    /// Waits without being cut short by cancellation of the calling task.
    private static func uncancellableSleep(_ duration: Duration) async {
        await Task.detached { try? await Task.sleep(for: duration) }.value
    }

    /// SIGTERM, up to 2 s of grace, then SIGKILL. Never waits for the output reader.
    private static func terminate(_ process: Process) async {
        kill(-process.processIdentifier, SIGTERM)
        process.terminate()
        for _ in 0..<20 where process.isRunning { await uncancellableSleep(.milliseconds(100)) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    private func runCommand(_ command: String, projectPath: String) async -> GoalVerdict {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failed("the goal command is empty") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-lc", trimmed]
        process.currentDirectoryURL = URL(fileURLWithPath: projectPath, isDirectory: true)
        var environment = AgentLauncher.scrubbed(runner.baseEnvironment)
        if !runner.searchPath.isEmpty { environment["PATH"] = runner.searchPath }
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return .failed("couldn't start the goal command: \(error.localizedDescription)") }
        let collector = OutputCollector(output.fileHandleForReading)
        let deadline = ContinuousClock.now + commandTimeout
        while process.isRunning {
            if Task.isCancelled {
                await Self.terminate(process)
                return .failed("the goal check was cancelled")
            }
            if ContinuousClock.now >= deadline {
                await Self.terminate(process)
                // Never wait for the reader here: a grandchild may still hold the pipe.
                return .failed("`\(trimmed)` took longer than the time limit")
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        // The shell is gone; give the reader a moment to drain, then use what we have.
        let drainDeadline = ContinuousClock.now + .seconds(2)
        while !collector.isFinished && ContinuousClock.now < drainDeadline {
            if Task.isCancelled { return .failed("the goal check was cancelled") }
            try? await Task.sleep(for: .milliseconds(20))
        }
        let text = String(decoding: collector.snapshot, as: UTF8.self)
        let code = process.terminationStatus
        if code == 0 { return .met("`\(trimmed)` succeeded") }
        let last = AgentRunner.lastLine(text)
        return .notMet("`\(trimmed)` exited with \(code)" + (last.isEmpty ? "" : ": \(last)"))
    }

    private func judge(_ question: String, projectPath: String, brain: BrainAgent) async -> GoalVerdict {
        let request = AgentRunRequest(
            agent: brain,
            systemPrompt: "You check whether a goal is reached in a software project. You only read; you never change files. Answer with JSON only.",
            prompt: "Goal: \(question)\n\nLook at the repository in the current folder and decide whether the goal is reached right now. Reply with met (true or false) and a one-sentence reason.",
            schema: Self.judgeSchema, cwd: URL(fileURLWithPath: projectPath, isDirectory: true), readsRepository: true)
        switch await runner.run(request) {
        case .failure(let error):
            return .failed(error.message)
        case .success(let data):
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let met = object["met"] as? Bool else {
                return .failed("the answer was not in the expected format")
            }
            let reason = (object["reason"] as? String) ?? ""
            return met ? .met(reason) : .notMet(reason)
        }
    }
}
