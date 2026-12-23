import Darwin
import Foundation

public enum AgentReadiness: Equatable, Sendable {
    case ready, notInstalled, notSignedIn, apiKey, couldNotCheck
}

public struct CommandResult: Equatable, Sendable {
    public var exitCode: Int32
    public var output: String
    public var timedOut: Bool

    public init(exitCode: Int32, output: String, timedOut: Bool = false) {
        self.exitCode = exitCode; self.output = output; self.timedOut = timedOut
    }
}

/// "Check your agents". Hektro uses subscriptions only, never API keys.
public enum AgentCheck {
    public typealias Runner = @Sendable (_ executable: String, _ arguments: [String],
                                         _ environment: [String: String], _ timeout: TimeInterval) -> CommandResult

    public static func statusArguments(for agent: AgentKind) -> [String] {
        switch agent {
        case .claude: ["auth", "status", "--json"]
        case .codex: ["login", "status"]
        case .zsh: []
        }
    }

    public static func signInArguments(for agent: AgentKind) -> [String] {
        switch agent {
        case .claude: ["auth", "login"]
        case .codex: ["login"]
        case .zsh: []
        }
    }

    /// Shown and copied, never run by Hektro.
    public static let installCommands: [AgentKind: String] = [
        .claude: "curl -fsSL https://claude.ai/install.sh | bash",
        .codex: "brew install --cask codex",
    ]
    public static let alternativeInstallCommands: [AgentKind: String] = [.codex: "npm install -g @openai/codex"]
    public static let guideURLs: [AgentKind: URL] = [
        .claude: URL(string: "https://code.claude.com/docs/en/setup")!,
        .codex: URL(string: "https://github.com/openai/codex")!,
    ]

    /// Resolves the agent on `searchPath` and asks it, with the environment consoles get. Blocking.
    public static func check(_ agent: AgentKind, searchPath: String, environment: [String: String],
                             timeout: TimeInterval = 10, run: Runner = AgentCheck.runProcess) -> AgentReadiness {
        guard agent != .zsh else { return .ready }
        guard let executable = AgentLauncher.resolve(agent.rawValue, searchPath: searchPath) else { return .notInstalled }
        var env = AgentLauncher.scrubbed(environment)
        env["PATH"] = searchPath
        return parse(agent, run(executable, statusArguments(for: agent), env, timeout))
    }

    /// Anything unknown is "Couldn't check", never ready: the vendors can change these texts.
    public static func parse(_ agent: AgentKind, _ result: CommandResult) -> AgentReadiness {
        guard !result.timedOut else { return .couldNotCheck }
        switch agent {
        case .claude: return parseClaude(result)
        case .codex: return parseCodex(result)
        case .zsh: return .ready
        }
    }

    static func parseClaude(_ result: CommandResult) -> AgentReadiness {
        let text = result.output
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [String: Any],
              let loggedIn = object["loggedIn"] as? Bool else { return .couldNotCheck }
        guard loggedIn else { return .notSignedIn }
        return object["authMethod"] as? String == "claude.ai" ? .ready : .apiKey
    }

    static func parseCodex(_ result: CommandResult) -> AgentReadiness {
        let text = result.output
        if result.exitCode == 0 && text.contains("Logged in using ChatGPT") { return .ready }
        if result.exitCode == 0 && text.contains("Logged in using an API key") { return .apiKey }
        if result.exitCode != 0 && text.contains("Not logged in") { return .notSignedIn }
        return .couldNotCheck
    }

    /// The agent's own sign-in, in a real terminal. Nil when not installed.
    public static func signInSpec(_ agent: AgentKind, searchPath: String, environment: [String: String],
                                  arguments: [String]? = nil) -> LaunchSpec? {
        guard agent != .zsh, let executable = AgentLauncher.resolve(agent.rawValue, searchPath: searchPath) else { return nil }
        var env = AgentLauncher.scrubbed(environment)
        env["PATH"] = searchPath
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        return LaunchSpec(executable: executable, arguments: arguments ?? signInArguments(for: agent), environment: env,
                          cwd: environment["HOME"] ?? NSHomeDirectory())
    }

    /// Runs a short command, stdout and stderr together, and gives up after `timeout`. Reads until
    /// EOF rather than waiting for exit only, so a full pipe can never block the child; a grandchild
    /// that keeps the pipe open costs the timeout, not a hang.
    public static let runProcess: Runner = { executable, arguments, environment, timeout in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return CommandResult(exitCode: -1, output: "") }
        try? pipe.fileHandleForWriting.close() // EOF arrives once the child's copies are closed
        let reader = pipe.fileHandleForReading
        let descriptor = reader.fileDescriptor
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        var reachedEnd = false
        while !reachedEnd {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 { break }
            var pollDescriptor = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pollDescriptor, 1, Int32(min(remaining * 1000, 250).rounded(.up)))
            if ready < 0 { if errno == EINTR { continue }; break }
            if ready == 0 { continue }
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0 { if errno == EINTR || errno == EAGAIN { continue }; break }
            if count == 0 { reachedEnd = true } else { data.append(contentsOf: buffer[0..<count]) }
        }
        // EOF comes when the output closes; the agent may need a moment more to exit.
        while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline { usleep(20_000) }
        let timedOut = process.isRunning
        if timedOut { process.terminate() }
        try? reader.close()
        return CommandResult(exitCode: timedOut ? -1 : process.terminationStatus,
                             output: String(decoding: data, as: UTF8.self), timedOut: timedOut)
    }
}

public enum AgentAction: String, CaseIterable, Sendable {
    case copyInstall, openGuide, signIn, checkAgain

    public var title: String {
        switch self {
        case .copyInstall: "Copy install command"
        case .openGuide: "Open guide"
        case .signIn: "Sign in"
        case .checkAgain: "Check again"
        }
    }
}

/// Row text and buttons of "Check your agents". `nil` readiness = still checking.
public enum AgentCheckCopy {
    public static func status(_ agent: AgentKind, _ readiness: AgentReadiness?) -> String {
        let account = agent == .codex ? "ChatGPT" : "Claude"
        switch readiness {
        case nil: return "Checking…"
        case .ready: return "Signed in with your \(account) account"
        case .notInstalled: return "Not installed"
        case .notSignedIn: return "Installed, not signed in"
        case .apiKey: return "Signed in with an API key. Hektro uses your \(account) subscription."
        case .couldNotCheck: return "Couldn't check"
        }
    }

    public static func actions(_ readiness: AgentReadiness?) -> [AgentAction] {
        switch readiness {
        case .notInstalled: [.copyInstall, .openGuide]
        case .notSignedIn, .apiKey: [.signIn]
        case .couldNotCheck: [.checkAgain]
        case .ready, nil: []
        }
    }
}
