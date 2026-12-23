/// Which tip a real-board signal earns. Each tip shows once.
public enum TipBook {
    public static func tip(for signal: BoardSignal, state: OnboardingState) -> Tip? {
        guard state.tipsEnabled else { return nil }
        let shown = Set(state.tipsShown)
        func unseen(_ tip: Tip) -> Tip? { shown.contains(tip.rawValue) ? nil : tip }
        switch signal {
        case .spawned(_, _, let cards):
            return unseen(.focusEsc) ?? (cards >= 3 ? unseen(.fitAll) : nil)
        case .status(_, .needsYou):
            return unseen(.needsYou)
        case .resumeOffered(let count) where count > 0:
            return unseen(.resume)
        default:
            return nil
        }
    }

    public static func marking(_ tip: Tip, in state: OnboardingState) -> OnboardingState {
        guard !state.tipsShown.contains(tip.rawValue) else { return state }
        var next = state
        next.tipsShown.append(tip.rawValue)
        return next
    }
}
