import AppKit
import HidroVibeKit
import Observation
import Sparkle

/// Owns Sparkle. Sparkle checks at launch and hourly and downloads in the
/// background; when a download is ready Hektro shows the top-bar pill instead of a pop-up and
/// asks before restarting over working agents. Debug builds have no feed and never start it.
@MainActor
@Observable
final class UpdateController: NSObject {
    nonisolated static let receiveBetaKey = "receiveBetaBuilds"

    private(set) var pill: UpdatePill = .hidden
    let isEnabled: Bool
    /// True only from Sparkle's "will relaunch" until the relaunch or an abort: the quit that
    /// follows skips the "agents are working" question, never the teardown.
    private(set) var isRestartingToUpdate = false
    /// Mirrors of the updater's KVO properties, for the menu and Settings.
    private(set) var canCheckForUpdates = false
    private(set) var lastUpdateCheckDate: Date?
    /// States of every console, for "N agents are working" / "N consoles are open"; set by the app at launch.
    @ObservationIgnored var consoleStates: () -> [ConsoleState] = { [] }
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var installNow: (() -> Void)?
    @ObservationIgnored private var readyNotesURL: URL?
    /// One-shot: the user already answered in our dialog, so Sparkle's postpone question is skipped.
    @ObservationIgnored private var userChoseRestart = false
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    override init() {
        let feed = (Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String) ?? ""
        isEnabled = !feed.isEmpty
        super.init()
        guard isEnabled else { return }
        let standard = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        controller = standard
        let updater = standard.updater
        observations = [
            updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                // Sparkle posts KVO on the main thread.
                MainActor.assumeIsolated { self?.canCheckForUpdates = updater.canCheckForUpdates }
            },
            updater.observe(\.lastUpdateCheckDate, options: [.initial, .new]) { [weak self] updater, _ in
                MainActor.assumeIsolated { self?.lastUpdateCheckDate = updater.lastUpdateCheckDate }
            },
        ]
        if updater.automaticallyChecksForUpdates {
            updater.checkForUpdatesInBackground()
        }
    }

    var updater: SPUUpdater? { controller?.updater }

    /// Hektro ▸ Check for Updates…: Sparkle's own window, including "You're up to date".
    func checkForUpdates() { controller?.checkForUpdates(nil) }

    /// The pill: "Hektro build N is ready", with the buttons from `UpdatePolicy.choices`.
    func pillClicked() {
        guard let build = pill.build else { return }
        presentRestartDialog(build: build)
    }

    /// One dialog for the pill and the menu path.
    private func presentRestartDialog(build: String) {
        let states = consoleStates()
        let open = UpdatePolicy.openCount(states)
        let prompt = UpdatePolicy.prompt(build: build, working: UpdatePolicy.workingCount(states), open: open)
        let choices = UpdatePolicy.choices(open: open)
        let alert = NSAlert()
        alert.messageText = prompt.title
        alert.informativeText = prompt.detail
        for choice in choices { alert.addButton(withTitle: choice.title) }
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        guard choices.indices.contains(index) else { return }
        switch choices[index] {
        case .restartNow:
            userChoseRestart = true
            installNow?()
            // Sparkle's handler enqueues its own main-queue block first, which calls shouldPostponeRelaunch
            // synchronously and consumes the flag; this reset (FIFO) only clears a flag nobody consumed.
            DispatchQueue.main.async { [weak self] in self?.userChoseRestart = false }
        case .installOnQuit:
            pill = pill.applying(.postponed)
        case .whatsNew:
            let feed = (Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String) ?? ""
            if let url = readyNotesURL, UpdatePolicy.opensNotes(url, feed: feed) { NSWorkspace.shared.open(url) }
        case .later:
            break
        }
    }

    fileprivate func updateReady(build: String, notes: URL?, installNow: @escaping () -> Void) {
        self.installNow = installNow
        readyNotesURL = notes
        pill = pill.applying(.ready(build: build))
    }

    /// Sparkle's own window is about to relaunch (menu path). No console open: let it. Otherwise
    /// keep Sparkle's handler, say yes (it installs on quit), and ask in our dialog after this
    /// call returns, so no modal runs inside Sparkle's call stack.
    fileprivate func shouldPostponeRelaunch(item: SUAppcastItem, installHandler: @escaping () -> Void) -> Bool {
        if userChoseRestart {
            userChoseRestart = false
            return false
        }
        guard UpdatePolicy.openCount(consoleStates()) > 0 else { return false }
        let build = item.versionString
        installNow = installHandler
        readyNotesURL = item.releaseNotesURL ?? item.fullReleaseNotesURL
        pill = pill.applying(.ready(build: build))
        DispatchQueue.main.async { [weak self] in self?.presentRestartDialog(build: build) }
        return true
    }

    fileprivate func clearRestartFlags() {
        isRestartingToUpdate = false
        userChoseRestart = false
    }
}

extension UpdateController: SPUUpdaterDelegate {
    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        UpdatePolicy.allowedChannels(receiveBeta: UserDefaults.standard.bool(forKey: UpdateController.receiveBetaKey))
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        updateReady(build: item.versionString, notes: item.releaseNotesURL ?? item.fullReleaseNotesURL,
                    installNow: immediateInstallHandler)
        return true // we show the pill; Sparkle still installs on quit
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        shouldPostponeRelaunch(item: item, installHandler: installHandler)
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        userChoseRestart = false
        isRestartingToUpdate = true
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        clearRestartFlags()
        // Sparkle's handlers hold their driver weakly: after an abort the stored one is dead.
        pill = pill.applying(.cleared)
        installNow = nil
        readyNotesURL = nil
    }
}
