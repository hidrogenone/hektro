import AppKit
import SwiftTerm

/// How a terminal looks and reacts, as the Settings window sets it.
public struct TerminalAppearance: Equatable, Sendable {
    public var palette: TerminalPalette
    public var caret: RGB
    public var selection: RGB
    /// Told to programs that ask (CSI ? 996 n, CSI ? 2031 h) so they can pick light or dark colours.
    public var isDark: Bool
    public var fontName: String?
    public var fontSize: Double
    public var lineSpacing: Double
    public var cursor: CursorShape
    public var cursorBlink: Bool
    public var optionAsMeta: Bool

    public init(resolved: ResolvedTheme, prefs: TerminalPrefs) {
        palette = resolved.terminal
        caret = resolved.terminalSource.accent
        selection = resolved.terminalSource.selection
        isDark = resolved.terminalSource.isDark
        fontName = prefs.fontName
        fontSize = prefs.fontSize
        lineSpacing = prefs.lineSpacing
        cursor = prefs.cursor
        cursorBlink = prefs.cursorBlink
        optionAsMeta = prefs.optionAsMeta
    }

    /// Today's terminal: HidrogenONE Dark with the default settings.
    public static let standard = TerminalAppearance(
        resolved: ThemeResolver.resolve(AppearancePrefs(), systemIsDark: true), prefs: TerminalPrefs())

    /// The chosen font at `fontSize`; a missing font falls back to `TerminalHost.defaultFont`.
    @MainActor public var font: NSFont {
        let size = CGFloat(fontSize)
        if let fontName, let font = NSFont(name: fontName, size: size) { return font }
        return TerminalHost.defaultFont(size: size)
    }

    /// True when going to `other` changes the character grid (font, size or line spacing): the
    /// terminal re-grids and the running program gets a resize.
    public func regrids(to other: TerminalAppearance) -> Bool {
        fontName != other.fontName || fontSize != other.fontSize || lineSpacing != other.lineSpacing
    }

    public var cursorStyle: CursorStyle {
        switch (cursor, cursorBlink) {
        case (.block, true): .blinkBlock
        case (.block, false): .steadyBlock
        case (.bar, true): .blinkBar
        case (.bar, false): .steadyBar
        case (.underline, true): .blinkUnderline
        case (.underline, false): .steadyUnderline
        }
    }
}

extension RGB {
    /// SwiftTerm's 16-bit-per-channel colour.
    var terminalColor: SwiftTerm.Color {
        SwiftTerm.Color(red8: UInt16((hex >> 16) & 0xff), green8: UInt16((hex >> 8) & 0xff), blue8: UInt16(hex & 0xff))
    }
}
