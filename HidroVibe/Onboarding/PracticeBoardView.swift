import HidroVibeKit
import SwiftUI

/// The practice board: the real board view over the practice model, a practice bar instead of the
/// top bar, and the coach card bottom-left.
struct PracticeBoardView: View {
    let session: PracticeSession
    let onboarding: OnboardingModel

    var body: some View {
        ZStack {
            // Another board than the real one: the id makes SwiftUI host this scroll view instead of reusing the other.
            BoardRepresentable(controller: session.model.board).id(ObjectIdentifier(session.model.board)).ignoresSafeArea()
            VStack(spacing: 0) {
                PracticeBarView { onboarding.closePractice() }
                Spacer()
                HStack(alignment: .bottom, spacing: 10) {
                    CoachCardView(session: session, onboarding: onboarding)
                    Spacer()
                    if !session.model.resumeOffers.isEmpty { GlobalResumeToast(model: session.model) }
                    ZoomPillView(model: session.model)
                }
                .padding(14)
            }
            HStack { LeftRailView(model: session.model).padding(.leading, 14); Spacer() }
        }
    }
}

struct PracticeBarView: View {
    let onExit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text("Practice board — nothing here is real")
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Theme.brandColor.opacity(0.35), in: Capsule())
                .overlay(Capsule().stroke(Theme.hairlineColor, lineWidth: 1))
            Spacer()
            Button("Exit practice", action: onExit)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("practice-exit")
        }
        .foregroundStyle(Theme.textColor)
        .padding(.horizontal, 14).padding(.top, 30).padding(.bottom, 8)
    }
}

struct CoachCardView: View {
    let session: PracticeSession
    let onboarding: OnboardingModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let coach = session.coach {
                if let exercise = coach.current {
                    HStack {
                        Text("\(exercise.number) of \(PracticeExercise.allCases.count)")
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textColor.opacity(0.55))
                        Spacer()
                        HStack(spacing: 4) {
                            ForEach(PracticeExercise.allCases, id: \.self) { step in
                                Circle()
                                    .fill(step.rawValue <= exercise.rawValue ? Theme.accentColor : Theme.hairlineColor)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .accessibilityHidden(true)
                    }
                    Text(exercise.title).font(.system(size: 15, weight: .bold))
                    Text(exercise.instructions).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    if !exercise.ticks.isEmpty {
                        HStack(spacing: 12) {
                            ForEach(exercise.ticks, id: \.self) { tick in
                                Label(tick.label, systemImage: coach.ticks.contains(tick) ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(coach.ticks.contains(tick) ? Theme.accentColor : Theme.textColor.opacity(0.7))
                            }
                        }
                    }
                    Button("Skip step") { session.skipStep() }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.textColor.opacity(0.55))
                        .accessibilityIdentifier("coach-skip")
                } else {
                    Text("You're ready.").font(.system(size: 15, weight: .bold))
                    Text("That's the whole board. Your own consoles work the same way.").font(.system(size: 12))
                    Button(session.origin == .wizard && onboarding.app?.projectPath == nil ? "Open your folder" : "Back to your board") { onboarding.closePractice() }
                        .buttonStyle(.borderedProminent).tint(Theme.accentColor)
                        .accessibilityIdentifier("coach-done")
                }
            } else {
                Text("The practice board couldn't start.").font(.system(size: 13, weight: .semibold))
                Button("Exit practice") { onboarding.closePractice() }
            }
        }
        .foregroundStyle(Theme.textColor)
        .padding(16)
        .frame(width: 300, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("coach-card")
    }
}
