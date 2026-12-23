import SwiftUI
import HidroVibeKit

@main
struct HidroVibeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel
    @State private var updates = UpdateController()
    @State private var onboarding: OnboardingModel
    @State private var notes: NotesModel

    init() {
        UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true])
        let model = AppModel()
        _model = State(initialValue: model)
        _onboarding = State(initialValue: OnboardingModel(dataRoot: model.store.root))
        _notes = State(initialValue: NotesModel(root: model.store.root))
    }

    /// The board on screen: menu shortcuts act on it, never on a hidden one.
    private var activeModel: AppModel { onboarding.practice?.model ?? model }

    var body: some Scene {
        // One window: the model owns a single BoardController, whose scroll view can live in
        // only one window (a WindowGroup's second window would steal the board).
        Window("Hektro", id: "main") {
            RootView(model: model, onboarding: onboarding, notes: notes)
                .frame(minWidth: 900, minHeight: 600)
                .environment(updates)
                .onAppear { [model] in
                    delegate.model = model
                    delegate.onboarding = onboarding
                    delegate.updates = updates
                    delegate.notes = notes
                    notes.board = model.board
                    notes.restore(defaults: AppSettings.defaults)
                    updates.consoleStates = { [weak model] in model?.consoleStates() ?? [] }
                    model.bootstrap()
                    if !model.isHandingOver { onboarding.start(app: model) }
                    SpikeHarness.run(on: model.board)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updates.checkForUpdates() }
                    .disabled(!updates.isEnabled || !updates.canCheckForUpdates)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Claude Console") { activeModel.spawn(.claude, permission: nil) }
                    .keyboardShortcut("n")
                    .disabled(activeModel.projectPath == nil || onboarding.screen != nil)
            }
            CommandGroup(after: .help) {
                Button("Show Welcome Again") { onboarding.showWelcome() }.disabled(onboarding.practice != nil)
                Button("Check Agents…") { onboarding.showAgents() }.disabled(onboarding.practice != nil)
                Button("Open Practice Board") { onboarding.openPractice(from: .help) }
                    .disabled(onboarding.practice != nil)
                Divider()
                Button("Reset Tips") { onboarding.resetTips() }
            }
            CommandMenu("Board") {
                Button("Zoom In") { activeModel.zoom(by: 1.25) }.keyboardShortcut("=").disabled(onboarding.screen != nil)
                Button("Zoom Out") { activeModel.zoom(by: 0.8) }.keyboardShortcut("-").disabled(onboarding.screen != nil)
                Button("Actual Size") { activeModel.resetZoom() }.keyboardShortcut("0").disabled(onboarding.screen != nil)
                Button("Fit All") { activeModel.fitAll() }.keyboardShortcut("1").disabled(onboarding.screen != nil)
                Button("Arrange in Grid") { activeModel.arrangeInGrid() }.keyboardShortcut("2").disabled(onboarding.screen != nil)
                Button("Match Selected Size") { activeModel.matchSelectedSize() }.keyboardShortcut("i").disabled(onboarding.screen != nil)
                Divider()
                // The panel shows only on a real project board, so the toggle is off everywhere else.
                Button("Notes") { notes.toggle() }.keyboardShortcut("4")
                    .disabled(onboarding.screen != nil || onboarding.practice != nil || model.projectPath == nil)
            }
        }
        Settings {
            SettingsView(onboarding: onboarding, claudeAccounts: model.claudeAccounts,
                         searchPath: { [model] in await model.loginSearchPath() })
                .environment(updates)
        }
    }
}
