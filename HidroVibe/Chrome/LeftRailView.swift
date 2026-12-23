import SwiftUI
import HidroVibeKit

struct LeftRailView: View {
    let model: AppModel
    @AppStorage(AppSettings.allowClaudeBypassKey) private var allowClaudeBypass = false
    @AppStorage(AppSettings.allowCodexYoloKey) private var allowCodexYolo = false

    @ViewBuilder
    private func claudeModes(_ account: ClaudeAccountSelection) -> some View {
        Button("Default") { model.spawn(.claude, permission: nil, claudeAccount: account) }
        Button("Accept edits") { model.spawn(.claude, permission: .acceptEdits, claudeAccount: account) }
        Button("Plan") { model.spawn(.claude, permission: .plan, claudeAccount: account) }
        Button("Auto") { model.spawn(.claude, permission: .auto, claudeAccount: account) }
        if allowClaudeBypass { Button("Bypass permissions") { model.spawn(.claude, permission: .bypassPermissions, claudeAccount: account) } }
    }

    var body: some View {
        VStack(spacing: 10) {
            Circle().fill(Theme.accentColor).frame(width: 30, height: 30)
                .overlay(Image(systemName: "cursorarrow").foregroundStyle(Theme.onAccentColor))
                .railTip(.select)
            Menu {
                if model.claudeAccounts.hasAccounts {
                    Menu("Claude Code") {
                        ForEach(model.claudeAccounts.allChoices) { choice in
                            Menu(choice.accountId == model.claudeAccounts.defaultAccountId ? "\(choice.name) (default)" : choice.name) {
                                claudeModes(.specific(choice.accountId))
                            }
                        }
                    }
                } else {
                    Menu("Claude Code") { claudeModes(.defaultAccount) }
                }
                if allowCodexYolo {
                    Menu("Codex") {
                        Button("Default") { model.spawn(.codex, permission: nil) }
                        Button("YOLO") { model.spawn(.codex, permission: .bypassPermissions) }
                    }
                } else {
                    Button("Codex") { model.spawn(.codex, permission: nil) }
                }
                Button("Terminal") { model.spawn(.zsh, permission: nil) }
            } label: {
                Image(systemName: "sun.max.fill").foregroundStyle(Theme.accentColor)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 30, height: 30)
            .railTip(.newConsole)
            .accessibilityIdentifier("rail-new-console")
            Divider().frame(width: 20)
            Button { model.fitAll() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                .buttonStyle(.plain).frame(width: 30, height: 30).railTip(.fitAll)
            Button { model.arrangeInGrid() } label: { Image(systemName: "square.grid.2x2") }
                .buttonStyle(.plain).frame(width: 30, height: 30).railTip(.arrange)
                .accessibilityIdentifier("rail-arrange")
            Divider().frame(width: 20)
            if !model.isPractice {
            Button { model.fleet.composerOpen.toggle() } label: { Image(systemName: "person.3.fill") }
                .buttonStyle(.plain).frame(width: 30, height: 30).railTip(.team)
                .accessibilityIdentifier("rail-team")
                .popover(isPresented: Binding(get: { model.fleet.composerOpen }, set: { model.fleet.composerOpen = $0 }),
                         arrowEdge: .trailing) { TeamComposerView(model: model) }
            Button { model.addOrchestrator() } label: { Image(systemName: "point.3.connected.trianglepath.dotted") }
                .buttonStyle(.plain).frame(width: 30, height: 30).railTip(.orchestrator)
                .accessibilityIdentifier("rail-orchestrator")
            Button { model.fleet.mapOpen = true } label: { Image(systemName: "map") }
                .buttonStyle(.plain).frame(width: 30, height: 30).railTip(.map).accessibilityIdentifier("rail-map")
            Button { model.fleet.loopsOpen = true } label: {
                Image(systemName: "repeat")
                    .foregroundStyle(model.fleet.enabledLoops > 0 ? Theme.accentColor : Theme.textColor)
                    .overlay(alignment: .topTrailing) {
                        if model.fleet.enabledLoops > 0 {
                            Text("\(model.fleet.enabledLoops)").font(.system(size: 8, weight: .bold)).padding(2)
                                .background(Theme.brandColor, in: Circle()).offset(x: 8, y: -8)
                        }
                    }
            }
            .buttonStyle(.plain).frame(width: 30, height: 30).railTip(.loops).accessibilityIdentifier("rail-loops")
            }
            Menu {
                Button("Pause all") { model.pauseAll() }
                Button("Resume all") { model.resumeAll() }
                if !model.isPractice { Menu("Presets") {
                    ForEach(model.presets) { preset in
                        Button("Deploy \(preset.name)") { model.deployPreset(preset) }
                    }
                    Divider()
                    Button("Save this board as a preset…") { model.saveBoardAsPreset() }
                }
                }
                Divider()
                Button("Stop all…", role: .destructive) { model.stopAll() }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 30, height: 30)
                .railTip(model.isPractice ? .morePractice : .more)
                .accessibilityIdentifier("rail-more")
        }
        .padding(8)
        .background(.ultraThinMaterial, in: Capsule())
        .foregroundStyle(Theme.textColor)
    }
}
