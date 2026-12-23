import AppKit
import HidroVibeKit
import SwiftUI

/// A real terminal running `claude auth login` or `codex login`. Closing
/// the sheet ends the process; either way the check runs again.
struct SignInTerminalSheet: View {
    let agent: AgentKind
    let searchPath: String
    let onDone: () -> Void
    /// The sign-in process ended on its own: the rows re-check while the sheet shows "Finished.".
    let onExited: () -> Void
    @State private var session = SignInSession()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sign in to \(agent.displayName)").font(.system(size: 15, weight: .bold))
            Text(agent == .claude
                 ? "Follow the steps below and sign in with your Claude subscription (Pro, Max, Team or Enterprise), not an API key."
                 : "Follow the steps below and sign in with your ChatGPT account, not an API key.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            if let failure = session.failure {
                Text(failure).font(.system(size: 12)).foregroundStyle(Color(nsColor: Theme.error))
            } else {
                SignInTerminal(session: session).frame(minWidth: 640, minHeight: 360)
            }
            HStack {
                if let code = session.exitCode {
                    Text(code == 0 ? "Finished." : "Ended with code \(code).").font(.system(size: 12))
                }
                Spacer()
                Button(session.exitCode == nil && session.failure == nil ? "Cancel" : "Done") {
                    session.stop()
                    onDone()
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("sign-in-done")
            }
        }
        .padding(20)
        .onAppear {
            session.onExited = onExited
            session.start(agent: agent, searchPath: searchPath)
        }
        .onDisappear { session.stop() }
    }
}

@Observable
@MainActor
final class SignInSession {
    let host = ThemeStore.shared.makeTerminalHost()
    private(set) var exitCode: Int32?
    private(set) var failure: String?
    @ObservationIgnored private var pty: PTYProcess?
    @ObservationIgnored var onExited: (() -> Void)?

    func start(agent: AgentKind, searchPath: String, arguments: [String]? = nil,
               onBytes: (@Sendable (ArraySlice<UInt8>) -> Void)? = nil) {
        guard pty == nil, exitCode == nil else { return }
        guard let spec = AgentCheck.signInSpec(agent, searchPath: searchPath, environment: ProcessInfo.processInfo.environment,
                                               arguments: arguments) else {
            failure = "\(agent.displayName) was not found on your PATH."
            return
        }
        host.onInput = { [weak self] bytes in self?.pty?.write(bytes) }
        host.onResize = { [weak self] size in self?.pty?.resize(size) }
        let output: any ConsoleOutput = host
        do {
            pty = try PTYProcess.spawn(spec, size: PTYSize(cols: 88, rows: 22),
                                       onOutput: { bytes in
                                           output.feed(bytes)
                                           onBytes?(bytes)
                                       },
                                       onExit: { [weak self] code in
                                           Task { @MainActor in
                                               self?.exitCode = code
                                               self?.pty = nil
                                               self?.onExited?()
                                           }
                                       })
        } catch {
            failure = "Couldn't start \(agent.displayName): \(error)"
        }
    }

    func stop() {
        pty?.terminate()
        pty = nil
    }
}

struct SignInTerminal: NSViewRepresentable {
    let session: SignInSession

    func makeNSView(context: Context) -> NSView {
        let view = session.host.view
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
