import Foundation
import HidroVibeKit
import Observation

/// The token sign-in of Settings ▸ Agents: captures the token `claude setup-token` prints,
/// or takes a pasted one, and saves it in the Keychain.
@Observable
@MainActor
final class TokenSignInModel: Identifiable {
    enum Purpose: Equatable { case add(name: String), renew(UUID) }
    enum Phase: Equatable { case waiting, saving, saved(String), failed(String) }

    let id = UUID()
    let purpose: Purpose
    private(set) var phase: Phase = .waiting
    /// Show the paste field: asked for ("Paste a token instead"), or the sign-in ended or never started
    /// without a captured token.
    private(set) var needsPaste = false
    /// The login-shell PATH is not known yet, so `claude setup-token` has not started ("Finding Claude Code…").
    private(set) var findingClaude = true
    @ObservationIgnored private var capture = TokenCapture()
    @ObservationIgnored private let accounts: ClaudeAccountsModel

    init(purpose: Purpose, accounts: ClaudeAccountsModel) {
        self.purpose = purpose
        self.accounts = accounts
    }

    var title: String {
        switch purpose {
        case .add(let name): "Add \(name)"
        case .renew(let id): "Renew the token for \(accounts.name(of: id))"
        }
    }

    var isSaved: Bool { if case .saved = phase { true } else { false } }

    /// Waits for the login-shell PATH, then starts the sign-in
    /// through `start`, which returns why it could not start, or nil. A closed sheet starts nothing.
    func begin(searchPath: @MainActor () async -> String, start: @MainActor (String) -> String?) async {
        findingClaude = true
        let path = await searchPath()
        guard !Task.isCancelled else { return }
        findingClaude = false
        if start(path) != nil { startFailed() }
    }

    /// A pasted token that was refused does not stop the terminal's token from being captured.
    func feed(_ bytes: ArraySlice<UInt8>) {
        guard phase != .saving, !isSaved, let token = capture.feed(bytes) else { return }
        Task { await save(token) }
    }

    /// The sign-in process ended: offer the paste field, unless a captured token is being checked or was saved.
    func processEnded() {
        if phase == .waiting { needsPaste = true }
    }

    /// The sign-in process could not start (Claude Code not found, spawn error): the paste field.
    func startFailed() {
        if !isSaved { needsPaste = true }
    }

    /// "Paste a token instead", always offered: a capture can miss, and a token can be pasted at any time.
    func offerPaste() {
        if !isSaved { needsPaste = true }
    }

    func save(_ raw: String) async {
        // A token copied from the terminal keeps its wrap (line break and indentation): no whitespace
        // is ever part of a token, so all of it goes.
        let token = raw.filter { !$0.isWhitespace && !$0.isNewline }
        guard ClaudeToken.isPlausible(token) else {
            phase = .failed(ClaudeAccountError.implausibleToken.description)
            needsPaste = true
            return
        }
        phase = .saving
        do {
            switch purpose {
            case .add(let name):
                phase = .saved(try accounts.add(name: name, token: token).name)
            case .renew(let id):
                try accounts.replaceToken(id, token: token)
                phase = .saved(accounts.name(of: id))
            }
        } catch {
            phase = .failed(String(describing: error))
            needsPaste = true
        }
    }
}
