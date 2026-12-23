import Darwin
import Foundation

/// Starting the hook relay for one data folder (process/F3, S3, P4).
public enum HookStartup {
    public enum Outcome {
        /// This instance owns the socket; the Claude settings file now points at its hv-hook.
        case running(HookRelayServer)
        /// Another live Hektro answers on this data folder's socket. Nothing was written.
        case alreadyRunning
        case failed(Error)
    }

    /// Starts the relay on `store.socketURL` and, only once this instance owns the socket, writes the
    /// Claude `--settings` file with `hookBinaryPath`. A second copy on the same data folder must not
    /// repoint the first one's future Claude consoles at its own helper.
    /// `settingsError` reports a failed write (the relay still runs).
    /// `ownerStatusLine`: the user's user-level status line, whose padding and refresh interval the settings file copies.
    public static func start(store: WorkspaceStore, hookBinaryPath: String, ownerStatusLine: OwnerStatusLine? = nil,
                             onMessage: @escaping @Sendable (HookMessage) -> Void,
                             onStatus: @escaping @Sendable (StatusLineMessage) -> Void = { _ in })
        -> (outcome: Outcome, settingsError: Error?) {
        let relay = HookRelayServer(socketPath: store.socketURL.path, onMessage: onMessage, onStatus: onStatus)
        do {
            try relay.start()
        } catch HookRelayServer.ServerError.alreadyRunning {
            return (.alreadyRunning, nil)
        } catch {
            return (.failed(error), nil)
        }
        do {
            try ClaudeHookSettings.write(to: store.claudeSettingsURL, hookBinaryPath: hookBinaryPath,
                                         ownerStatusLine: ownerStatusLine)
            return (.running(relay), nil)
        } catch {
            return (.running(relay), error)
        }
    }
}

/// One Hektro per data folder (S3, P4): which running copy a second launch hands over to.
public enum InstanceGuard {
    /// The process that answers on the data folder's socket wins; otherwise any other copy of the app
    /// (same bundle id). Never `me`. nil: nobody to hand over to.
    public static func appToActivate(socketOwner: pid_t?, sameBundle: [pid_t], me: pid_t) -> pid_t? {
        if let socketOwner, socketOwner != me { return socketOwner }
        return sameBundle.first { $0 != me }
    }
}
