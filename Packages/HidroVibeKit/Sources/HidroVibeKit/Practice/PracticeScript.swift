import Foundation

/// How long the pretend agents take. Tests use `.instant`.
public struct PracticeTiming: Equatable, Sendable {
    public var think: TimeInterval
    public var work: TimeInterval

    public init(think: TimeInterval, work: TimeInterval) { self.think = think; self.work = work }

    public static let normal = PracticeTiming(think: 1.2, work: 1.5)
    public static let instant = PracticeTiming(think: 0.01, work: 0.01)
}

/// One OSC 7501 program-status record: what Claude Code writes and `TerminalHost` reads, so practice
/// cards change status through the same path as real ones.
public struct PracticeStatus: Equatable, Sendable {
    public var state: String
    public var kind: String?
    public var message: String?

    public init(state: String, kind: String? = nil, message: String? = nil) {
        self.state = state; self.kind = kind; self.message = message
    }

    public static func working(_ message: String? = nil) -> PracticeStatus { PracticeStatus(state: "working", message: message) }
    public static func done(_ message: String? = nil) -> PracticeStatus { PracticeStatus(state: "done", message: message) }
    public static let idle = PracticeStatus(state: "idle")

    public var osc: String {
        var fields = ["state=\(state)"]
        if let kind { fields.append("kind=\(kind)") }
        if let message { fields.append("msg=\(Data(message.utf8).base64EncodedString())") }
        fields.append("app=hektro-practice")
        return "\u{1b}]7501;" + fields.joined(separator: ":") + "\u{1b}\\"
    }
}

public enum PracticeStep: Equatable, Sendable {
    case print(String)
    case status(PracticeStatus)
    case wait(TimeInterval)
    /// Codex asks for approval again (after a "2").
    case requestApproval
}

/// The pretend consoles' lines. English, Hektro's own words.
public enum PracticeScript {
    public static func prompt(for agent: AgentKind) -> String {
        switch agent {
        case .claude: "\u{1b}[38;5;173m>\u{1b}[0m "
        case .codex: "\u{1b}[38;5;75m›\u{1b}[0m "
        case .zsh: "practice $ "
        }
    }

    public static func opening(for agent: AgentKind, resumed: Bool) -> String {
        let title = switch agent {
        case .claude: "A pretend Claude Code console"
        case .codex: "A pretend Codex console"
        case .zsh: "A pretend terminal"
        }
        var text = "\u{1b}[1m\(title)\u{1b}[0m\r\n"
            + "\u{1b}[90mNothing here talks to a real agent or uses your subscription.\u{1b}[0m\r\n\r\n"
        if resumed { text += "Resumed your last conversation.\r\n\r\n" }
        return text + prompt(for: agent)
    }

    /// After Return. An empty line only gets a new prompt.
    public static func reply(for agent: AgentKind, line: String, timing: PracticeTiming) -> [PracticeStep] {
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return [.print(prompt(for: agent))] }
        switch agent {
        case .claude:
            return [.status(.working()), .print("\u{1b}[90m⏺ Thinking…\u{1b}[0m\r\n"), .wait(timing.think),
                    .print("⏺ This is a practice console, so nothing was sent anywhere.\r\n  In a real one, Claude Code answers here.\r\n\r\n"),
                    .status(.done()), .print(prompt(for: agent))]
        case .codex:
            return [.status(.working()), .wait(timing.think),
                    .print("• This is a practice console. Codex would work on that here.\r\n\r\n"),
                    .status(.done()), .print(prompt(for: agent))]
        case .zsh:
            return [.print("This is a pretend terminal. In a real one, your command runs here.\r\n"), .print(prompt(for: agent))]
        }
    }

    public static let requestStatus = PracticeStatus(state: "blocked", kind: "permission", message: "Codex wants to edit README.md")

    public static let approvalRequest: [PracticeStep] = [
        .print("\r\n\u{1b}[1mCodex wants to edit README.md\u{1b}[0m\r\n  1  Allow    2  Deny\r\n"),
        .status(requestStatus),
    ]

    public static func approved(_ timing: PracticeTiming) -> [PracticeStep] {
        [.print("1\r\n  Allowed. Editing README.md…\r\n"), .status(.working("editing README.md")), .wait(timing.work),
         .print("  README.md updated.\r\n\r\n"), .status(.done("README.md updated")), .print(prompt(for: .codex))]
    }

    public static func denied(_ timing: PracticeTiming) -> [PracticeStep] {
        [.print("2\r\n  Denied. Codex asks again in a moment; press 1 to allow.\r\n"), .status(.idle), .wait(timing.work),
         .requestApproval]
    }
}
