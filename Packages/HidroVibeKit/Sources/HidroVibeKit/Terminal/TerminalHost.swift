import AppKit
import SwiftTerm

/// Root OSC 7501 state as Hektro needs it.
public struct ProgramStatusUpdate: Equatable, Sendable {
    public var state: String   // idle | working | done | blocked | error | cleared
    public var kind: String?   // permission | question | auth
    public var message: String?

    public init(state: String, kind: String?, message: String?) {
        self.state = state
        self.kind = kind
        self.message = message
    }
}

/// A desktop-notification style OSC from the program (OSC 9 text, OSC 777 notify).
public struct TerminalNotification: Equatable, Sendable {
    public var code: Int
    public var text: String

    public init(code: Int, text: String) {
        self.code = code
        self.text = text
    }
}

/// Where a console's PTY output goes. Callable from any thread.
public protocol ConsoleOutput: AnyObject, Sendable {
    func feed(_ bytes: ArraySlice<UInt8>)
    func printNotice(_ text: String)
}

/// Bridges one SwiftTerm view to the rest of Hektro.
@MainActor
public final class TerminalHost: NSObject, TerminalViewDelegate, ConsoleOutput {
    public let view: TerminalView
    private nonisolated let feedSender: TerminalFeedSender
    private var oscObservation: TerminalOscObservation?
    private var lastRootStatus: ProgramStatusUpdate?
    /// The look last applied; nil until the first `apply`.
    public private(set) var appearance: TerminalAppearance?

    public var onInput: (([UInt8]) -> Void)?
    public var onResize: ((PTYSize) -> Void)?
    public var onProgramStatus: ((ProgramStatusUpdate) -> Void)?
    public var onNotification: ((TerminalNotification) -> Void)?
    public var onBell: (() -> Void)?
    public var onTitle: ((String) -> Void)?
    /// Opens a checked web link; replaced in tests.
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }

    /// HidrogenONE terminal colours (#161618 ink-black, #f5f5f7 paper). The app's `Theme` reads the
    /// background from here so the card and the terminal cannot drift apart.
    public nonisolated static let defaultBackground = NSColor(srgbRed: 0x16 / 255, green: 0x16 / 255, blue: 0x18 / 255, alpha: 1)
    public nonisolated static let defaultForeground = NSColor(srgbRed: 0xf5 / 255, green: 0xf5 / 255, blue: 0xf7 / 255, alpha: 1)

    public static func defaultFont(size: CGFloat = 12) -> NSFont {
        NSFont(name: "JetBrainsMono-Regular", size: size)
            ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// Applies colours, font, cursor and keys; a running program keeps running. A font or
    /// line-spacing change re-grids through SwiftTerm's `resize(cols:rows:)`, which reports the new size
    /// via `sizeChanged` → `onResize` and also soft-resets terminal modes (cursor-key mode, scroll
    /// region, colours); full-screen programs redraw on the resize that follows. Applying the same
    /// appearance again does nothing, except that a font the view no longer shows (one that became
    /// available after launch) is re-applied. Programs subscribed to colour-scheme reports
    /// (CSI ? 2031 h) get a CSI ? 997 n only when the terminal turns light or dark, not on a font,
    /// cursor or same-mode colour change.
    public func apply(_ appearance: TerminalAppearance) {
        guard appearance != self.appearance else {
            let font = appearance.font
            if view.font != font { view.font = font }
            return
        }
        let previous = self.appearance
        self.appearance = appearance
        let palette = appearance.palette
        view.nativeBackgroundColor = palette.background.nsColor
        view.nativeForegroundColor = palette.foreground.nsColor
        view.installColors(palette.ansi.map(\.terminalColor))
        view.caretColor = appearance.caret.nsColor
        view.caretTextColor = palette.background.nsColor
        view.selectedTextBackgroundColor = appearance.selection.nsColor
        view.optionAsMetaKey = appearance.optionAsMeta
        view.setCursorStyle(appearance.cursorStyle)
        if previous?.isDark != appearance.isDark { view.updateColorScheme(appearance.isDark ? .dark : .light) }
        let font = appearance.font
        if view.font != font { view.font = font }
        let spacing = CGFloat(appearance.lineSpacing)
        if view.lineSpacing != spacing { view.lineSpacing = spacing }
    }

    /// `cursorStyle` is also what a program's `CSI 0 SP q` ("default cursor") restores: SwiftTerm
    /// keeps the creation-time style as the default. Create consoles with the user's font and cursor
    /// (`ThemeStore.makeTerminalHost`) so the first `apply` changes nothing and re-grids nothing.
    public init(font: NSFont = TerminalHost.defaultFont(), scrollback: Int = 10_000, cursorStyle: CursorStyle = .blinkBlock) {
        // termName must start with "xterm": SwiftTerm only answers DA1 for xterm/screen/rxvt/linux
        // names, and Claude waits for that reply at startup.
        let options = TerminalOptions(termName: "xterm-256color", cursorStyle: cursorStyle, scrollback: scrollback)
        view = TerminalView(frame: CGRect(x: 0, y: 0, width: 640, height: 400), font: font, options: options)
        feedSender = view.feedSender
        super.init()
        view.terminalDelegate = self
        view.optionAsMetaKey = true
        view.nativeBackgroundColor = Self.defaultBackground
        view.nativeForegroundColor = Self.defaultForeground
        oscObservation = view.observeOscEvents { [weak self] event in
            guard let notification = TerminalHost.notification(from: event.code, payload: event.payload) else { return }
            Task { @MainActor in self?.onNotification?(notification) }
        }
    }

    /// Parses OSC 9 / 777 payloads; returns nil for progress reports, other codes and empty text.
    nonisolated static func notification(from code: Int, payload: [UInt8]) -> TerminalNotification? {
        let text = String(decoding: payload, as: UTF8.self)
        let notification: TerminalNotification
        switch code {
        case 9:
            if text.hasPrefix("4;") { return nil } // OSC 9;4 progress
            notification = TerminalNotification(code: 9, text: text)
        case 777:
            let parts = text.split(separator: ";", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.first == "notify" else { return nil }
            let body = parts.dropFirst()
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: ": ")
            notification = TerminalNotification(code: 777, text: body)
        default:
            return nil
        }
        return notification.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notification
    }

    // MARK: ConsoleOutput (any thread)

    public nonisolated func feed(_ bytes: ArraySlice<UInt8>) {
        feedSender.feed(byteArray: bytes)
    }

    /// Prints a dim grey line into the terminal (not sent to the program).
    public nonisolated func printNotice(_ text: String) {
        feedSender.feed(text: "\u{1b}[90m\(text)\u{1b}[0m\r\n")
    }

    // MARK: Keys

    /// Shift+Enter → LF, unless the program enabled the kitty keyboard protocol
    /// (then SwiftTerm already sends CSI 13;2u). Returns true when the event was consumed.
    public func translateKeyDown(_ event: NSEvent) -> Bool {
        guard event.keyCode == 36,
              // Caps Lock and fn are state flags, not chords: ignore everything but the real modifiers.
              event.modifierFlags.intersection([.shift, .control, .option, .command]) == [.shift],
              view.keyboardEnhancementFlags.isEmpty else { return false }
        onInput?([0x0A])
        return true
    }

    // MARK: TerminalViewDelegate

    public func send(source: TerminalView, data: ArraySlice<UInt8>) {
        onInput?(Array(data))
    }

    public func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        onResize?(PTYSize(cols: UInt16(clamping: newCols), rows: UInt16(clamping: newRows)))
    }

    public func setTerminalTitle(source: TerminalView, title: String) {
        onTitle?(title)
    }

    public func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    public func scrolled(source: TerminalView, position: Double) {}

    public func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    /// A program can print a link whose text hides its target, so only web links open. SwiftTerm's default
    /// would also launch local files, apps and custom URL schemes.
    public func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = Self.webURL(link) else { NSSound.beep(); return }
        openURL(url)
    }

    nonisolated static func webURL(_ link: String) -> URL? {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host()?.isEmpty == false else { return nil }
        return url
    }

    public func bell(source: TerminalView) {
        onBell?()
    }

    public func programStatusChanged(source: TerminalView, records: [TerminalProgramStatus]) {
        let update: ProgramStatusUpdate
        if let root = records.first(where: { $0.id.isEmpty }) {
            update = ProgramStatusUpdate(state: root.state.rawValue, kind: root.kind?.rawValue, message: root.message)
        } else if lastRootStatus != nil {
            update = ProgramStatusUpdate(state: "cleared", kind: nil, message: nil)
        } else {
            return // only subagent records so far
        }
        guard update != lastRootStatus else { return }
        lastRootStatus = update
        onProgramStatus?(update)
    }
}
