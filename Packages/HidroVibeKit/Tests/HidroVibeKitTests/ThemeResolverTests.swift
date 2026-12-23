import Testing
@testable import HidroVibeKit

@Suite("ThemeResolver")
struct ThemeResolverTests {
    struct Case: Sendable {
        let mode: AppearanceMode
        let systemDark: Bool
        let keepDark: Bool
        let chrome: String
        let terminal: String
    }

    /// With Forest as the dark theme and Paper as the light one.
    static let table: [Case] = [
        Case(mode: .dark, systemDark: false, keepDark: false, chrome: "forest", terminal: "forest"),
        Case(mode: .dark, systemDark: true, keepDark: true, chrome: "forest", terminal: "forest"),
        Case(mode: .light, systemDark: true, keepDark: false, chrome: "paper", terminal: "paper"),
        Case(mode: .light, systemDark: false, keepDark: true, chrome: "paper", terminal: "forest"),
        Case(mode: .system, systemDark: true, keepDark: false, chrome: "forest", terminal: "forest"),
        Case(mode: .system, systemDark: true, keepDark: true, chrome: "forest", terminal: "forest"),
        Case(mode: .system, systemDark: false, keepDark: false, chrome: "paper", terminal: "paper"),
        Case(mode: .system, systemDark: false, keepDark: true, chrome: "paper", terminal: "forest"),
    ]

    @Test(arguments: table)
    func followsTheSpecTable(_ c: Case) {
        var prefs = AppearancePrefs()
        prefs.mode = c.mode
        prefs.darkThemeID = "forest"
        prefs.lightThemeID = "paper"
        prefs.keepTerminalsDark = c.keepDark
        let resolved = ThemeResolver.resolve(prefs, systemIsDark: c.systemDark)
        #expect(resolved.chrome.id == c.chrome)
        #expect(resolved.terminalSource.id == c.terminal)
        #expect(resolved.terminal == resolved.terminalSource.terminal)
    }

    @Test func defaultsResolveToHidrogenOneDark() {
        let resolved = ThemeResolver.resolve(AppearancePrefs(), systemIsDark: false)
        #expect(resolved.chrome.id == "hidrogenone-dark")
        #expect(resolved.terminalSource.id == "hidrogenone-dark")
    }
}
