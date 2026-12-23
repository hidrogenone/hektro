import AppKit
import HidroVibeKit
import Observation
import SwiftUI

/// The active theme and every look-and-feel preference. Changing a preference saves it
/// and applies it only where it shows, so a slider tick stays cheap:
/// - theme (mode, dark/light theme, keep-dark) or a board setting other than transparency: re-resolve,
///   walk every window (`ThemeApplier`) and hand the terminal look to every terminal;
/// - Window transparency alone: repaint the board canvases (the window and the launcher follow
///   through SwiftUI); no card is touched;
/// - a terminal setting: `TerminalFanout` updates the Settings preview at once and gives consoles a
///   re-grid (font, size, line spacing) only once the setting has been still for 250 ms.
@MainActor
@Observable
final class ThemeStore {
    static let shared = ThemeStore(defaults: PreferencesStorage.defaults())

    private(set) var prefs: HektroPreferences
    private(set) var resolved: ResolvedTheme
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored private let terminals: TerminalFanout
    @ObservationIgnored private let canvases = NSHashTable<NSView>.weakObjects()
    @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let prefs = HektroPreferences.load(from: defaults)
        self.prefs = prefs
        let resolved = ThemeResolver.resolve(prefs.appearance, systemIsDark: Self.isDark(NSApplication.shared.effectiveAppearance))
        self.resolved = resolved
        terminals = TerminalFanout(TerminalAppearance(resolved: resolved, prefs: prefs.terminal))
    }

    var terminalAppearance: TerminalAppearance { TerminalAppearance(resolved: resolved, prefs: prefs.terminal) }

    /// Called once, before the first window: follows macOS light/dark (System mode) and applies.
    func start() {
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.systemAppearanceChanged() }
        }
        resolve()
        ThemeApplier.apply(to: NSApp.windows)
        terminals.apply(terminalAppearance)
        terminals.flush()
    }

    func update(_ change: (inout HektroPreferences) -> Void) {
        var next = prefs
        change(&next)
        guard next != prefs else { return }
        let before = prefs
        prefs = next
        prefs.save(to: defaults)

        let themeChanged = resolve()
        var boardBefore = before.board, boardAfter = next.board
        let transparencyChanged = boardBefore.transparency != boardAfter.transparency
        boardBefore.transparency = 0
        boardAfter.transparency = 0
        if themeChanged || boardBefore != boardAfter {
            ThemeApplier.apply(to: NSApp.windows)
        } else if transparencyChanged {
            for canvas in canvases.allObjects { canvas.needsDisplay = true }
        }
        if themeChanged || before.terminal != next.terminal { terminals.apply(terminalAppearance) }
    }

    /// A SwiftUI binding to one preference; setting it saves and applies at once.
    func binding<Value: Equatable>(_ keyPath: WritableKeyPath<HektroPreferences, Value>) -> Binding<Value> {
        Binding(get: { self.prefs[keyPath: keyPath] }, set: { value in self.update { $0[keyPath: keyPath] = value } })
    }

    /// Every terminal registers once; it gets the current look now and every change later. `preview`
    /// (the Settings preview) follows every slider tick; consoles wait for a re-grid to settle.
    func register(_ host: TerminalHost, preview: Bool = false) {
        terminals.register(host, preview: preview)
    }

    /// A new console's terminal, made with the user's font, cursor and scrollback (so the first
    /// apply re-grids nothing and `CSI 0 SP q` restores the user's cursor) and registered.
    func makeTerminalHost() -> TerminalHost {
        let look = terminalAppearance
        let host = TerminalHost(font: look.font, scrollback: prefs.terminal.scrollback, cursorStyle: look.cursorStyle)
        register(host)
        return host
    }

    /// A view that paints `Theme.boardCanvas` (the board's clip view): repainted when only the
    /// Window transparency changes, without walking every card.
    func registerCanvas(_ view: NSView) {
        canvases.add(view)
    }

    private func systemAppearanceChanged() {
        guard resolve() else { return }
        ThemeApplier.apply(to: NSApp.windows)
        terminals.apply(terminalAppearance)
    }

    /// Re-resolves the theme and sets `NSApp.appearance`; true when the theme changed. `resolved` is
    /// assigned only on a change, so SwiftUI views that read `Theme` do not re-render on every
    /// slider tick, and it is assigned before `NSApp.appearance`, whose KVO calls back in here.
    @discardableResult
    private func resolve() -> Bool {
        // In System mode the app must not force an appearance, or effectiveAppearance would only echo
        // our own choice instead of macOS's.
        if prefs.appearance.mode == .system, NSApp.appearance != nil { NSApp.appearance = nil }
        let next = ThemeResolver.resolve(prefs.appearance, systemIsDark: Self.isDark(NSApp.effectiveAppearance))
        let changed = next != resolved
        if changed { resolved = next }
        if prefs.appearance.mode != .system {
            let name: NSAppearance.Name = next.chrome.isDark ? .darkAqua : .aqua
            if NSApp.appearance?.name != name { NSApp.appearance = NSAppearance(named: name) }
        }
        return changed
    }

    private static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}
