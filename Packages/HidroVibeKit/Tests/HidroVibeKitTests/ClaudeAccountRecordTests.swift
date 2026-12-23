import Foundation
import Testing
@testable import HidroVibeKit

@Suite("ConsoleRecord Claude account")
struct ClaudeAccountRecordTests {
    let account = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    func record(_ agent: AgentKind) -> ConsoleRecord {
        ConsoleRecord(id: UUID(uuidString: "7F9619FF-8B86-D011-B42D-00C04FC964FF")!, agent: agent, name: "Ren",
                      colorDot: "#fff", frame: BoardRect(x: 1, y: 2, w: 3, h: 4), cwd: "/p", sessionId: nil,
                      permissionMode: nil, createdAt: Date(timeIntervalSince1970: 1_760_000_000), lastState: .ready)
    }

    func json(account: String?) -> Data {
        let field = account.map { #","claudeAccountId":\#($0)"# } ?? ""
        return Data("""
        {"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","agent":"claude","name":"Ren","colorDot":"#fff",
         "frame":{"x":1,"y":2,"w":3,"h":4},"cwd":"/p","sessionId":null,"permissionMode":null,
         "createdAt":"2026-10-12T10:00:00Z","lastState":"ready","futureConsole":"keep me"\(field)}
        """.utf8)
    }

    @Test func roundTripsAndIsWrittenOnce() throws {
        let stamped = record(.claude).withClaudeAccount(account)
        let data = try WorkspaceStore.encoder.encode(stamped)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.components(separatedBy: "\"claudeAccountId\"").count == 2)
        let back = try WorkspaceStore.decoder.decode(ConsoleRecord.self, from: data)
        #expect(back.claudeAccountId == account)
        #expect(back.extra["claudeAccountId"] == nil)
    }

    @Test func todaysFileLoadsAsMainAndKeepsUnknownFields() throws {
        let back = try WorkspaceStore.decoder.decode(ConsoleRecord.self, from: json(account: nil))
        #expect(back.claudeAccountId == nil)
        #expect(back.extra["futureConsole"] == .string("keep me"))
    }

    @Test func aMalformedAccountLoadsAsMainWithoutFailing() throws {
        let back = try WorkspaceStore.decoder.decode(ConsoleRecord.self, from: json(account: #""not-a-uuid""#))
        #expect(back.claudeAccountId == nil)
        let number = try WorkspaceStore.decoder.decode(ConsoleRecord.self, from: json(account: "42"))
        #expect(number.claudeAccountId == nil)
    }

    @Test func onlyClaudeConsolesCarryAnAccount() {
        #expect(record(.claude).withClaudeAccount(account).claudeAccountId == account)
        #expect(record(.codex).withClaudeAccount(account).claudeAccountId == nil)
        #expect(record(.zsh).withClaudeAccount(account).claudeAccountId == nil)
        #expect(record(.claude).withClaudeAccount(account).withClaudeAccount(nil).claudeAccountId == nil)
    }
}
