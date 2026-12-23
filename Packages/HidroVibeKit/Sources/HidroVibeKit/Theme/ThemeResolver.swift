/// What is on screen: the chrome palette and the palette the terminals take their colours from.
public struct ResolvedTheme: Equatable, Sendable {
    public var chrome: ThemePalette
    /// The theme whose terminal colours (and accent, for the caret) the terminals use. It differs
    /// from `chrome` only for a light theme with "Keep terminals dark" on.
    public var terminalSource: ThemePalette
    public var terminal: TerminalPalette { terminalSource.terminal }

    public init(chrome: ThemePalette, terminalSource: ThemePalette) {
        self.chrome = chrome
        self.terminalSource = terminalSource
    }
}

public enum ThemeResolver {
    public static func resolve(_ prefs: AppearancePrefs, systemIsDark: Bool) -> ResolvedTheme {
        let dark = ThemeCatalog.palette(id: prefs.darkThemeID, dark: true)
        let light = ThemeCatalog.palette(id: prefs.lightThemeID, dark: false)
        let useDark: Bool = switch prefs.mode {
        case .dark: true
        case .light: false
        case .system: systemIsDark
        }
        if useDark { return ResolvedTheme(chrome: dark, terminalSource: dark) }
        return ResolvedTheme(chrome: light, terminalSource: prefs.keepTerminalsDark ? dark : light)
    }
}
