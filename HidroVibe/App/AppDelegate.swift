import AppKit
import HidroVibeKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    weak var updates: UpdateController?
    weak var onboarding: OnboardingModel?
    weak var notes: NotesModel?
    /// Asked when the note cannot be saved at quit; true quits anyway. Replaced in checks (an NSAlert cannot run there).
    var askToQuitAnyway: @MainActor (Error) -> Bool = AppDelegate.askToQuitWithUnsavedNotes

    func applicationDidFinishLaunching(_ notification: Notification) {
        scheduleThemeSwitchHook()
        // Test/dev hook: scripts/dev-shot.sh with HV_OPEN_SETTINGS=1 screenshots the Settings window.
        // The app-menu "Settings…" item is used because sendAction("showSettingsWindow:") reports success
        // but opens nothing in this single-Window app.
        if ProcessInfo.processInfo.environment["HV_OPEN_SETTINGS"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                NSApp.activate()
                if let menu = NSApp.mainMenu?.items.first?.submenu,
                   let item = menu.items.first(where: { $0.keyEquivalent == "," }) {
                    menu.performActionForItem(at: menu.index(of: item))
                }
            }
        }
    }

    /// Test/dev hook for scripts/dev-shot.sh: HV_SWITCH_THEME="<seconds>:<key=value,...>" changes those
    /// settings live, after that delay, through ThemeStore.update (same parsing as HV_PREFS:
    /// true/false → Bool, numbers → Double, else String). It proves live switching on consoles that
    /// already printed. Inert without the variable, and only in an isolated run (HV_DATA_DIR), so it
    /// can never write the user's real settings.
    private func scheduleThemeSwitchHook() {
        guard let spec = ProcessInfo.processInfo.environment["HV_SWITCH_THEME"],
              ThemeStore.shared.defaults !== UserDefaults.standard,
              let colon = spec.firstIndex(of: ":"), let delay = Double(spec[..<colon]) else { return }
        let pairs = String(spec[spec.index(after: colon)...])
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            let store = ThemeStore.shared
            PreferencesStorage.seed(store.defaults, with: pairs)
            store.update { $0 = HektroPreferences.load(from: store.defaults) }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // The note first: a Cancel here must leave every console running.
        if let notes, notes.quitDecision(askToQuitAnyway: askToQuitAnyway) == .terminateCancel {
            return .terminateCancel
        }
        let reply = model?.prepareToQuit(askingFirst: updates?.isRestartingToUpdate != true) ?? .terminateNow
        if reply == .terminateNow { onboarding?.closePracticeForQuit() } // the sandbox goes with the app
        return reply
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        ThemeStore.shared.start()
    }

    /// The note could not be saved at quit (a full disk, a read-only folder). Cancel is the default (Return and Esc);
    /// Quit Anyway takes a click. True for Quit Anyway.
    static func askToQuitWithUnsavedNotes(_ error: Error) -> Bool {
        AppModel.confirmDestructive("Notes could not be saved",
                                    informative: "\(error.localizedDescription)\n\nQuitting now loses the latest changes to the note.",
                                    ok: "Quit Anyway")
    }

    /// A last attempt at the note (applicationShouldTerminate already flushed it, or asked when that failed).
    func applicationWillTerminate(_ notification: Notification) {
        notes?.flush()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Coming back to the app re-reads the note.
    func applicationDidBecomeActive(_ notification: Notification) {
        // notes.txt may have changed while Hektro was in the background (an agent, another editor).
        notes?.refreshFromDisk()
    }
}
