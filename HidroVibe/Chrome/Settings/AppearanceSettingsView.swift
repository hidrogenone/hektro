import HidroVibeKit
import SwiftUI

struct AppearanceSettingsView: View {
    private let store = ThemeStore.shared

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: store.binding(\.appearance.mode)) {
                    ForEach(AppearanceMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("appearance-mode")
            }
            Section("Dark theme") {
                ThemeTileRow(themes: ThemeCatalog.dark, selection: store.binding(\.appearance.darkThemeID))
            }
            Section("Light theme") {
                ThemeTileRow(themes: ThemeCatalog.light, selection: store.binding(\.appearance.lightThemeID))
            }
            Section {
                SettingsToggle("Keep terminals dark",
                               subtitle: "Use the dark theme's terminal colours even in a light theme.",
                               isOn: store.binding(\.appearance.keepTerminalsDark))
                if !store.resolved.terminalSource.isDark {
                    Text("Using a light terminal? In Claude Code run /theme and pick a light theme.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("light-terminal-hint")
                }
            }
        }
        .formStyle(.grouped)
    }
}
