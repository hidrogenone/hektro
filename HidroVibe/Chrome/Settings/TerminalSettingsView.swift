import HidroVibeKit
import SwiftUI

struct TerminalSettingsView: View {
    private let store = ThemeStore.shared
    /// Enumerated once when the pane appears (`.task`), not on every rebuild of the view.
    @State private var fonts: [TerminalFontChoice] = []

    var body: some View {
        Form {
            Section {
                TerminalPreviewView()
                    .frame(height: previewHeight)
                    // The inset is the terminal's own background, so glyphs never touch the border.
                    .padding(8)
                    .background(Color(nsColor: Theme.terminalBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairlineColor))
                    .accessibilityIdentifier("terminal-preview")
            }
            Section {
                Picker("Font", selection: store.binding(\.terminal.fontName)) {
                    Text("Default (JetBrains Mono or SF Mono)").tag(String?.none)
                    if let missingFont { Text("\(missingFont) (missing)").tag(Optional(missingFont)) }
                    ForEach(fonts) { Text($0.displayName).tag(Optional($0.postScriptName)) }
                }
                LabeledContent("Size") {
                    HStack {
                        Text("\(Int(store.prefs.terminal.fontSize)) pt").monospacedDigit()
                        Stepper("Size", value: store.binding(\.terminal.fontSize), in: TerminalPrefs.fontSizeRange, step: 1)
                            .labelsHidden()
                    }
                }
                LabeledContent("Line spacing") {
                    HStack {
                        Slider(value: store.binding(\.terminal.lineSpacing), in: TerminalPrefs.lineSpacingRange, step: 0.05)
                            .frame(width: 160)
                        Text(String(format: "%.2f×", store.prefs.terminal.lineSpacing))
                            .monospacedDigit().frame(width: 48, alignment: .trailing)
                    }
                }
                Picker("Cursor", selection: store.binding(\.terminal.cursor)) {
                    ForEach(CursorShape.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                SettingsToggle("Blinking cursor", isOn: store.binding(\.terminal.cursorBlink))
            }
            Section {
                Picker(selection: store.binding(\.terminal.scrollback)) {
                    ForEach(TerminalPrefs.scrollbackChoices, id: \.self) { Text("\($0.formatted()) lines").tag($0) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Scrollback")
                        Text("Applies to new consoles.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                SettingsToggle("Option key acts as Meta",
                               subtitle: "On: Option+B and Option+F jump by word. Off: Option types characters such as ∑ and ø.",
                               isOn: store.binding(\.terminal.optionAsMeta))
                Picker("Bell", selection: store.binding(\.terminal.bell)) {
                    ForEach(BellStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
        .formStyle(.grouped)
        .task { fonts = TerminalFonts.available() }
    }

    /// Whole rows of the sample at the chosen size and spacing: all six up to 300 pt, so ~5-6 rows
    /// still show at 24 pt × 1.6. The row is SwiftTerm's cell height (ascent + descent + leading,
    /// times the line spacing, rounded up), so no half row is cut off.
    private var previewHeight: CGFloat {
        let font = store.terminalAppearance.font
        let row = ((font.ascender - font.descender + font.leading) * CGFloat(store.prefs.terminal.lineSpacing)).rounded(.up)
        let rows = max(1, min(6, Int(300 / row)))
        return row * CGFloat(rows) + 2
    }

    /// A stored font that is no longer installed stays visible instead of silently changing.
    /// Nothing is "missing" before the list has loaded.
    private var missingFont: String? {
        guard !fonts.isEmpty, let name = store.prefs.terminal.fontName,
              !fonts.contains(where: { $0.postScriptName == name }) else { return nil }
        return name
    }
}
