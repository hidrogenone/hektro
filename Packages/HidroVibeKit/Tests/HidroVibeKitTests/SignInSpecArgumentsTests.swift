import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Sign-in spec arguments")
struct SignInSpecArgumentsTests {
    @Test func signInSpecTakesOtherArguments() throws {
        let bin = try makeTempDir()
        let claude = bin.appendingPathComponent("claude")
        try "#!/bin/sh\nexit 0\n".write(to: claude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        let login = try #require(AgentCheck.signInSpec(.claude, searchPath: bin.path, environment: ["HOME": "/Users/me"]))
        #expect(login.arguments == ["auth", "login"])
        let token = try #require(AgentCheck.signInSpec(.claude, searchPath: bin.path, environment: ["HOME": "/Users/me"],
                                                       arguments: ["setup-token"]))
        #expect(token.arguments == ["setup-token"])
    }
}
