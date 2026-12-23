import AppKit
import HidroVibeKit
import SwiftUI

/// `claude setup-token` in a real terminal. The token goes from the output to the Keychain;
/// a secure field takes a pasted one: always one click away, and shown by itself when the sign-in ends
/// or cannot start without a captured token.
struct TokenSignInSheet: View {
    let model: TokenSignInModel
    /// The login-shell PATH; the sign-in waits for it rather than start `claude` with an empty one.
    let searchPath: @MainActor () async -> String
    let onDone: () -> Void
    @State private var session = SignInSession()
    @State private var pasted = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.title).font(.system(size: 15, weight: .bold))
            Text("In the browser, sign in to the account you are adding — not to Main. Hektro keeps the token in your Keychain and gives it only to that account's consoles. The token stays on screen while this window is open.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            switch model.phase {
            case .saved(let name):
                Text("Token saved for \(name).").font(.system(size: 12))
            case .failed(let message):
                Text(message).font(.system(size: 12)).foregroundStyle(Color(nsColor: Theme.error))
            case .saving:
                Text("Saving the token…").font(.system(size: 12))
            case .waiting:
                EmptyView()
            }
            if !model.isSaved {
                if model.findingClaude {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Finding Claude Code…").font(.system(size: 12))
                    }
                    .frame(minWidth: 640, minHeight: 300, alignment: .center)
                } else if let failure = session.failure {
                    Text(failure).font(.system(size: 12)).foregroundStyle(Color(nsColor: Theme.error))
                } else {
                    SignInTerminal(session: session).frame(minWidth: 640, minHeight: 300)
                }
                if model.needsPaste {
                    HStack {
                        SecureField("Paste the token the terminal printed", text: $pasted)
                            .accessibilityIdentifier("token-paste")
                        Button("Save token") {
                            let value = pasted
                            pasted = ""
                            Task { await model.save(value) }
                        }
                        .disabled(pasted.isEmpty)
                    }
                } else {
                    Button("Paste a token instead") { model.offerPaste() }
                        .buttonStyle(.link)
                        .accessibilityIdentifier("token-paste-instead")
                }
            }
            HStack {
                Spacer()
                Button(model.isSaved ? "Done" : "Cancel") {
                    session.stop()
                    onDone()
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("token-sign-in-done")
            }
        }
        .padding(20)
        .task {
            // Cancelled when the sheet goes away: a sign-in that never started is never started late.
            await model.begin(searchPath: searchPath, start: { path in
                session.onExited = { model.processEnded() }
                session.start(agent: .claude, searchPath: path, arguments: ["setup-token"], onBytes: { bytes in
                    DispatchQueue.main.async { MainActor.assumeIsolated { model.feed(bytes) } }
                })
                return session.failure
            })
        }
        .onDisappear { session.stop() }
    }
}
