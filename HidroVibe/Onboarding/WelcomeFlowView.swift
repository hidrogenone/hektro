import HidroVibeKit
import SwiftUI

/// The wizard's screens over the whole window. English, Hektro's own words.
struct WelcomeFlowView: View {
    let onboarding: OnboardingModel
    let screen: OnboardingScreen

    private var dim: Color { Theme.textColor.opacity(0.6) }

    var body: some View {
        ZStack {
            Theme.cardColor.ignoresSafeArea()
            Group {
                switch screen {
                case .welcome: welcome
                case .agents: AgentCheckView(onboarding: onboarding)
                case .practiceOffer: practiceOffer
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(40)
        }
        .foregroundStyle(Theme.textColor)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image("HektroMark").resizable().scaledToFit().frame(width: 40, height: 40).accessibilityHidden(true)
                Text("Welcome to Hektro").font(.system(size: 30, weight: .bold))
            }
            Text("Your coding agents, side by side on one board. Setup takes about three minutes.").foregroundStyle(dim)
            HStack(spacing: 16) {
                Button("Get started") { onboarding.next(from: .welcome) }
                    .buttonStyle(.borderedProminent).tint(Theme.accentColor).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("welcome-start")
                Button("Skip setup") { onboarding.skipSetup() }
                    .buttonStyle(.plain).foregroundStyle(dim)
                    .accessibilityIdentifier("welcome-skip")
            }
        }
    }

    private var practiceOffer: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Try the board first?").font(.system(size: 26, weight: .bold))
            Text("Six short exercises on a practice board with pretend consoles. About three minutes; nothing you do there is real, and no agent is used.")
                .foregroundStyle(dim).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                Button("Try the board first") { onboarding.openPractice(from: .wizard) }
                    .buttonStyle(.borderedProminent).tint(Theme.accentColor).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("practice-offer-try")
                Button("Skip") { onboarding.next(from: .practiceOffer) }
                    .buttonStyle(.plain).foregroundStyle(dim)
                    .accessibilityIdentifier("practice-offer-skip")
            }
        }
    }
}
