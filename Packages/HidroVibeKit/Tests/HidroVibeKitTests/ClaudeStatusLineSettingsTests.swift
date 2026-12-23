import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Owner status line")
struct ClaudeStatusLineSettingsTests {
    func write(_ json: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try json.write(to: url, atomically: true, encoding: .utf8)
    }

    @Test func readsTheUsersCommandPaddingAndRefresh() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let user = root.appendingPathComponent("home/.claude/settings.json")
        try write(#"{"model":"opus","statusLine":{"type":"command","command":"bash -c 'echo hi'","padding":0,"refreshInterval":30}}"#, to: user)
        #expect(ClaudeStatusLineSettings.read(user) == OwnerStatusLine(command: "bash -c 'echo hi'", padding: 0, refreshInterval: 30))
        #expect(ClaudeStatusLineSettings.resolve(cwd: root.appendingPathComponent("repo").path, userSettingsURL: user)
                == OwnerStatusLine(command: "bash -c 'echo hi'", padding: 0, refreshInterval: 30))
        try write(#"{"statusLine":{"type":"command","command":"c","hideVimModeIndicator":true}}"#, to: user)
        #expect(ClaudeStatusLineSettings.read(user) == OwnerStatusLine(command: "c", hideVimModeIndicator: true))
        try write(#"{"statusLine":{"type":"command","command":"c","hideVimModeIndicator":"yes"}}"#, to: user)
        #expect(ClaudeStatusLineSettings.read(user)?.hideVimModeIndicator == nil)
        try write(#"{"statusLine":{"type":"command","command":"c","hideVimModeIndicator":1}}"#, to: user)
        #expect(ClaudeStatusLineSettings.read(user)?.hideVimModeIndicator == nil)
    }

    @Test func projectStatusLineWinsOverTheUsers() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let user = root.appendingPathComponent("home/.claude/settings.json")
        let repo = root.appendingPathComponent("repo")
        try write(#"{"statusLine":{"type":"command","command":"user"}}"#, to: user)
        try write(#"{"statusLine":{"type":"command","command":"shared"}}"#, to: repo.appendingPathComponent(".claude/settings.json"))
        #expect(ClaudeStatusLineSettings.resolve(cwd: repo.path, userSettingsURL: user)?.command == "shared")
        try write(#"{"statusLine":{"type":"command","command":"local"}}"#, to: repo.appendingPathComponent(".claude/settings.local.json"))
        #expect(ClaudeStatusLineSettings.resolve(cwd: repo.path, userSettingsURL: user)?.command == "local")
    }

    @Test func malformedFilesFallThrough() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let user = root.appendingPathComponent("home/.claude/settings.json")
        let repo = root.appendingPathComponent("repo")
        try write(#"{"statusLine":{"type":"command","command":"user","padding":true}}"#, to: user)
        try write("{not json", to: repo.appendingPathComponent(".claude/settings.local.json"))
        try write(#"{"statusLine":{"type":"static","command":"x"}}"#, to: repo.appendingPathComponent(".claude/settings.json"))
        #expect(ClaudeStatusLineSettings.resolve(cwd: repo.path, userSettingsURL: user)
                == OwnerStatusLine(command: "user", padding: nil, refreshInterval: nil))
        for bad in [#"{"statusLine":{"type":"command","command":"   "}}"#, #"{"statusLine":"echo"}"#, #"[]"#] {
            try write(bad, to: user)
            #expect(ClaudeStatusLineSettings.read(user) == nil, "\(bad)")
        }
        #expect(ClaudeStatusLineSettings.read(root.appendingPathComponent("missing.json")) == nil)
    }

    @Test func userSettingsFollowClaudeConfigDir() {
        #expect(ClaudeStatusLineSettings.userSettingsURL(environment: ["CLAUDE_CONFIG_DIR": "/tmp/cfg"]).path == "/tmp/cfg/settings.json")
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(ClaudeStatusLineSettings.userSettingsURL(environment: ["CLAUDE_CONFIG_DIR": "~/alt"]).path == home + "/alt/settings.json")
        #expect(ClaudeStatusLineSettings.userSettingsURL(environment: [:]).path == home + "/.claude/settings.json")
    }

    @Test func settingsEntryRunsHvHookAndCopiesPaddingAndRefresh() {
        let bare = ClaudeStatusLineSettings.entry(hookBinaryPath: "/Apps/Hek tro.app/Contents/Helpers/hv-hook", owner: nil)
        #expect(bare["type"] as? String == "command")
        #expect(bare["command"] as? String == "'/Apps/Hek tro.app/Contents/Helpers/hv-hook' claude statusline")
        #expect(bare["padding"] == nil && bare["refreshInterval"] == nil)
        let full = ClaudeStatusLineSettings.entry(hookBinaryPath: "/h", owner: OwnerStatusLine(command: "x", padding: 2, refreshInterval: 30))
        #expect(full["padding"] as? Int == 2)
        #expect(full["refreshInterval"] as? Int == 30)
        #expect(full["hideVimModeIndicator"] == nil && bare["hideVimModeIndicator"] == nil)
        let vim = ClaudeStatusLineSettings.entry(hookBinaryPath: "/h", owner: OwnerStatusLine(command: "x", hideVimModeIndicator: true))
        #expect(vim["hideVimModeIndicator"] as? Bool == true)
    }
}
