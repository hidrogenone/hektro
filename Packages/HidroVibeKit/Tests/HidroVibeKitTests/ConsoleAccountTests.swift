import Foundation
import Testing
@testable import HidroVibeKit

@MainActor
@Suite("ConsoleController Claude accounts", .serialized)
struct ConsoleAccountTests {
    nonisolated static let token = "sk-ant-oat01-" + String(repeating: "t", count: 40)
    let account = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    func record(_ agent: AgentKind = .claude, account: UUID?, sessionId: String? = nil) -> ConsoleRecord {
        ConsoleRecord(id: UUID(), agent: agent, name: "Mila", colorDot: "#e8a33c", frame: BoardRect(x: 0, y: 0, w: 640, h: 420),
                      cwd: "/Users/me/myproject", sessionId: sessionId, permissionMode: nil, createdAt: Date(), lastState: .ready)
            .withClaudeAccount(account)
    }

    func make(_ record: ConsoleRecord, lookup: @escaping @Sendable (UUID) -> ClaudeCredentialLookup)
        throws -> (ConsoleController, FakeSpawner, FakeOutput) {
        let bin = try makeTempDir()
        for name in ["claude", "codex"] {
            let file = bin.appendingPathComponent(name)
            try "#!/bin/sh\nexit 0\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let env = ConsoleEnvironment(socketPath: "/tmp/hv.sock", claudeSettingsPath: "/tmp/hv-claude-settings.json",
                                     baseEnvironment: ["PATH": "/usr/bin:/bin"], searchPath: bin.path,
                                     codexSessionsRoot: try makeTempDir(), claudeSessionsDir: try makeTempDir(),
                                     claudeProjectsDir: try makeTempDir(), resumeFailureWindow: 8,
                                     claudeCredential: lookup)
        let spawner = FakeSpawner(), output = FakeOutput()
        return (ConsoleController(record: record, environment: env, spawner: spawner, output: output, matcher: RolloutMatcher()),
                spawner, output)
    }

    @Test func aTokenAccountLaunchesWithItsToken() throws {
        let asked = Box(0)
        let (c, spawner, _) = try make(record(account: account)) { _ in asked.value += 1; return .token(Self.token) }
        c.start(.fresh)
        #expect(spawner.specs[0].environment["CLAUDE_CODE_OAUTH_TOKEN"] == Self.token)
        #expect(spawner.specs[0].environment["CLAUDE_CODE_SUBPROCESS_ENV_SCRUB"] == nil)
        c.start(.fresh)
        #expect(asked.value == 2) // asked at every start; the store caches the Keychain read
        c.stop()
    }

    @Test func mainNeverAsksAndGetsNoToken() throws {
        let (c, spawner, _) = try make(record(account: nil)) { _ in Issue.record("Main must not look up a token"); return .removed }
        c.start(.fresh)
        #expect(spawner.specs[0].environment["CLAUDE_CODE_OAUTH_TOKEN"] == nil)
        c.stop()
    }

    @Test func aRemovedAccountFallsBackToMainOnceAndSaysSo() throws {
        let (c, spawner, output) = try make(record(account: account)) { _ in .removed }
        c.start(.fresh)
        #expect(c.record.claudeAccountId == nil)
        #expect(spawner.specs[0].environment["CLAUDE_CODE_OAUTH_TOKEN"] == nil)
        #expect(output.notices.contains("That Claude account was removed — this console now uses Main."))
        #expect(c.isRunning)
        c.stop()
    }

    @Test func aMissingTokenBlocksTheLaunchAndKeepsTheAccount() throws {
        let (c, spawner, _) = try make(record(account: account)) { _ in .missing(accountName: "Cont 2") }
        c.start(.fresh)
        #expect(spawner.specs.isEmpty)
        #expect(!c.isRunning)
        #expect(c.record.claudeAccountId == account)
        #expect(c.status.state == .error)
        #expect(c.status.detail == "Cont 2 has no token on this Mac — Settings ▸ Agents ▸ Renew token")
    }

    @Test func anUnreadableTokenBlocksTheLaunchAndKeepsTheAccount() throws {
        let (c, spawner, _) = try make(record(account: account)) { _ in .unreadable(accountName: "Cont 2", reason: "Keychain error -25293") }
        c.start(.fresh)
        #expect(spawner.specs.isEmpty)
        #expect(c.record.claudeAccountId == account)
        #expect(c.status.detail == "Couldn't read the token for Cont 2 (Keychain error -25293)")
    }

    @Test func continueOnResumesTheSameConversationOnTheOtherAccount() throws {
        let (c, spawner, _) = try make(record(account: nil, sessionId: "abc-session")) { _ in .token(Self.token) }
        c.start(.resume)
        c.continueOn(account: account, resumeConversation: true)
        let last = try #require(spawner.specs.last)
        #expect(last.arguments.starts(with: ["--resume", "abc-session"]))
        #expect(last.environment["CLAUDE_CODE_OAUTH_TOKEN"] == Self.token)
        #expect(c.record.claudeAccountId == account)
        c.continueOn(account: nil, resumeConversation: true) // back to Main
        #expect(spawner.specs.last?.environment["CLAUDE_CODE_OAUTH_TOKEN"] == nil)
        #expect(spawner.specs.last?.arguments.starts(with: ["--resume", "abc-session"]) == true)
        c.stop()
    }

    @Test func continueOnWithoutAConversationStartsFresh() throws {
        let (c, spawner, _) = try make(record(account: nil)) { _ in .token(Self.token) }
        c.start(.fresh)
        let first = try #require(c.record.sessionId)
        c.continueOn(account: account, resumeConversation: false)
        let last = try #require(spawner.specs.last)
        #expect(last.arguments.first == "--session-id")
        #expect(last.arguments[1] != first)
        c.stop()
    }

    @Test func onlyClaudeConsolesTakeAnAccount() throws {
        let (c, _, _) = try make(record(.codex, account: nil)) { _ in .token(Self.token) }
        c.setClaudeAccount(account)
        #expect(c.record.claudeAccountId == nil)
    }
}
