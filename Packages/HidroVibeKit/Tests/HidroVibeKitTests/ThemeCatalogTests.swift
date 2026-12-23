import Testing
@testable import HidroVibeKit

@Suite("ThemeCatalog")
struct ThemeCatalogTests {
    @Test func fiveDarkAndThreeLightThemesWithStableIDs() {
        #expect(ThemeCatalog.dark.map(\.id) == ["hidrogenone-dark", "midnight", "graphite", "forest", "high-contrast"])
        #expect(ThemeCatalog.light.map(\.id) == ["hidrogenone-light", "paper", "daylight"])
        #expect(Set(ThemeCatalog.all.map(\.id)).count == ThemeCatalog.all.count)
        #expect(ThemeCatalog.dark.allSatisfy { $0.isDark })
        #expect(!ThemeCatalog.light.contains(where: { $0.isDark }))
    }

    @Test func hidrogenOneDarkIsTodaysLook() {
        let p = ThemeCatalog.palette(id: "hidrogenone-dark", dark: true)
        #expect(p.canvas == RGB(0x1d1d1f))
        #expect(p.gridDot == RGB(0x2c2c30))
        #expect(p.card == RGB(0x26262a))
        #expect(p.hairline == RGB(0x37373d))
        #expect(p.accent == RGB(0x9b6fd6))
        #expect(p.brand == RGB(0x7227b8))
        #expect(p.text == RGB(0xf5f5f7))
        #expect(p.textDim == RGB(0xf5f5f7, alpha: 0.55))
        #expect(p.terminal.background == RGB(0x161618))
        #expect(p.terminal.foreground == RGB(0xf5f5f7))
    }

    @Test func unknownOrWrongSlotIDGivesTheSlotDefault() {
        #expect(ThemeCatalog.palette(id: "no-such-theme", dark: true).id == "hidrogenone-dark")
        #expect(ThemeCatalog.palette(id: nil, dark: false).id == "hidrogenone-light")
        #expect(ThemeCatalog.palette(id: "paper", dark: true).id == "hidrogenone-dark")
        #expect(ThemeCatalog.palette(id: "midnight", dark: false).id == "hidrogenone-light")
        #expect(ThemeCatalog.contains(id: "paper", dark: false))
        #expect(!ThemeCatalog.contains(id: "paper", dark: true))
    }

    @Test func contrastFormulaIsWCAG() {
        #expect(abs(RGB(0x000000).contrast(with: RGB(0xffffff)) - 21) < 0.001)
        #expect(abs(RGB(0x777777).contrast(with: RGB(0xffffff)) - 4.48) < 0.01)
        #expect(RGB(0x123456).contrast(with: RGB(0x123456)) == 1)
    }

    /// Never lower a threshold to make a palette pass; fix the palette.
    @Test(arguments: ThemeCatalog.all)
    func isReadable(_ p: ThemePalette) {
        let textMinimum = p.id == "high-contrast" ? 7.0 : 4.5
        #expect(p.text.contrast(with: p.canvas) >= textMinimum, "text on canvas")
        #expect(p.text.contrast(with: p.card) >= textMinimum, "text on card")
        #expect(p.terminal.foreground.contrast(with: p.terminal.background) >= textMinimum, "terminal text")
        let marks: [(String, RGB)] = [("accent", p.accent), ("needsYou", p.needsYou), ("error", p.error),
                                      ("live", p.live), ("claude", p.claude), ("codex", p.codex)]
        for (name, colour) in marks {
            #expect(colour.contrast(with: p.card) >= 3, "\(name) on card")
        }
        #expect(p.onBrand.contrast(with: p.brand) >= 4.5, "onBrand on brand")
        #expect(p.onAccent.contrast(with: p.accent) >= 3, "onAccent on accent")
        #expect(p.terminal.ansi.count == 16)
        guard p.terminal.ansi.count == 16 else { return }
        for index in Array(1...6) + Array(9...14) {
            #expect(p.terminal.ansi[index].contrast(with: p.terminal.background) >= 3, "ANSI \(index)")
        }
        for index in p.isDark ? [7, 15] : [0] {
            #expect(p.terminal.ansi[index].contrast(with: p.terminal.background) >= 4.5, "ANSI \(index)")
        }
    }
}
