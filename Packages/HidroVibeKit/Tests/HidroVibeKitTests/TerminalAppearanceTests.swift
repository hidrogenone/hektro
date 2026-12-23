import AppKit
import Testing
@testable import HidroVibeKit

@MainActor
@Suite("TerminalAppearance", .serialized)
struct TerminalAppearanceTests {
    func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB)!
        return String(format: "#%02x%02x%02x", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }

    func appearance(mode: AppearanceMode = .dark, keepDark: Bool = false,
                    _ edit: (inout TerminalPrefs) -> Void = { _ in }) -> TerminalAppearance {
        var appearancePrefs = AppearancePrefs()
        appearancePrefs.mode = mode
        appearancePrefs.keepTerminalsDark = keepDark
        var terminalPrefs = TerminalPrefs()
        edit(&terminalPrefs)
        return TerminalAppearance(resolved: ThemeResolver.resolve(appearancePrefs, systemIsDark: true), prefs: terminalPrefs)
    }

    /// Feeds a query the program would send and returns what the terminal answers.
    func reply(to query: String, on host: TerminalHost) async throws -> String {
        let sent = Box<[UInt8]>([])
        host.onInput = { sent.value.append(contentsOf: $0) }
        host.feed(Array(query.utf8)[...])
        try await eventuallyMain { !sent.value.isEmpty }
        try await Task.sleep(for: .milliseconds(50))
        return String(decoding: sent.value, as: UTF8.self)
    }

    @Test func standardIsTodaysTerminal() {
        let a = TerminalAppearance.standard
        #expect(a.palette == ThemeCatalog.palette(id: "hidrogenone-dark", dark: true).terminal)
        #expect(a.caret == RGB(0x9b6fd6))
        #expect(a.isDark)
        #expect(a.fontName == nil)
        #expect(a.fontSize == 12)
        #expect(a.lineSpacing == 1)
        #expect(a.cursorStyle == .blinkBlock)
        #expect(a.optionAsMeta)
    }

    @Test func appliesColoursFontSpacingAndKeys() {
        let host = TerminalHost()
        let light = appearance(mode: .light) { $0.fontSize = 15; $0.lineSpacing = 1.2; $0.optionAsMeta = false }
        host.apply(light)
        #expect(hex(host.view.nativeBackgroundColor) == "#fbfbfd")
        #expect(hex(host.view.nativeForegroundColor) == "#1d1d1f")
        #expect(hex(host.view.caretColor) == "#7227b8")
        #expect(host.view.font.pointSize == 15)
        #expect(host.view.lineSpacing == 1.2)
        #expect(host.view.optionAsMetaKey == false)
        #expect(host.appearance == light)
    }

    @Test func installsTheThemesAnsiColours() async throws {
        let host = TerminalHost()
        host.apply(appearance(mode: .light))
        // OSC 4 query for colour 1 (red). HidrogenONE Light red is #c9343a.
        #expect(try await reply(to: "\u{1b}]4;1;?\u{1b}\\", on: host).contains("4;1;rgb:c9c9/3434/3a3a"))
    }

    @Test func cursorStyleIsWhatProgramsSee() async throws {
        let host = TerminalHost()
        host.apply(appearance { $0.cursor = .bar; $0.cursorBlink = false })
        // DECRQSS for DECSCUSR; 6 = steady bar.
        #expect(try await reply(to: "\u{1b}P$q q\u{1b}\\", on: host).contains("6 q"))
    }

    @Test func tellsProgramsWhetherTheTerminalIsLightOrDark() async throws {
        let host = TerminalHost()
        host.apply(appearance(mode: .light))
        #expect(try await reply(to: "\u{1b}[?996n", on: host).contains("?997;2n"))
        host.apply(appearance(mode: .dark))
        #expect(try await reply(to: "\u{1b}[?996n", on: host).contains("?997;1n"))
        host.apply(appearance(mode: .light, keepDark: true))
        #expect(try await reply(to: "\u{1b}[?996n", on: host).contains("?997;1n"))
    }

    /// A program that subscribed with CSI ? 2031 h hears CSI ? 997 n only when light/dark flips: a
    /// font, cursor or same-mode colour change must not send it an unsolicited report.
    @Test func reportsTheColourSchemeOnlyWhenLightOrDarkFlips() async throws {
        let host = TerminalHost()
        host.apply(.standard)
        // Subscribe, and wait for the answer to a query so the subscription has been processed.
        #expect(try await reply(to: "\u{1b}[?2031h\u{1b}[?996n", on: host).contains("?997;1n"))
        let sent = Box<[UInt8]>([])
        host.onInput = { sent.value.append(contentsOf: $0) }
        host.apply(appearance { $0.fontSize = 16; $0.cursor = .bar })
        var graphite = AppearancePrefs()
        graphite.darkThemeID = "graphite"
        host.apply(TerminalAppearance(resolved: ThemeResolver.resolve(graphite, systemIsDark: true), prefs: TerminalPrefs()))
        try await Task.sleep(for: .milliseconds(150))
        #expect(!String(decoding: sent.value, as: UTF8.self).contains("997"))
        host.apply(appearance(mode: .light))
        try await eventuallyMain { String(decoding: sent.value, as: UTF8.self).contains("?997;2n") }
    }

    @Test func onlyFontSizeAndLineSpacingRegrid() {
        let base = appearance()
        #expect(base.regrids(to: appearance { $0.fontSize = 13 }))
        #expect(base.regrids(to: appearance { $0.lineSpacing = 1.2 }))
        #expect(base.regrids(to: appearance { $0.fontName = "Menlo-Regular" }))
        #expect(!base.regrids(to: appearance(mode: .light)))
        #expect(!base.regrids(to: appearance { $0.cursor = .underline; $0.cursorBlink = false; $0.optionAsMeta = false }))
    }

    @Test func keepTerminalsDarkUsesTheDarkThemesTerminalAndCaret() {
        let a = appearance(mode: .light, keepDark: true)
        #expect(a.palette.background == RGB(0x161618))
        #expect(a.caret == RGB(0x9b6fd6))
        #expect(a.isDark)
    }

    @Test func biggerFontShrinksTheGridAndReportsTheNewSize() async throws {
        let host = TerminalHost()
        host.view.frame = CGRect(x: 0, y: 0, width: 640, height: 400)
        host.apply(.standard)
        let before = host.view.terminalDimensions.cols
        let sizes = Box<[PTYSize]>([])
        host.onResize = { sizes.value.append($0) }
        host.apply(appearance { $0.fontSize = 20 })
        try await eventuallyMain { !sizes.value.isEmpty }
        #expect(Int(sizes.value.last!.cols) < before)
    }

    @Test func applyingTheSameAppearanceAgainDoesNothing() async throws {
        let host = TerminalHost()
        host.view.frame = CGRect(x: 0, y: 0, width: 640, height: 400)
        host.apply(.standard)
        let resizes = Box<Int>(0)
        host.onResize = { _ in resizes.value += 1 }
        host.apply(.standard)
        try await Task.sleep(for: .milliseconds(100))
        #expect(resizes.value == 0)
    }

    /// A console made with the user's font and cursor: the first apply re-grids nothing, and a
    /// program's CSI 0 SP q ("default cursor") brings back the user's cursor, not SwiftTerm's block.
    @Test func consoleMadeWithTheUsersLookKeepsItsGridAndDefaultCursor() async throws {
        let look = appearance { $0.fontSize = 15; $0.cursor = .bar; $0.cursorBlink = false }
        let host = TerminalHost(font: look.font, scrollback: 1_000, cursorStyle: look.cursorStyle)
        host.view.frame = CGRect(x: 0, y: 0, width: 640, height: 400)
        let resizes = Box<Int>(0)
        host.onResize = { _ in resizes.value += 1 }
        host.apply(look)
        try await Task.sleep(for: .milliseconds(100))
        #expect(resizes.value == 0)
        // A program sets a steady block, then asks for the default back; DECRQSS reports 6 = steady bar.
        #expect(try await reply(to: "\u{1b}[2 q\u{1b}[0 q\u{1b}P$q q\u{1b}\\", on: host).contains("6 q"))
    }

    @Test func missingFontFallsBackToTheDefaultFont() {
        let a = appearance { $0.fontName = "NoSuchFont-Regular"; $0.fontSize = 14 }
        #expect(a.font == TerminalHost.defaultFont(size: 14))
    }

    @Test func reappliesTheFontWhenTheViewDrifted() {
        let host = TerminalHost()
        host.apply(.standard)
        host.view.font = NSFont.monospacedSystemFont(ofSize: 20, weight: .regular)
        host.apply(.standard)
        #expect(host.view.font == TerminalAppearance.standard.font)
    }
}
