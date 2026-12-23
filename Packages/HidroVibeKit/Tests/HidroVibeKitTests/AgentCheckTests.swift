import Foundation
import Testing
@testable import HidroVibeKit

@Suite("AgentCheck")
struct AgentCheckTests {
    // Outputs observed on 13 Oct 2026 (claude 2.1.296, codex-cli 0.155.1); emails and ids replaced.
    static let claudeSignedIn = """
    {
      "loggedIn": true,
      "authMethod": "claude.ai",
      "apiProvider": "firstParty",
      "email": "someone@example.com",
      "subscriptionType": "max"
    }
    """
    static let claudeSignedOut = #"{ "loggedIn": false, "authMethod": "none", "apiProvider": "firstParty" }"#
    static let claudeApiKey = #"{ "loggedIn": true, "authMethod": "api_key", "apiKeySource": "ANTHROPIC_API_KEY" }"#

    /// Copied from the vendors' pages on 13 Oct 2026 (code.claude.com/docs/en/setup, github.com/openai/codex).
    @Test func vendorCommandsAndGuides() {
        #expect(AgentCheck.installCommands[.claude] == "curl -fsSL https://claude.ai/install.sh | bash")
        #expect(AgentCheck.installCommands[.codex] == "brew install --cask codex")
        #expect(AgentCheck.alternativeInstallCommands[.codex] == "npm install -g @openai/codex")
        #expect(AgentCheck.guideURLs[.claude]?.absoluteString == "https://code.claude.com/docs/en/setup")
        #expect(AgentCheck.guideURLs[.codex]?.absoluteString == "https://github.com/openai/codex")
    }

    @Test func loginShellFollowsSHELLOnlyForZsh() {
        #expect(ShellEnvironment.loginShell(environment: ["SHELL": "/opt/homebrew/bin/zsh"]) == "/opt/homebrew/bin/zsh")
        #expect(ShellEnvironment.loginShell(environment: ["SHELL": "/bin/fish"]) == "/bin/zsh")
        #expect(ShellEnvironment.loginShell(environment: [:]) == "/bin/zsh")
    }

    @Test func fallbackPathAddsInstallFoldersWithoutAShell() {
        let path = ShellEnvironment.fallbackPath(environment: ["PATH": "/usr/bin:/bin", "HOME": "/Users/x"])
        #expect(path == "/usr/bin:/bin:/Users/x/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin")
        #expect(ShellEnvironment.fallbackPath(environment: ["HOME": "/h"]).hasPrefix("/h/.local/bin:"))
    }

    @Test func claudeOutputs() {
        #expect(AgentCheck.parse(.claude, CommandResult(exitCode: 0, output: Self.claudeSignedIn)) == .ready)
        #expect(AgentCheck.parse(.claude, CommandResult(exitCode: 1, output: Self.claudeSignedOut)) == .notSignedIn)
        #expect(AgentCheck.parse(.claude, CommandResult(exitCode: 0, output: Self.claudeApiKey)) == .apiKey)
        #expect(AgentCheck.parse(.claude, CommandResult(exitCode: 0, output: "Update available!\n" + Self.claudeSignedIn)) == .ready)
        #expect(AgentCheck.parse(.claude, CommandResult(exitCode: 2, output: "error: unknown command 'auth'")) == .couldNotCheck)
        #expect(AgentCheck.parse(.claude, CommandResult(exitCode: -1, output: Self.claudeSignedIn, timedOut: true)) == .couldNotCheck)
    }

    @Test func codexOutputs() {
        #expect(AgentCheck.parse(.codex, CommandResult(exitCode: 0, output: "Logged in using ChatGPT\n")) == .ready)
        #expect(AgentCheck.parse(.codex, CommandResult(exitCode: 0, output: "Logged in using an API key - ***\n")) == .apiKey)
        #expect(AgentCheck.parse(.codex, CommandResult(exitCode: 1, output: "Not logged in\n")) == .notSignedIn)
        #expect(AgentCheck.parse(.codex, CommandResult(exitCode: 2, output: "thread 'main' panicked")) == .couldNotCheck)
        #expect(AgentCheck.parse(.codex, CommandResult(exitCode: 1, output: "Logged in using ChatGPT")) == .couldNotCheck)
    }

    func fakeAgent(_ name: String, script: String) throws -> URL {
        let bin = try makeTempDir()
        let file = bin.appendingPathComponent(name)
        try "#!/bin/sh\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return bin
    }

    @Test func notOnThePathIsNotInstalled() throws {
        #expect(AgentCheck.check(.claude, searchPath: try makeTempDir().path, environment: [:]) == .notInstalled)
    }

    @Test func runsTheRealBinaryOnTheGivenPath() throws {
        let bin = try fakeAgent("claude", script: #"echo '{"loggedIn": true, "authMethod": "claude.ai"}'; exit 0"#)
        #expect(AgentCheck.check(.claude, searchPath: bin.path, environment: [:]) == .ready)
    }

    @Test func anAmbientApiKeyIsRemovedLikeForConsoles() throws {
        let bin = try fakeAgent("claude", script: """
        if [ -n "$ANTHROPIC_API_KEY" ]; then echo '{"loggedIn": true, "authMethod": "api_key"}'
        else echo '{"loggedIn": true, "authMethod": "claude.ai"}'; fi
        """)
        #expect(AgentCheck.check(.claude, searchPath: bin.path, environment: ["ANTHROPIC_API_KEY": "sk-ant-x"]) == .ready)
    }

    @Test func stderrIsReadToo() throws {
        let bin = try fakeAgent("codex", script: "echo 'Not logged in' >&2; exit 1")
        #expect(AgentCheck.check(.codex, searchPath: bin.path, environment: [:]) == .notSignedIn)
    }

    @Test func runProcessTimesOut() throws {
        let bin = try fakeAgent("claude", script: "/bin/sleep 5") // the environment is empty: no PATH for a bare `sleep`
        let started = Date()
        let result = AgentCheck.runProcess(bin.appendingPathComponent("claude").path, [], [:], 0.3)
        #expect(result.timedOut)
        #expect(Date().timeIntervalSince(started) < 2)
        #expect(AgentCheck.check(.claude, searchPath: bin.path, environment: [:], timeout: 0.3) == .couldNotCheck)
    }

    @Test func signInSpecRunsTheAgentsOwnLogin() throws {
        let bin = try fakeAgent("claude", script: "exit 0")
        let spec = try #require(AgentCheck.signInSpec(.claude, searchPath: bin.path,
                                                      environment: ["ANTHROPIC_API_KEY": "sk-x", "HOME": "/Users/me"]))
        #expect(spec.executable == bin.appendingPathComponent("claude").path)
        #expect(spec.arguments == ["auth", "login"])
        #expect(spec.environment["ANTHROPIC_API_KEY"] == nil)
        #expect(spec.environment["PATH"] == bin.path)
        #expect(spec.cwd == "/Users/me")
        #expect(AgentCheck.signInSpec(.zsh, searchPath: bin.path, environment: [:]) == nil)
        #expect(AgentCheck.signInSpec(.codex, searchPath: bin.path, environment: [:]) == nil)
    }

    @Test func rowCopyAndActions() {
        #expect(AgentCheckCopy.status(.claude, .ready) == "Signed in with your Claude account")
        #expect(AgentCheckCopy.status(.codex, .ready) == "Signed in with your ChatGPT account")
        #expect(AgentCheckCopy.status(.codex, .apiKey) == "Signed in with an API key. Hektro uses your ChatGPT subscription.")
        #expect(AgentCheckCopy.status(.claude, nil) == "Checking…")
        #expect(AgentCheckCopy.actions(.notInstalled) == [.copyInstall, .openGuide])
        #expect(AgentCheckCopy.actions(.notSignedIn) == [.signIn])
        #expect(AgentCheckCopy.actions(.apiKey) == [.signIn])
        #expect(AgentCheckCopy.actions(.couldNotCheck) == [.checkAgain])
        #expect(AgentCheckCopy.actions(.ready).isEmpty)
        #expect(AgentCheckCopy.actions(nil).isEmpty)
    }
}
