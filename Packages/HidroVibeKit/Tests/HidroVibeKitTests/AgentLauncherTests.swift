import Foundation
import Testing
@testable import HidroVibeKit

@Suite("AgentLauncher", .serialized)
struct AgentLauncherTests {
    let consoleId = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
    let settings = "/Users/me/Library/Application Support/HidroVibe/hv-claude-settings.json"

    func context(cwd: String = "/Users/me/myproject", searchPath: String = "/usr/bin:/bin",
                 env: [String: String] = ["PATH": "/usr/bin:/bin", "HOME": "/Users/me"]) -> LaunchContext {
        LaunchContext(consoleId: consoleId, name: "Mila", cwd: cwd,
                      socketPath: "/Users/me/Library/Application Support/HidroVibe/run/hv.sock",
                      claudeSettingsPath: settings, baseEnvironment: env, searchPath: searchPath)
    }

    @Test func claudeGetsTheOwnersStatusLineCommand() {
        var ctx = context()
        ctx.statusLineCommand = "bash -c 'claude-hud'"
        let env = AgentLauncher.environment(agent: .claude, context: ctx)
        #expect(env[AgentLauncher.statusLineCommandVariable] == "bash -c 'claude-hud'")
        ctx.statusLineCommand = ""
        #expect(AgentLauncher.environment(agent: .claude, context: ctx)[AgentLauncher.statusLineCommandVariable] == nil)
    }

    @Test func statusLineCommandIsScrubbedEverywhereElse() {
        var ctx = context(env: ["PATH": "/usr/bin:/bin", "HOME": "/Users/me", "HIDROVIBE_STATUSLINE_COMMAND": "inherited"])
        ctx.statusLineCommand = "mine"
        #expect(AgentLauncher.environment(agent: .codex, context: ctx)["HIDROVIBE_STATUSLINE_COMMAND"] == nil)
        #expect(AgentLauncher.environment(agent: .zsh, context: ctx)["HIDROVIBE_STATUSLINE_COMMAND"] == nil)
        ctx.socketPath = "" // no relay: Claude gets no --settings, so its own status line runs directly
        #expect(AgentLauncher.environment(agent: .claude, context: ctx)["HIDROVIBE_STATUSLINE_COMMAND"] == nil)
        ctx.socketPath = "/tmp/hv.sock"
        ctx.statusLineCommand = nil
        #expect(AgentLauncher.environment(agent: .claude, context: ctx)["HIDROVIBE_STATUSLINE_COMMAND"] == nil)
    }

    /// A directory with executable stand-ins named like the agents.
    func fakeBin(_ names: [String] = ["claude", "codex"]) throws -> URL {
        let bin = try makeTempDir()
        for name in names {
            let file = bin.appendingPathComponent(name)
            try "#!/bin/sh\nfor a in \"$@\"; do printf '[%s]\\n' \"$a\"; done\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        return bin
    }

    static let codexOverrides = [
        "-c", "check_for_update_on_startup=false",
        "-c", "tui.notifications=true",
        "-c", "tui.notification_method=\"osc9\"",
        "-c", "tui.notification_condition=\"always\"",
    ]

    @Test func claudeFreshLaunch() {
        let args = AgentLauncher.agentArguments(agent: .claude, intent: .fresh(newSessionId: "S1"), permissionMode: nil, context: context())
        #expect(args == ["claude", "--session-id", "S1", "-n", "Mila", "--settings", settings])
    }

    @Test func claudeResumeRepassesSettingsAndPermissionMode() {
        let args = AgentLauncher.agentArguments(agent: .claude, intent: .resume(sessionId: "S1"),
                                                permissionMode: .bypassPermissions, context: context())
        #expect(args == ["claude", "--resume", "S1", "-n", "Mila", "--settings", settings,
                         "--permission-mode", "bypassPermissions"])
    }

    /// Residual (d): nil (the "Default" menu item) leaves the mode to the user's own settings; an
    /// explicit `.default` (a downgraded bypass card) is passed, so the user's defaultMode cannot
    /// bring bypass back.
    @Test func claudeExplicitDefaultPermissionModeIsPassed() {
        let args = AgentLauncher.agentArguments(agent: .claude, intent: .fresh(newSessionId: "S1"), permissionMode: .default, context: context())
        #expect(args == ["claude", "--session-id", "S1", "-n", "Mila", "--settings", settings, "--permission-mode", "default"])
    }

    @Test func codexExplicitDefaultHasNoYoloAndNoModeFlag() {
        let args = AgentLauncher.agentArguments(agent: .codex, intent: .fresh(newSessionId: nil), permissionMode: .default, context: context())
        #expect(args == ["codex"] + Self.codexOverrides)
    }

    /// Residual (c): without a running relay the settings file was never written: no `--settings`.
    @Test func claudeWithoutTheRelayGetsNoSettingsFlag() {
        var ctx = context()
        ctx.socketPath = ""
        let args = AgentLauncher.agentArguments(agent: .claude, intent: .fresh(newSessionId: "S1"), permissionMode: nil, context: ctx)
        #expect(args == ["claude", "--session-id", "S1", "-n", "Mila"])
        let resumed = AgentLauncher.agentArguments(agent: .claude, intent: .resume(sessionId: "S1"), permissionMode: .plan, context: ctx)
        #expect(resumed == ["claude", "--resume", "S1", "-n", "Mila", "--permission-mode", "plan"])
    }

    @Test func claudeWithTheRelayGetsTheSettingsFlag() {
        let args = AgentLauncher.agentArguments(agent: .claude, intent: .fresh(newSessionId: "S1"), permissionMode: nil, context: context())
        #expect(args.contains("--settings"))
        #expect(args[args.firstIndex(of: "--settings")! + 1] == settings)
    }

    @Test func claudeForkKeepsOriginalUntouched() {
        let args = AgentLauncher.agentArguments(agent: .claude, intent: .fork(fromSessionId: "OLD", newSessionId: "NEW"),
                                                permissionMode: nil, context: context())
        #expect(args == ["claude", "--resume", "OLD", "--fork-session", "--session-id", "NEW", "-n", "Mila", "--settings", settings])
    }

    @Test func codexFreshHasEveryOverrideAndNeverNotify() {
        let args = AgentLauncher.agentArguments(agent: .codex, intent: .fresh(newSessionId: nil), permissionMode: nil, context: context())
        #expect(args == ["codex"] + Self.codexOverrides)
        #expect(!args.joined(separator: " ").contains("notify="))
    }

    @Test func codexResumeAndYolo() {
        let args = AgentLauncher.agentArguments(agent: .codex, intent: .resume(sessionId: "T1"),
                                                permissionMode: .bypassPermissions, context: context())
        #expect(args == ["codex", "resume", "T1"] + Self.codexOverrides + ["--dangerously-bypass-approvals-and-sandbox"])
    }

    @Test func zshIsAPlainLoginShell() throws {
        let spec = try AgentLauncher.spec(agent: .zsh, intent: .fresh(newSessionId: nil), permissionMode: nil, context: context())
        #expect(spec.executable == "/bin/zsh")
        #expect(spec.arguments == ["-l"])
        #expect(spec.cwd == "/Users/me/myproject")
    }

    @Test func agentsAreExecutedDirectlyFromTheResolvedPath() throws {
        let bin = try fakeBin()
        let ctx = context(searchPath: "/nonexistent:\(bin.path):/usr/bin")
        let spec = try AgentLauncher.spec(agent: .claude, intent: .fresh(newSessionId: "S1"), permissionMode: nil, context: ctx)
        #expect(spec.executable == bin.appendingPathComponent("claude").path)
        #expect(spec.arguments == ["--session-id", "S1", "-n", "Mila", "--settings", settings])
        #expect(spec.environment["PATH"] == "/nonexistent:\(bin.path):/usr/bin")
    }

    @Test func missingBinaryIsReportedBeforeSpawning() {
        #expect(throws: LaunchError.notFound("claude")) {
            try AgentLauncher.spec(agent: .claude, intent: .fresh(newSessionId: "S1"), permissionMode: nil,
                                   context: context(searchPath: "/nonexistent"))
        }
    }

    @Test func absoluteBinaryOverrideIsUsedAsIs() throws {
        let bin = try fakeBin(["stand-in"])
        var ctx = context(searchPath: "/nonexistent")
        ctx.claudeBinary = bin.appendingPathComponent("stand-in").path
        let spec = try AgentLauncher.spec(agent: .claude, intent: .fresh(newSessionId: "S1"), permissionMode: nil, context: ctx)
        #expect(spec.executable == ctx.claudeBinary)
    }

    @Test func environmentIsScrubbedAndTagged() throws {
        let scrubbed = ["CLAUDECODE", "CLAUDE_CODE_CHILD_SESSION", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_ENTRYPOINT",
                        "CLAUDE_CODE_MESSAGING_SOCKET", "CLAUDE_CODE_MESSAGING_TOKEN", "ANTHROPIC_API_KEY"]
        var env = Dictionary(uniqueKeysWithValues: scrubbed.map { ($0, "leak") })
        env["HOME"] = "/Users/me"
        env["TERM"] = "dumb"
        let spec = try AgentLauncher.spec(agent: .zsh, intent: .fresh(newSessionId: nil), permissionMode: nil,
                                          context: context(searchPath: "/opt/homebrew/bin:/usr/bin", env: env))
        for key in scrubbed { #expect(spec.environment[key] == nil, "\(key) must be removed") }
        #expect(spec.environment["TERM"] == "xterm-256color")
        #expect(spec.environment["COLORTERM"] == "truecolor")
        #expect(spec.environment["HIDROVIBE_CONSOLE_ID"] == consoleId.uuidString)
        #expect(spec.environment["HIDROVIBE_SOCKET"] == "/Users/me/Library/Application Support/HidroVibe/run/hv.sock")
        #expect(spec.environment["HOME"] == "/Users/me")
        #expect(spec.environment["LANG"] == "en_US.UTF-8")
        #expect(spec.environment["PATH"] == "/opt/homebrew/bin:/usr/bin")
    }

    // A dev launch from inside a Claude session hands ~35 CLAUDE_CODE_* variables to every console.
    // CLAUDE_CONFIG_DIR is not one of them: it is how account profiles work later.
    @Test func everyClaudeCodeVariableIsScrubbed() throws {
        let env = ["CLAUDE_CODE_EFFORT_LEVEL": "x", "CLAUDE_CODE_FOO": "y", "CLAUDE_CONFIG_DIR": "/keep", "HOME": "/Users/me"]
        let spec = try AgentLauncher.spec(agent: .zsh, intent: .fresh(newSessionId: nil), permissionMode: nil,
                                          context: context(env: env))
        #expect(spec.environment["CLAUDE_CODE_EFFORT_LEVEL"] == nil)
        #expect(spec.environment["CLAUDE_CODE_FOO"] == nil)
        #expect(spec.environment["CLAUDE_CONFIG_DIR"] == "/keep")
        #expect(spec.environment["HOME"] == "/Users/me")
    }

    // process/F1: started from inside a Claude Code session (CLAUDECODE set), Claude's own session-scoped
    // variables must not reach the consoles. GIT_EDITOR=true would make `git commit` abort silently.
    @Test func claudeSessionVariablesAreScrubbedWhenStartedFromClaudeCode() throws {
        let env = ["CLAUDECODE": "1", "GIT_EDITOR": "true", "AI_AGENT": "claude-code_2-1-295_agent", "CLAUDE_PID": "4242",
                   "CLAUDE_EFFORT": "high", "TRACEPARENT": "00-abc-def-01", "BAGGAGE": "k=v",
                   "CLAUDE_AGENT_SDK_VERSION": "0.2.1", "CLAUDE_AGENT_SDK_FOO": "x",
                   "ANTHROPIC_BASE_URL": "https://proxy.example", "ANTHROPIC_AUTH_TOKEN": "t", "DISABLE_AUTOUPDATER": "1",
                   "CLAUDE_CONFIG_DIR": "/keep", "HOME": "/Users/me"]
        let spec = try AgentLauncher.spec(agent: .zsh, intent: .fresh(newSessionId: nil), permissionMode: nil,
                                          context: context(env: env))
        for key in ["CLAUDECODE", "GIT_EDITOR", "AI_AGENT", "CLAUDE_PID", "CLAUDE_EFFORT", "TRACEPARENT", "BAGGAGE",
                    "CLAUDE_AGENT_SDK_VERSION", "CLAUDE_AGENT_SDK_FOO", "ANTHROPIC_BASE_URL", "ANTHROPIC_AUTH_TOKEN",
                    "DISABLE_AUTOUPDATER"] {
            #expect(spec.environment[key] == nil, "\(key) must be removed")
        }
        #expect(spec.environment["CLAUDE_CONFIG_DIR"] == "/keep")
        #expect(spec.environment["HOME"] == "/Users/me")
    }

    // Only Claude's own values go: a user's GIT_EDITOR and a non-Claude AI_AGENT survive even inside a session.
    @Test func userValuesSurviveTheClaudeSessionScrub() throws {
        let env = ["CLAUDECODE": "1", "GIT_EDITOR": "nvim", "AI_AGENT": "my-agent", "HOME": "/Users/me"]
        let spec = try AgentLauncher.spec(agent: .zsh, intent: .fresh(newSessionId: nil), permissionMode: nil,
                                          context: context(env: env))
        #expect(spec.environment["GIT_EDITOR"] == "nvim")
        #expect(spec.environment["AI_AGENT"] == "my-agent")
    }

    // Negative control: without CLAUDECODE nothing new is removed (a user's own ANTHROPIC_BASE_URL proxy survives).
    @Test func withoutClaudeCodeTheSessionVariablesAreKept() throws {
        let env = ["GIT_EDITOR": "true", "AI_AGENT": "claude-code_x", "CLAUDE_PID": "4242", "CLAUDE_EFFORT": "high",
                   "TRACEPARENT": "t", "BAGGAGE": "b", "CLAUDE_AGENT_SDK_VERSION": "v",
                   "ANTHROPIC_BASE_URL": "https://proxy.example", "ANTHROPIC_AUTH_TOKEN": "t", "DISABLE_AUTOUPDATER": "1",
                   "HOME": "/Users/me"]
        let spec = try AgentLauncher.spec(agent: .zsh, intent: .fresh(newSessionId: nil), permissionMode: nil,
                                          context: context(env: env))
        for (key, value) in env { #expect(spec.environment[key] == value, "\(key) must be kept") }
    }

    @Test func shellQuoteHandlesSingleQuotes() {
        #expect(AgentLauncher.shellQuote("a'b") == "'a'\\''b'")
    }

    // exec the real spec through a PTY and read back the argv the agent got.
    @Test func launchArgvSurvivesHostilePaths() async throws {
        let bin = try fakeBin()
        let cwd = try makeTempDir("My Projects ză's app")
        let hostileSettings = cwd.appendingPathComponent("Application Support/hv \"settings\".json").path
        let ctx = LaunchContext(consoleId: consoleId, name: "Mila 2", cwd: cwd.path, socketPath: "/tmp/s",
                                claudeSettingsPath: hostileSettings, baseEnvironment: [:], searchPath: "\(bin.path):/usr/bin:/bin")
        let spec = try AgentLauncher.spec(agent: .claude, intent: .fresh(newSessionId: "S1"), permissionMode: nil, context: ctx)
        let out = OutputCollector(), exit = ExitWaiter()
        _ = try PTYProcess.spawn(spec, size: PTYSize(cols: 250, rows: 24), onOutput: out.append, onExit: exit.fire)
        #expect(try await exit.wait(timeout: 5) == 0)
        let lines = out.string.split(whereSeparator: \.isNewline).map(String.init).filter { $0.hasPrefix("[") }
        #expect(lines == ["[--session-id]", "[S1]", "[-n]", "[Mila 2]", "[--settings]", "[\(hostileSettings)]"])
    }

    @Test func parsesTheMarkedPathOutOfNoisyShellOutput() {
        let noisy = "Welcome back!\n__HV_PATH__/a b:/c__HV_END__\nbye"
        #expect(ShellEnvironment.parseMarkedPath(noisy) == "/a b:/c")
        #expect(ShellEnvironment.parseMarkedPath("no markers here") == nil)
    }

    @Test func loginPathReadsZshrc() throws {
        let home = try makeTempDir()
        let bin = try fakeBin()
        try "export PATH=\"\(bin.path):$PATH\"\necho noisy-rc-output\n".write(
            to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        let path = try #require(ShellEnvironment.loginPath(environment: ["HOME": home.path, "ZDOTDIR": home.path,
                                                                         "PATH": "/usr/bin:/bin"]))
        #expect(path.split(separator: ":").contains(Substring(bin.path)))
    }

    // A .zshrc that starts a background job leaves the job holding the shell's stdout, so EOF never
    // comes. The PATH is already printed by then and must still be returned, quickly.
    @Test func loginPathIgnoresBackgroundJobsHoldingStdout() throws {
        let home = try makeTempDir()
        let bin = try fakeBin()
        let pidFile = home.appendingPathComponent("bgpid")
        try "export PATH=\"\(bin.path):$PATH\"\nsleep 30 &\necho $! > \"\(pidFile.path)\"\n".write(
            to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        defer {
            if let text = try? String(contentsOf: pidFile, encoding: .utf8),
               let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 {
                kill(pid, SIGKILL)
            }
        }
        let started = Date()
        let path = try #require(ShellEnvironment.loginPath(environment: ["HOME": home.path, "ZDOTDIR": home.path,
                                                                         "PATH": "/usr/bin:/bin"]))
        #expect(Date().timeIntervalSince(started) < 2, "must not wait for the background job's EOF")
        #expect(path.split(separator: ":").contains(Substring(bin.path)))
    }

    @Test func loginPathDoesNotPassClaudeCodeVariablesToTheShell() throws {
        let home = try makeTempDir()
        let seen = home.appendingPathComponent("seen")
        try "echo \"${CLAUDE_CODE_FOO:-unset}\" > \"\(seen.path)\"\n".write(
            to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        _ = ShellEnvironment.loginPath(environment: ["HOME": home.path, "ZDOTDIR": home.path, "PATH": "/usr/bin:/bin",
                                                     "CLAUDE_CODE_FOO": "leak", "ANTHROPIC_API_KEY": "leak"])
        let text = try String(contentsOf: seen, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(text == "unset")
    }

    // `resolve` must pick what zsh would run: a regular, executable file, found through absolute entries.
    @Test func resolveSkipsDirectoriesNamedLikeTheAgent() throws {
        let root = try makeTempDir()
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("dirfirst/claude"), withIntermediateDirectories: true)
        let real = try fakeBin()
        let found = AgentLauncher.resolve("claude", searchPath: "\(root.path)/dirfirst:\(real.path)")
        #expect(found == real.appendingPathComponent("claude").path)
    }

    @Test func resolveSkipsSymlinksToDirectories() throws {
        let root = try makeTempDir()
        let fm = FileManager.default
        let target = root.appendingPathComponent("some-directory")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let linkDir = root.appendingPathComponent("linkdir")
        try fm.createDirectory(at: linkDir, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: linkDir.appendingPathComponent("claude"), withDestinationURL: target)
        let real = try fakeBin()
        #expect(AgentLauncher.resolve("claude", searchPath: "\(linkDir.path):\(real.path)") == real.appendingPathComponent("claude").path)
    }

    @Test func resolveFollowsSymlinksToExecutableFiles() throws {
        let root = try makeTempDir()
        let fm = FileManager.default
        let real = try fakeBin()
        let linkDir = root.appendingPathComponent("linkdir")
        try fm.createDirectory(at: linkDir, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: linkDir.appendingPathComponent("claude"),
                                  withDestinationURL: real.appendingPathComponent("claude"))
        #expect(AgentLauncher.resolve("claude", searchPath: linkDir.path) == linkDir.appendingPathComponent("claude").path)
    }

    @Test func resolveSkipsFilesThatAreNotExecutable() throws {
        let root = try makeTempDir()
        let fm = FileManager.default
        let noexec = root.appendingPathComponent("noexec")
        try fm.createDirectory(at: noexec, withIntermediateDirectories: true)
        let file = noexec.appendingPathComponent("claude")
        try "#!/bin/sh\n".write(to: file, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        let real = try fakeBin()
        #expect(AgentLauncher.resolve("claude", searchPath: "\(noexec.path):\(real.path)") == real.appendingPathComponent("claude").path)
    }

    @Test func resolveSkipsBrokenSymlinks() throws {
        let root = try makeTempDir()
        let fm = FileManager.default
        let broken = root.appendingPathComponent("broken")
        try fm.createDirectory(at: broken, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: broken.appendingPathComponent("claude").path, withDestinationPath: "/nonexistent/claude")
        let real = try fakeBin()
        #expect(AgentLauncher.resolve("claude", searchPath: "\(broken.path):\(real.path)") == real.appendingPathComponent("claude").path)
        #expect(AgentLauncher.resolve("claude", searchPath: broken.path) == nil)
    }

    @Test func resolveSkipsRelativeSearchPathEntries() throws {
        // A relative entry would resolve against whatever the cwd is at exec time. This one climbs to
        // the filesystem root and back down, so it DOES hold an executable `claude` from any cwd.
        let relativeBin = try fakeBin()
        let relative = String(repeating: "../", count: 64) + relativeBin.path.dropFirst()
        #expect(FileManager.default.isExecutableFile(atPath: relative + "/claude"), "test setup: the relative entry must be valid")
        let real = try fakeBin()
        #expect(AgentLauncher.resolve("claude", searchPath: "\(relative):\(real.path)") == real.appendingPathComponent("claude").path)
        #expect(AgentLauncher.resolve("claude", searchPath: relative) == nil)
        #expect(AgentLauncher.resolve("claude", searchPath: ".:\(real.path)") == real.appendingPathComponent("claude").path)
    }

    @Test func absoluteBinaryOverrideMustBeARegularExecutableFile() throws {
        let directory = try makeTempDir()
        var ctx = context(searchPath: "/nonexistent")
        ctx.claudeBinary = directory.path
        #expect(throws: LaunchError.notFound(directory.path)) {
            try AgentLauncher.spec(agent: .claude, intent: .fresh(newSessionId: "S1"), permissionMode: nil, context: ctx)
        }
    }

    @Test func searchPathFallsBackWhenTheShellFails() {
        let path = ShellEnvironment.searchPath(environment: ["PATH": "/custom", "SHELL": "/nonexistent/zsh"],
                                               shell: "/nonexistent/zsh")
        #expect(path.hasPrefix("/custom:"))
        #expect(path.contains("/opt/homebrew/bin"))
        #expect(path.contains("/.local/bin"))
    }

    // S3: an instance without a running relay hands its consoles no socket, not even one inherited from
    // the environment it was started in, so hv-hook exits silently instead of reaching another Hektro.
    @Test func consolesOfAnInstanceWithoutARelayGetNoSocket() throws {
        var ctx = context(env: ["HOME": "/Users/me", "HIDROVIBE_SOCKET": "/other/run/hv.sock"])
        ctx.socketPath = ""
        let spec = try AgentLauncher.spec(agent: .zsh, intent: .fresh(newSessionId: nil), permissionMode: nil, context: ctx)
        #expect(spec.environment["HIDROVIBE_SOCKET"] == nil)
        #expect(spec.environment["HIDROVIBE_CONSOLE_ID"] == consoleId.uuidString)
    }
}
