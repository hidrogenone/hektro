/// The wizard's screens. The launcher comes after the last one.
public enum OnboardingScreen: String, CaseIterable, Sendable {
    case welcome, agents, practiceOffer
}

public enum OnboardingFlow {
    /// The screen after `screen`, or nil when the wizard is over.
    public static func next(after screen: OnboardingScreen) -> OnboardingScreen? {
        let list = OnboardingScreen.allCases
        guard let index = list.firstIndex(of: screen), index + 1 < list.count else { return nil }
        return list[index + 1]
    }

    /// Not for a user who finished it, and not when a launch opens a project by itself
    /// (`HV_OPEN_PROJECT`, the UI tests) or runs the perf harness (`HV_SPIKE_COUNT`).
    public static func shouldStart(state: OnboardingState, environment: [String: String]) -> Bool {
        !state.welcomeDone && (environment["HV_OPEN_PROJECT"] ?? "").isEmpty && (environment["HV_SPIKE_COUNT"] ?? "").isEmpty
    }
}
