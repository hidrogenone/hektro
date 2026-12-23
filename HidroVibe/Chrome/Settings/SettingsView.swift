import SwiftUI

/// Settings window: a sidebar of panes, like System Settings.
struct SettingsView: View {
    let onboarding: OnboardingModel
    let claudeAccounts: ClaudeAccountsModel
    let searchPath: @MainActor () async -> String
    enum Pane: String, CaseIterable, Identifiable {
        case appearance, terminal, board, agents, updates
        var id: String { rawValue }
        var title: String {
            switch self {
            case .appearance: "Appearance"
            case .terminal: "Terminal"
            case .board: "Board"
            case .agents: "Agents"
            case .updates: "Updates"
            }
        }
        var symbol: String {
            switch self {
            case .appearance: "circle.lefthalf.filled"
            case .terminal: "terminal"
            case .board: "square.grid.3x3"
            case .agents: "sparkles"
            case .updates: "arrow.down.circle"
            }
        }
        var tint: Color {
            switch self {
            case .appearance: .indigo
            case .terminal: Color.gray // theme-audit: allow (pane icon tints are fixed, like System Settings)
            case .board: .teal
            case .agents: .orange
            case .updates: .blue
            }
        }
    }

    static let lastPaneKey = "settings.lastPane"
    @State private var pane: Pane = Pane(rawValue: ThemeStore.shared.defaults.string(forKey: Self.lastPaneKey) ?? "") ?? .appearance

    var body: some View {
        NavigationSplitView {
            SettingsSidebar(selection: $pane)
                .navigationSplitViewColumnWidth(170)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            switch pane {
            case .appearance: AppearanceSettingsView()
            case .terminal: TerminalSettingsView()
            case .board: BoardSettingsView()
            case .agents: AgentsSettingsView(onboarding: onboarding, claudeAccounts: claudeAccounts, searchPath: searchPath)
            case .updates: UpdatesSettingsView()
            }
        }
        .frame(width: 720, height: 540)
        .tint(Theme.accentColor)
        .onChange(of: pane) { _, new in ThemeStore.shared.defaults.set(new.rawValue, forKey: Self.lastPaneKey) }
        // The Agents toggles' @AppStorage: the isolated suite in an HV_DATA_DIR run (never the user's settings).
        .defaultAppStorage(ThemeStore.shared.defaults)
    }
}

/// The pane list, drawn by hand so the selected row is the theme's accent (a `List` sidebar always
/// uses the system accent). Click a row, or focus the list and use the up and down arrows; each row
/// is a button VoiceOver reads as selected or not.
private struct SettingsSidebar: View {
    @Binding var selection: SettingsView.Pane

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsView.Pane.allCases) { pane in
                SettingsSidebarRow(pane: pane, isSelected: pane == selection) { selection = pane }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .focusable()
        .focusEffectDisabled()
        .onMoveCommand { direction in
            let panes = SettingsView.Pane.allCases
            guard let index = panes.firstIndex(of: selection) else { return }
            switch direction {
            case .up where index > panes.startIndex: selection = panes[index - 1]
            case .down where index < panes.endIndex - 1: selection = panes[index + 1]
            default: break
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings panes")
    }
}

private struct SettingsSidebarRow: View {
    let pane: SettingsView.Pane
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                // On the accent row the tile turns to onAccent with an accent glyph, so the icon keeps
                // its contrast instead of a coloured tile washing out on a coloured row.
                Image(systemName: pane.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isSelected ? Theme.accentColor : .white) // theme-audit: allow (white glyph on coloured pane icon)
                    .frame(width: 20, height: 20)
                    .background(isSelected ? Theme.onAccentColor : pane.tint, in: RoundedRectangle(cornerRadius: 5))
                Text(pane.title)
                    .foregroundStyle(isSelected ? Theme.onAccentColor : Color.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(isSelected ? Theme.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings-pane-\(pane.rawValue)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
