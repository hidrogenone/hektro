import AppKit
import HidroVibeKit
import SwiftUI

/// A real terminal fed a fixed sample, so the preview shows exactly what the engine will draw.
/// No program runs in it; keystrokes go nowhere.
struct TerminalPreviewView: NSViewRepresentable {
    static let sample = "\u{1b}[33m✳\u{1b}[0m fix the login test\r\n"
        + "\u{1b}[32m⏺\u{1b}[0m Update(\u{1b}[35msrc/auth.ts\u{1b}[0m)\r\n"
        + "\u{1b}[32m+ return verify(token)\u{1b}[0m\r\n"
        + "\u{1b}[31m- return token\u{1b}[0m\r\n"
        + "\u{1b}[90m✓ 12 passed\u{1b}[0m\r\n"
        + "❯ "

    @MainActor final class Coordinator {
        let host = TerminalHost(scrollback: 100)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let host = context.coordinator.host
        ThemeStore.shared.register(host, preview: true) // follows every slider tick; consoles wait 250 ms
        host.feed(Array(Self.sample.utf8)[...])
        return host.view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
