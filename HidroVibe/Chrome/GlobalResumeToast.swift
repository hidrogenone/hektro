import HidroVibeKit
import SwiftUI

/// Top-right "Continue every conversation?" toast.
struct GlobalResumeToast: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(Theme.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Continue every conversation?").font(.system(size: 12, weight: .bold))
                Text(ResumePlanner.globalPrompt(count: model.resumeOffers.count)).font(.system(size: 10)).foregroundStyle(.secondary)
                    .accessibilityIdentifier("resume-all-count")
            }
            Button("Yes") { model.acceptAllResumes() }.buttonStyle(.borderedProminent).tint(Theme.accentColor)
                .foregroundStyle(Theme.onAccentColor)
                .accessibilityIdentifier("resume-all-yes")
            Button("No") { model.declineAllResumes() }.buttonStyle(.bordered)
                .accessibilityIdentifier("resume-all-no")
        }
        .foregroundStyle(Theme.textColor)
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
