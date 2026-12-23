import Foundation

public enum LaunchIntent: Equatable, Sendable {
    /// New conversation. Claude gets `--session-id newSessionId`; Codex ignores it.
    case fresh(newSessionId: String?)
    case resume(sessionId: String)
    /// Claude only: continue a conversation that is live elsewhere in a copy.
    case fork(fromSessionId: String, newSessionId: String)
}

public enum LaunchError: Error, Equatable {
    case notFound(String)
}

public struct LaunchContext: Sendable {
    public var consoleId: UUID
    public var name: String
    public var cwd: String
    public var socketPath: String
    public var claudeSettingsPath: String
    public var baseEnvironment: [String: String]
    /// The resolved login-shell PATH (ShellEnvironment.searchPath); becomes the child's PATH.
    public var searchPath: String
    public var loginShell: String
    /// argv[0] for each agent; a bare name is looked up in `searchPath`.
    public var claudeBinary: String
    public var codexBinary: String
    /// The token of this console's Claude account; nil = Main. Never encoded or logged.
    public var claudeOAuthToken: String?
    /// The user's status-line command for this console's folder; nil = none.
    public var statusLineCommand: String?

    public init(consoleId: UUID, name: String, cwd: String, socketPath: String, claudeSettingsPath: String,
                baseEnvironment: [String: String], searchPath: String, loginShell: String = "/bin/zsh",
                claudeBinary: String = "claude", codexBinary: String = "codex", claudeOAuthToken: String? = nil,
                statusLineCommand: String? = nil) {
        self.consoleId = consoleId; self.name = name; self.cwd = cwd; self.socketPath = socketPath
        self.claudeSettingsPath = claudeSettingsPath; self.baseEnvironment = baseEnvironment
        self.searchPath = searchPath; self.loginShell = loginShell
        self.claudeBinary = claudeBinary; self.codexBinary = codexBinary
        self.claudeOAuthToken = claudeOAuthToken
        self.statusLineCommand = statusLineCommand
    }
}

/// Builds the exact command and environment for each console.
public enum AgentLauncher {
    /// Removed from every console environment. A leaked CHILD_SESSION hides sessions from
    /// `--resume`; an ambient API key silently replaces the subscription. Every other
    /// `CLAUDE_CODE_*` variable is removed as well (see `scrubbed(_:)`).
    public static let scrubbedVariables = [
        "CLAUDECODE", "CLAUDE_CODE_CHILD_SESSION", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_ENTRYPOINT",
        "CLAUDE_CODE_MESSAGING_SOCKET", "CLAUDE_CODE_MESSAGING_TOKEN", "ANTHROPIC_API_KEY",
    ]

    /// Prefix of the variables a Claude Code session exports to its children (~35 of them when the
    /// app is launched from inside one). `CLAUDE_CONFIG_DIR` does not match and is kept: it is how
    /// account profiles work.
    static let scrubbedPrefix = "CLAUDE_CODE_"

    /// Session-scoped variables a Claude Code session exports, removed only when the app was started
    /// from inside one (`CLAUDECODE` in the base environment). Without it they are the user's own
    /// settings (an `ANTHROPIC_BASE_URL` proxy, say) and are kept.
    static let claudeSessionVariables = [
        "CLAUDE_PID", "CLAUDE_EFFORT", "TRACEPARENT", "BAGGAGE",
        "ANTHROPIC_BASE_URL", "ANTHROPIC_AUTH_TOKEN", "DISABLE_AUTOUPDATER",
    ]
    static let claudeSessionPrefix = "CLAUDE_AGENT_SDK_"

    /// Set only on a Claude console whose account has a token.
    public static let oauthTokenVariable = "CLAUDE_CODE_OAUTH_TOKEN"
    /// Never set by Hektro: claude 2.1.300 forces Manual mode when it is set, ignoring --permission-mode and
    /// the user's defaultMode (proven 15 Oct 2026). Without it, claude still keeps CLAUDE_CODE_OAUTH_TOKEN out
    /// of the environment of the commands it runs (checked with `!env` the same day). An inherited value is
    /// removed by the CLAUDE_CODE_ prefix rule.
    static let subprocessScrubVariable = "CLAUDE_CODE_SUBPROCESS_ENV_SCRUB"

    /// What `hv-hook claude statusline` runs after reading the usage. Set only on a Claude
    /// console that gets Hektro's settings file; removed from every other console, even when inherited.
    public static let statusLineCommandVariable = "HIDROVIBE_STATUSLINE_COMMAND"

    /// Per-process Codex overrides. Never `notify=`: it would replace the user's array.
    /// `tui.notifications=true` (all types): the per-type names for approvals are not present in
    /// the installed 0.155.1 binary, so filtering by name could silence approval notifications.
    public static let codexConfigOverrides = [
        "-c", "check_for_update_on_startup=false",
        "-c", "tui.notifications=true",
        "-c", "tui.notification_method=\"osc9\"",
        "-c", "tui.notification_condition=\"always\"",
    ]

    public static func spec(agent: AgentKind, intent: LaunchIntent, permissionMode: PermissionMode?,
                            context: LaunchContext) throws -> LaunchSpec {
        let environment = environment(agent: agent, context: context)
        switch agent {
        case .zsh:
            return LaunchSpec(executable: context.loginShell, arguments: ["-l"], environment: environment, cwd: context.cwd)
        case .claude, .codex:
            let argv = agentArguments(agent: agent, intent: intent, permissionMode: permissionMode, context: context)
            guard let executable = resolve(argv[0], searchPath: context.searchPath) else {
                throw LaunchError.notFound(argv[0])
            }
            return LaunchSpec(executable: executable, arguments: Array(argv.dropFirst()),
                              environment: environment, cwd: context.cwd)
        }
    }

    public static func agentArguments(agent: AgentKind, intent: LaunchIntent, permissionMode: PermissionMode?,
                                      context: LaunchContext) -> [String] {
        switch agent {
        case .zsh:
            return []
        case .claude:
            var args = [context.claudeBinary]
            switch intent {
            case .fresh(let newSessionId):
                if let newSessionId { args += ["--session-id", newSessionId] }
            case .resume(let sessionId):
                args += ["--resume", sessionId]
            case .fork(let from, let newSessionId):
                args += ["--resume", from, "--fork-session", "--session-id", newSessionId]
            }
            args += ["-n", context.name]
            // The settings file is written only once this instance's relay owns the socket; without
            // the relay (empty socket path) it may not exist, and Claude would get a missing path.
            if !context.socketPath.isEmpty { args += ["--settings", context.claudeSettingsPath] }
            // nil leaves the mode to the user's settings; any explicit mode is passed, `default`
            // included (a downgraded bypass card, see `AutoApprove.effective`).
            if let permissionMode { args += ["--permission-mode", permissionMode.rawValue] }
            return args
        case .codex:
            var args = [context.codexBinary]
            if case .resume(let sessionId) = intent { args += ["resume", sessionId] }
            args += codexConfigOverrides
            if permissionMode == .bypassPermissions {
                args.append("--dangerously-bypass-approvals-and-sandbox")
            }
            return args
        }
    }

    /// First executable `name` in `searchPath`, the way zsh would find it: only a regular file
    /// (symlinks followed) that is executable counts, so a directory named `claude` is skipped. A
    /// name containing "/" is checked as given. Relative PATH entries are skipped: they would
    /// resolve against a different working directory at exec time.
    public static func resolve(_ name: String, searchPath: String) -> String? {
        if name.contains("/") { return isExecutableRegularFile(name) ? name : nil }
        for directory in searchPath.split(separator: ":") where directory.hasPrefix("/") || directory.hasPrefix("~") {
            let candidate = (String(directory) as NSString).expandingTildeInPath + "/" + name
            if isExecutableRegularFile(candidate) { return candidate }
        }
        return nil
    }

    /// `isExecutableFile` alone is true for directories (search permission), which zsh would skip.
    /// `fileExists` follows symlinks, so a broken link or a link to a directory is rejected too.
    static func isExecutableRegularFile(_ path: String) -> Bool {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        return fm.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
            && fm.isExecutableFile(atPath: path)
    }

    /// `environment` without the explicit `scrubbedVariables` and without any `CLAUDE_CODE_*` name.
    /// When `CLAUDECODE` is present, also without Claude's session-scoped variables: `GIT_EDITOR` only
    /// when it is exactly `true` (it would make `git commit` abort), `AI_AGENT` only when it starts with
    /// `claude-code`, `claudeSessionVariables` and every `CLAUDE_AGENT_SDK_*` name.
    static func scrubbed(_ environment: [String: String]) -> [String: String] {
        var env = environment
        if environment["CLAUDECODE"] != nil {
            if env["GIT_EDITOR"] == "true" { env.removeValue(forKey: "GIT_EDITOR") }
            if env["AI_AGENT"]?.hasPrefix("claude-code") == true { env.removeValue(forKey: "AI_AGENT") }
            for key in claudeSessionVariables { env.removeValue(forKey: key) }
            for key in env.keys where key.hasPrefix(claudeSessionPrefix) { env.removeValue(forKey: key) }
        }
        for key in scrubbedVariables { env.removeValue(forKey: key) }
        for key in env.keys where key.hasPrefix(scrubbedPrefix) { env.removeValue(forKey: key) }
        return env
    }

    static func environment(agent: AgentKind, context: LaunchContext) -> [String: String] {
        var env = scrubbed(context.baseEnvironment)
        if !context.searchPath.isEmpty { env["PATH"] = context.searchPath }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        env["HIDROVIBE_CONSOLE_ID"] = context.consoleId.uuidString
        // No relay in this instance (empty path): no socket at all, not even one inherited from the
        // environment Hektro was started in. hv-hook then exits 0 silently.
        if context.socketPath.isEmpty {
            env.removeValue(forKey: "HIDROVIBE_SOCKET")
        } else {
            env["HIDROVIBE_SOCKET"] = context.socketPath
        }
        env.removeValue(forKey: statusLineCommandVariable)
        if agent == .claude, !context.socketPath.isEmpty, let command = context.statusLineCommand, !command.isEmpty {
            env[statusLineCommandVariable] = command
        }
        // After the scrub, whose CLAUDE_CODE_ prefix rule removed any inherited token: a Main, Codex or
        // Terminal console never runs on a token.
        if agent == .claude, let token = context.claudeOAuthToken, !token.isEmpty {
            env[oauthTokenVariable] = token
        }
        return env
    }

    /// POSIX single-quote escaping (used for the hook command in the Claude settings file).
    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
