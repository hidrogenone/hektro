import Testing
@testable import HidroVibeKit

@MainActor
@Suite("TerminalFonts")
struct TerminalFontsTests {
    @Test func offersMenloRegularButNotItsBoldOrItalic() {
        let names = TerminalFonts.available().map(\.postScriptName)
        #expect(names.contains("Menlo-Regular"))
        #expect(!names.contains("Menlo-Bold"))
        #expect(!names.contains("Menlo-Italic"))
    }

    @Test func sortedByDisplayNameWithoutDuplicates() {
        let names = TerminalFonts.available().map(\.displayName)
        #expect(names == names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        #expect(Set(names).count == names.count)
    }
}
