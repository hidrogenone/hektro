import AppKit
import SwiftUI

/// Closing the board window (red button, ⌘W, File > Close) quits through the same path as ⌘Q.
///
/// Without this the window closed first and the app then terminated because its last window was
/// gone: idle consoles died with no window left to ask over, and Cancel on the "agents are
/// working" alert left a running app with live consoles and no window. Now the close is turned
/// into `NSApp.terminate(nil)` while the window stays open; the quit guard in
/// `AppModel.prepareToQuit` decides, and Cancel leaves everything as it was.
///
/// SwiftUI installs its own window delegate. The guard takes its place and forwards every other
/// delegate message to it, so SwiftUI keeps seeing resize, key and close-related callbacks.
@MainActor
final class MainWindowCloseGuard: NSObject, NSWindowDelegate {
    /// The delegate SwiftUI had installed. `NSWindow.delegate` is weak, so the guard also keeps it.
    private nonisolated(unsafe) let original: (any NSWindowDelegate)?

    /// The installed guard; `NSWindow.delegate` is weak, so something has to own it.
    private static var installed: MainWindowCloseGuard?
    private static var delegateObservation: NSKeyValueObservation?

    private init(original: (any NSWindowDelegate)?) {
        self.original = original
    }

    /// Puts the guard in front of the window's current delegate, and again whenever SwiftUI
    /// replaces the delegate later.
    static func install(on window: NSWindow) {
        if let installed, window.delegate === installed { return }
        let guardDelegate = MainWindowCloseGuard(original: window.delegate)
        installed = guardDelegate
        window.delegate = guardDelegate
        delegateObservation = window.observe(\.delegate, options: [.new]) { window, _ in
            MainActor.assumeIsolated {
                guard !(window.delegate is MainWindowCloseGuard) else { return }
                install(on: window)
            }
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil) // returns only if the quit was cancelled
        return false
    }

    nonisolated override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }

    nonisolated override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if let original, original.responds(to: aSelector) { return original }
        return super.forwardingTarget(for: aSelector)
    }
}

/// Zero-size view that installs `MainWindowCloseGuard` on the window hosting the root view.
struct MainWindowCloseGuardInstaller: NSViewRepresentable {
    final class WatcherView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { MainWindowCloseGuard.install(on: window) }
        }
    }

    func makeNSView(context: Context) -> WatcherView { WatcherView() }
    func updateNSView(_ nsView: WatcherView, context: Context) {}
}
