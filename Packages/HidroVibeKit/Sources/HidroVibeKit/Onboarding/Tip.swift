/// Board tips. The raw values are what `onboarding.json` stores: never rename one.
public enum Tip: String, CaseIterable, Sendable {
    case focusEsc = "focus-esc"
    case needsYou = "needs-you"
    case fitAll = "fit-all"
    case resume

    public var text: String {
        switch self {
        case .focusEsc: "Click a console to type in it. Esc goes to the agent; click empty board to step out."
        case .needsYou: "NEEDS YOU: this console is waiting for your answer."
        case .fitAll: "Press ⌘1 to fit every card on screen."
        case .resume: "Yes picks up each conversation where it stopped."
        }
    }
}
