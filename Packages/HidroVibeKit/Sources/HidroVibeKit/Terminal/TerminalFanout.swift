import AppKit

/// Hands the Settings' terminal look to every terminal without re-gridding every
/// console on every slider tick or stepper click (a re-grid resizes the PTY, so the program gets a
/// SIGWINCH and redraws, and SwiftTerm soft-resets the terminal's modes).
///
/// One rule: preview terminals (the Settings preview) get every change at once. Consoles get a
/// change that re-grids (font, size, line spacing; `TerminalAppearance.regrids(to:)`) only once the
/// setting has stayed still for `settle` (250 ms), so dragging the line-spacing slider or clicking
/// the size stepper five times re-grids each console once. Every other change (colours, cursor,
/// Option as Meta) reaches the consoles at once, unless a re-grid is already waiting; then it rides
/// along with that one.
@MainActor
public final class TerminalFanout {
    public static let defaultSettle: Duration = .milliseconds(250)

    /// The look the preferences ask for now.
    public private(set) var latest: TerminalAppearance
    /// The look every console shows now.
    public private(set) var consoleAppearance: TerminalAppearance
    /// True while a re-grid waits for the setting to settle.
    public var isSettling: Bool { pending != nil }

    private let settle: Duration
    private let consoles = NSHashTable<TerminalHost>.weakObjects()
    private let previews = NSHashTable<TerminalHost>.weakObjects()
    private var pending: Task<Void, Never>?

    public init(_ appearance: TerminalAppearance, settle: Duration = TerminalFanout.defaultSettle) {
        latest = appearance
        consoleAppearance = appearance
        self.settle = settle
    }

    /// A new terminal gets the latest look now and every change later. A console created while a
    /// re-grid waits already has the new font, so the late apply leaves it alone.
    public func register(_ host: TerminalHost, preview: Bool = false) {
        (preview ? previews : consoles).add(host)
        host.apply(latest)
    }

    public func apply(_ appearance: TerminalAppearance) {
        latest = appearance
        for host in previews.allObjects { host.apply(appearance) }
        if consoleAppearance.regrids(to: appearance) {
            pending?.cancel()
            pending = Task { [weak self, settle] in
                try? await Task.sleep(for: settle)
                guard !Task.isCancelled else { return }
                self?.flush()
            }
        } else if pending == nil {
            consoleAppearance = appearance
            for host in consoles.allObjects { host.apply(appearance) }
        }
    }

    /// Gives every console the latest look now (the settle timer ends here too).
    public func flush() {
        pending?.cancel()
        pending = nil
        consoleAppearance = latest
        for host in consoles.allObjects { host.apply(latest) }
    }
}
