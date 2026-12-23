import Foundation

/// Pure decisions behind Hektro's updates: which Sparkle channels this
/// Mac takes, what the "update ready" dialog offers, and what the top-bar pill shows.
public enum UpdatePolicy {
    /// Sparkle channel of the user's builds; stable items carry no channel.
    public static let betaChannel = "beta"

    /// Channels allowed besides the default (stable) one. Everyone gets stable only unless they opt in.
    public static func allowedChannels(receiveBeta: Bool) -> Set<String> {
        receiveBeta ? [betaChannel] : []
    }

    /// Consoles that a relaunch would cut off mid-turn.
    public static func workingCount(_ states: [ConsoleState]) -> Int {
        states.filter { $0 == .working || $0 == .needsYou }.count
    }

    /// Consoles a relaunch would close: every one whose process has not exited. A console idle at
    /// its prompt may still run a deploy or a build in the background that Hektro cannot see.
    public static func openCount(_ states: [ConsoleState]) -> Int {
        states.filter { $0 != .exited }.count
    }

    public enum Choice: Equatable, Sendable {
        case restartNow, later, installOnQuit, whatsNew

        public var title: String {
            switch self {
            case .restartNow: "Restart Now"
            case .later: "Later"
            case .installOnQuit: "Install on Quit"
            case .whatsNew: "What's New"
            }
        }
    }

    /// The dialog's buttons in order; the first is the default (Return). While any console is open
    /// the default never restarts (a background job in an idle console counts).
    public static func choices(open: Int) -> [Choice] {
        open == 0 ? [.restartNow, .later, .whatsNew] : [.installOnQuit, .restartNow, .whatsNew]
    }

    /// "What's New" opens a notes URL from the appcast only on Hektro's download host (https), or on
    /// the local rehearsal server when this app's own feed (`SUFeedURL`) is that server. Anything else is ignored.
    public static func opensNotes(_ url: URL, feed: String) -> Bool {
        let scheme = url.scheme?.lowercased(), host = url.host?.lowercased()
        if scheme == "https", host == "downloads.hektro.com" { return true }
        guard let local = URL(string: feed), local.scheme?.lowercased() == "http", local.host == "127.0.0.1" else { return false }
        return scheme == "http" && host == "127.0.0.1"
    }

    /// Title and body of the "update ready" dialog.
    public static func prompt(build: String, working: Int, open: Int) -> (title: String, detail: String) {
        let title = "Hektro build \(build) is ready"
        if working > 0 {
            let who = working == 1 ? "1 agent is working" : "\(working) agents are working"
            let them = working == 1 ? "it" : "them"
            return (title, "\(who). Restarting now stops \(them); you can resume from the cards. Or the update installs when you quit Hektro.")
        }
        if open > 0 {
            let who = open == 1 ? "1 console is open" : "\(open) consoles are open"
            let them = open == 1 ? "it" : "them"
            return (title, "\(who). Restarting now closes \(them), with anything still running inside; agents resume from their cards. Or the update installs when you quit Hektro.")
        }
        return (title, "Restart now to update. Your boards come back, and you can resume each agent from its card.")
    }
}

/// What the top-bar update pill shows.
public enum UpdatePill: Equatable, Sendable {
    case hidden
    case ready(build: String)
    case onQuit(build: String)

    public enum Event: Equatable, Sendable {
        /// Sparkle downloaded `build`; it installs on quit, or now on request.
        case ready(build: String)
        /// The user chose "Install on Quit".
        case postponed
        /// Nothing is pending any more.
        case cleared
    }

    public var build: String? {
        switch self {
        case .hidden: nil
        case .ready(let build), .onQuit(let build): build
        }
    }

    public var label: String? {
        switch self {
        case .hidden: nil
        case .ready(let build): "Update · build \(build)"
        case .onQuit(let build): "Update on quit · build \(build)"
        }
    }

    public func applying(_ event: Event) -> UpdatePill {
        switch (self, event) {
        case (.onQuit, .ready(let build)): .onQuit(build: build) // a newer download keeps the user's choice
        case (_, .ready(let build)): .ready(build: build)
        case (.ready(let build), .postponed): .onQuit(build: build)
        case (_, .postponed): self
        case (_, .cleared): .hidden
        }
    }
}
