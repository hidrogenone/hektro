import Foundation
import HidroVibeKit
import Testing
@testable import HektroAppCore

@MainActor
private final class StartCount { var value = 0 }

@MainActor
@Suite("Token sign-in", .serialized)
struct TokenSignInTests {
    static let token = "sk-ant-oat01-" + String(repeating: "q", count: ClaudeToken.expectedLength - 13)

    func accounts() throws -> ClaudeAccountsModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-token-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return ClaudeAccountsModel(store: ClaudeAccountStore(root: root, secrets: MemorySecretStore()))
    }

    @Test func aCapturedTokenIsSavedForTheNewAccount() async throws {
        let accounts = try accounts()
        let model = TokenSignInModel(purpose: .add(name: "Cont 2"), accounts: accounts)
        model.feed(Array("Your token:\r\n\(Self.token)\r\n".utf8)[...])
        try await eventually { if case .saved = model.phase { true } else { false } }
        #expect(model.phase == .saved("Cont 2"))
        #expect(accounts.accounts.map(\.name) == ["Cont 2"])
    }

    @Test func withoutACaptureThePasteFieldAppearsAndWorks() async throws {
        let accounts = try accounts()
        let model = TokenSignInModel(purpose: .add(name: "Cont 2"), accounts: accounts)
        model.processEnded()
        #expect(model.needsPaste)
        await model.save("  \(Self.token)\n")
        #expect(model.phase == .saved("Cont 2"))
    }

    @Test func aWrongPasteSaysWhy() async throws {
        let model = TokenSignInModel(purpose: .add(name: "Cont 2"), accounts: try accounts())
        await model.save("hello")
        #expect(model.phase == .failed("That isn't a Claude token (it starts with sk-ant-oat01-)."))
    }

    @Test func renewReplacesTheTokenOfTheSameAccount() async throws {
        let accounts = try accounts()
        let old = "sk-ant-oat01-" + String(repeating: "o", count: ClaudeToken.expectedLength - 13)
        let cont2 = try accounts.add(name: "Cont 2", token: old)
        let model = TokenSignInModel(purpose: .renew(cont2.id), accounts: accounts)
        await model.save(Self.token)
        #expect(model.phase == .saved("Cont 2"))
        #expect(accounts.lookup(cont2.id) == .token(Self.token))
    }

    // a token copied from a wrapped terminal line keeps its line break and indentation.
    @Test func aWrappedPasteIsSaved() async throws {
        let accounts = try accounts()
        let model = TokenSignInModel(purpose: .add(name: "Cont 2"), accounts: accounts)
        await model.save(String(Self.token.prefix(87)) + "\r\n  " + String(Self.token.dropFirst(87)))
        #expect(model.phase == .saved("Cont 2"))
        #expect(accounts.lookup(try #require(accounts.accounts.first).id) == .token(Self.token))
    }

    // never `claude setup-token` with an empty PATH; "Finding Claude Code…" until it is known.
    @Test func theSignInStartsOnlyOnceTheLoginPathIsKnown() async throws {
        let model = TokenSignInModel(purpose: .add(name: "Cont 2"), accounts: try accounts())
        #expect(model.findingClaude)
        var findingWhileResolving: Bool?
        var started: [String] = []
        await model.begin(searchPath: {
            findingWhileResolving = model.findingClaude
            return "/login/bin:/usr/bin"
        }, start: { path in
            started.append(path)
            return nil
        })
        #expect(findingWhileResolving == true)
        #expect(started == ["/login/bin:/usr/bin"])
        #expect(!model.findingClaude)
        #expect(!model.needsPaste)
    }

    @Test func aSignInThatCannotStartOffersThePasteField() async throws {
        let model = TokenSignInModel(purpose: .add(name: "Cont 2"), accounts: try accounts())
        await model.begin(searchPath: { "/login/bin" }, start: { _ in "Claude Code was not found on your PATH." })
        #expect(model.needsPaste)
        #expect(model.phase == .waiting)
    }

    @Test func aClosedSheetNeverStartsTheSignIn() async throws {
        let model = TokenSignInModel(purpose: .add(name: "Cont 2"), accounts: try accounts())
        let started = StartCount()
        let task = Task { @MainActor in
            await model.begin(searchPath: {
                try? await Task.sleep(for: .seconds(5))
                return "/login/bin"
            }, start: { _ in started.value += 1; return nil })
        }
        task.cancel()
        await task.value
        #expect(started.value == 0)
    }

    // the paste field is always one click away, even while the terminal still runs.
    @Test func thePasteFieldIsAlwaysOffered() async throws {
        let model = TokenSignInModel(purpose: .add(name: "Cont 2"), accounts: try accounts())
        #expect(!model.needsPaste)
        model.offerPaste()
        #expect(model.needsPaste)
        await model.save(Self.token)
        #expect(model.phase == .saved("Cont 2"))
    }

    @Test func aFailedPasteDoesNotStopTheCapture() async throws {
        let accounts = try accounts()
        let model = TokenSignInModel(purpose: .add(name: "Cont 2"), accounts: accounts)
        model.offerPaste()
        await model.save("hello")
        model.feed(Array("\r\n\(Self.token)\r\n".utf8)[...])
        try await eventually { if case .saved = model.phase { true } else { false } }
        #expect(model.phase == .saved("Cont 2"))
    }

    // Remove asks first, names the account, and Cancel changes nothing.
    @Test func removeAsksFirst() throws {
        let accounts = try accounts()
        let cont2 = try accounts.add(name: "Cont 2", token: Self.token)
        var asked: [String] = []
        #expect(try accounts.remove(cont2.id, confirm: { message, informative in
            asked.append(message); asked.append(informative); return false
        }) == false)
        #expect(asked == ["Remove Cont 2?", "Its token is deleted from this Mac; its consoles use Main at their next start."])
        #expect(accounts.accounts.map(\.name) == ["Cont 2"])
        #expect(accounts.lookup(cont2.id) == .token(Self.token))
        #expect(try accounts.remove(cont2.id, confirm: { _, _ in true }))
        #expect(accounts.accounts.isEmpty)
        #expect(accounts.lookup(cont2.id) == .removed)
    }

    // Settings shows one line while the list can't be read.
    @Test func anUnreadableListIsShownInSettings() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hektro-token-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: root.appendingPathComponent(ClaudeAccountStore.fileName))
        let accounts = ClaudeAccountsModel(store: ClaudeAccountStore(root: root, secrets: MemorySecretStore()))
        #expect(accounts.listUnreadable)
        #expect(ClaudeAccountsModel.problem(accounts.lookup(UUID())) != "That Claude account was removed.")
        try accounts.add(name: "Cont 2", token: Self.token)
        #expect(!accounts.listUnreadable)
    }

    func eventually(_ condition: @escaping @MainActor () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }
}
