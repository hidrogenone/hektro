import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Claude token in the launch environment", .serialized)
struct ClaudeTokenLaunchTests {
    static let token = "sk-ant-oat01-TESTTOKENTESTTOKENTESTTOKEN"

    func context(token: String?, env: [String: String] = ["PATH": "/usr/bin:/bin", "HOME": "/Users/me"]) -> LaunchContext {
        LaunchContext(consoleId: UUID(), name: "Mila", cwd: "/Users/me/myproject", socketPath: "/tmp/hv.sock",
                      claudeSettingsPath: "/tmp/hv-claude-settings.json", baseEnvironment: env,
                      searchPath: "/usr/bin:/bin", claudeOAuthToken: token)
    }

    func spec(_ agent: AgentKind, _ context: LaunchContext) throws -> LaunchSpec {
        let bin = try makeTempDir()
        for name in ["claude", "codex"] {
            let file = bin.appendingPathComponent(name)
            try "#!/bin/sh\nexit 0\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        var ctx = context
        ctx.searchPath = bin.path
        return try AgentLauncher.spec(agent: agent, intent: .fresh(newSessionId: "S1"), permissionMode: nil, context: ctx)
    }

    // The scrub flag forces claude into Manual mode (15 Oct 2026): a token console must never carry it.
    @Test func aClaudeConsoleWithATokenGetsItWithoutTheScrub() throws {
        let env = try spec(.claude, context(token: Self.token)).environment
        #expect(env["CLAUDE_CODE_OAUTH_TOKEN"] == Self.token)
        #expect(env["CLAUDE_CODE_SUBPROCESS_ENV_SCRUB"] == nil)
        #expect(env["HIDROVIBE_SOCKET"] == "/tmp/hv.sock")
    }

    @Test func mainCodexAndTerminalNeverGetOne() throws {
        let main = try spec(.claude, context(token: nil)).environment
        #expect(main["CLAUDE_CODE_OAUTH_TOKEN"] == nil && main["CLAUDE_CODE_SUBPROCESS_ENV_SCRUB"] == nil)
        for agent in [AgentKind.codex, .zsh] {
            let env = try spec(agent, context(token: Self.token)).environment
            #expect(env["CLAUDE_CODE_OAUTH_TOKEN"] == nil, "\(agent)")
            #expect(env["CLAUDE_CODE_SUBPROCESS_ENV_SCRUB"] == nil, "\(agent)")
        }
    }

    // Hektro started from a shell that exports a token.
    @Test func anInheritedTokenIsRemovedAndTheAccountsTokenWins() throws {
        let inherited = ["PATH": "/usr/bin:/bin", "HOME": "/Users/me", "CLAUDE_CODE_OAUTH_TOKEN": "sk-ant-oat01-INHERITED",
                         "CLAUDE_CODE_SUBPROCESS_ENV_SCRUB": "1"]
        let main = try spec(.claude, context(token: nil, env: inherited)).environment
        #expect(main["CLAUDE_CODE_OAUTH_TOKEN"] == nil)
        #expect(main["CLAUDE_CODE_SUBPROCESS_ENV_SCRUB"] == nil)
        let account = try spec(.claude, context(token: Self.token, env: inherited)).environment
        #expect(account["CLAUDE_CODE_OAUTH_TOKEN"] == Self.token)
    }

    @Test func anEmptyTokenIsNoToken() throws {
        let env = try spec(.claude, context(token: "")).environment
        #expect(env["CLAUDE_CODE_OAUTH_TOKEN"] == nil)
    }

    @Test func descriptionsNeverContainTheToken() throws {
        let launch = try spec(.claude, context(token: Self.token))
        #expect(!launch.description.contains(Self.token))
        #expect(!launch.debugDescription.contains(Self.token))
        #expect(!String(describing: launch).contains(Self.token))
        #expect(launch.description.contains("CLAUDE_CODE_OAUTH_TOKEN=<redacted>"))
    }
}
