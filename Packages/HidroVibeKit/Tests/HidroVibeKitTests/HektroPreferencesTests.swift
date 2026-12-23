import CoreGraphics
import Foundation
import Testing
@testable import HidroVibeKit

@Suite("HektroPreferences", .serialized)
struct HektroPreferencesTests {
    func freshDefaults() -> UserDefaults {
        let name = "hektro-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func defaultsAreTodaysApp() {
        let p = HektroPreferences.load(from: freshDefaults())
        #expect(p.appearance.mode == .dark)
        #expect(p.appearance.darkThemeID == "hidrogenone-dark")
        #expect(p.appearance.lightThemeID == "hidrogenone-light")
        #expect(!p.appearance.keepTerminalsDark)
        #expect(p.terminal.fontName == nil)
        #expect(p.terminal.fontSize == 12)
        #expect(p.terminal.lineSpacing == 1)
        #expect(p.terminal.cursor == .block)
        #expect(p.terminal.cursorBlink)
        #expect(p.terminal.scrollback == 10_000)
        #expect(p.terminal.optionAsMeta)
        #expect(p.terminal.bell == .flash)
        #expect(p.board.background == .dots)
        #expect(p.board.snapToGrid) // the app always snapped to BoardGrid before the setting existed
        #expect(p.board.cardSize == .medium)
        #expect(p.board.corners == .rounded)
        #expect(!p.board.shadows)
        #expect(!p.board.dimIdleCards)
        #expect(p.board.transparency == 0)
    }

    @Test func roundTrip() {
        let defaults = freshDefaults()
        var p = HektroPreferences()
        p.appearance.mode = .system
        p.appearance.darkThemeID = "forest"
        p.appearance.lightThemeID = "paper"
        p.appearance.keepTerminalsDark = true
        p.terminal.fontName = "Menlo-Regular"
        p.terminal.fontSize = 15
        p.terminal.lineSpacing = 1.25
        p.terminal.cursor = .underline
        p.terminal.cursorBlink = false
        p.terminal.scrollback = 50_000
        p.terminal.optionAsMeta = false
        p.terminal.bell = .sound
        p.board.background = .grid
        p.board.snapToGrid = false
        p.board.cardSize = .large
        p.board.corners = .square
        p.board.shadows = true
        p.board.dimIdleCards = true
        p.board.transparency = 0.3
        p.save(to: defaults)
        #expect(HektroPreferences.load(from: defaults) == p)
    }

    @Test func clearingTheFontRemovesItsKey() {
        let defaults = freshDefaults()
        var p = HektroPreferences()
        p.terminal.fontName = "Menlo-Regular"
        p.save(to: defaults)
        p.terminal.fontName = nil
        p.save(to: defaults)
        #expect(defaults.object(forKey: HektroPreferences.Key.fontName) == nil)
    }

    @Test func unknownValuesFallBackAndNumbersAreClamped() {
        let defaults = freshDefaults()
        defaults.set("sepia", forKey: "appearance.mode")
        defaults.set("no-such-theme", forKey: "appearance.darkTheme")
        defaults.set("midnight", forKey: "appearance.lightTheme") // a dark theme in the light slot
        defaults.set(99.0, forKey: "terminal.fontSize")
        defaults.set(0.2, forKey: "terminal.lineSpacing")
        defaults.set(12_345, forKey: "terminal.scrollback")
        defaults.set("wavy", forKey: "terminal.cursor")
        defaults.set(0.9, forKey: "board.transparency")
        defaults.set("huge", forKey: "board.cardSize")
        let p = HektroPreferences.load(from: defaults)
        #expect(p.appearance.mode == .dark)
        #expect(p.appearance.darkThemeID == "hidrogenone-dark")
        #expect(p.appearance.lightThemeID == "hidrogenone-light")
        #expect(p.terminal.fontSize == 24)
        #expect(p.terminal.lineSpacing == 1)
        #expect(p.terminal.scrollback == 10_000) // nearest allowed choice
        #expect(p.terminal.cursor == .block)
        #expect(p.board.transparency == 0.5)
        #expect(p.board.cardSize == .medium)
    }

    @Test func wrongTypesFallBack() {
        let defaults = freshDefaults()
        defaults.set("big", forKey: "terminal.fontSize")
        defaults.set("no", forKey: "board.snapToGrid")
        defaults.set(42, forKey: "appearance.mode")
        defaults.set("", forKey: "terminal.fontName")
        let p = HektroPreferences.load(from: defaults)
        #expect(p.terminal.fontSize == 12)
        #expect(p.board.snapToGrid) // "no" is a string, not a Bool: the default stays
        #expect(p.appearance.mode == .dark)
        #expect(p.terminal.fontName == nil)
    }

    @Test func loadingNeverWrites() {
        let defaults = freshDefaults()
        _ = HektroPreferences.load(from: defaults)
        #expect(HektroPreferences.Key.all.allSatisfy { defaults.object(forKey: $0) == nil })
    }

    @Test func presetSizesAndCorners() {
        #expect(CardSizePreset.small.size == CGSize(width: 480, height: 320))
        #expect(CardSizePreset.medium.size == CardGeometry.defaultSize)
        #expect(CardSizePreset.large.size == CGSize(width: 840, height: 540))
        #expect(CardCorners.square.radius == 4)
        #expect(CardCorners.rounded.radius == 14)
        #expect(CardCorners.round.radius == 22)
    }

    @Test func realRunsUseTheStandardDefaults() {
        #expect(PreferencesStorage.defaults(environment: [:]) === UserDefaults.standard)
        #expect(PreferencesStorage.defaults(environment: ["HV_DATA_DIR": ""]) === UserDefaults.standard)
    }

    @Test func isolatedRunsGetAWipedSuiteSeededFromHVPrefs() {
        let first = PreferencesStorage.defaults(environment: ["HV_DATA_DIR": "/tmp/hv-test"])
        first.set("graphite", forKey: "appearance.darkTheme")
        let second = PreferencesStorage.defaults(environment: [
            "HV_DATA_DIR": "/tmp/hv-test",
            "HV_PREFS": "appearance.mode=light,board.transparency=0.3,board.snapToGrid=false,appearance.lightTheme=paper",
        ])
        defer { second.removePersistentDomain(forName: PreferencesStorage.isolatedSuiteName) }
        #expect(second !== UserDefaults.standard)
        #expect(second.object(forKey: "appearance.darkTheme") == nil, "each isolated launch starts from defaults")
        let p = HektroPreferences.load(from: second)
        #expect(p.appearance.mode == .light)
        #expect(p.appearance.lightThemeID == "paper")
        #expect(p.board.transparency == 0.3)
        #expect(!p.board.snapToGrid)
    }

    @Test func otherReadersSeeTheSameStoreWithoutWipingIt() {
        #expect(PreferencesStorage.suite(environment: [:]) === UserDefaults.standard)
        let seeded = PreferencesStorage.defaults(environment: ["HV_DATA_DIR": "/tmp/hv-test", "HV_PREFS": "allowClaudeBypass=true"])
        defer { seeded.removePersistentDomain(forName: PreferencesStorage.isolatedSuiteName) }
        let reader = PreferencesStorage.suite(environment: ["HV_DATA_DIR": "/tmp/hv-test"])
        #expect(reader !== UserDefaults.standard)
        #expect(reader.bool(forKey: "allowClaudeBypass"))
        #expect(PreferencesStorage.suite(environment: ["HV_DATA_DIR": "/tmp/hv-test"]).bool(forKey: "allowClaudeBypass"), "no wipe")
    }

    @Test func seedParsesBooleansNumbersAndStrings() {
        let defaults = freshDefaults()
        PreferencesStorage.seed(defaults, with: "appearance.mode=light,board.shadows=true,terminal.fontSize=16,appearance.lightTheme=paper,broken,=x")
        let p = HektroPreferences.load(from: defaults)
        #expect(p.appearance.mode == .light)
        #expect(p.board.shadows)
        #expect(p.terminal.fontSize == 16)
        #expect(p.appearance.lightThemeID == "paper")
        #expect(defaults.object(forKey: "broken") == nil)
    }

    @Test func booleansAndNumbersAreNotInterchangeable() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: "board.transparency")
        defaults.set(true, forKey: "terminal.fontSize")
        defaults.set(true, forKey: "terminal.scrollback")
        defaults.set(0.0, forKey: "board.snapToGrid") // a number 0 must not read as false
        let p = HektroPreferences.load(from: defaults)
        #expect(p.board.transparency == 0)
        #expect(p.terminal.fontSize == 12)
        #expect(p.terminal.scrollback == 10_000)
        #expect(p.board.snapToGrid)
    }
}
