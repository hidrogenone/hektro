import AppKit
import HidroVibeKit
import SwiftUI

/// "Check your agents".
struct AgentCheckView: View {
    let onboarding: OnboardingModel

    private var dim: Color { Theme.textColor.opacity(0.6) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Check your agents").font(.system(size: 26, weight: .bold))
            Text("Hektro runs Claude Code and Codex on your own subscriptions. It never uses API keys.")
                .foregroundStyle(dim).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                AgentRow(agent: .claude, onboarding: onboarding)
                AgentRow(agent: .codex, onboarding: onboarding)
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: Theme.live))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Terminal").fontWeight(.semibold)
                        Text("Always available").font(.system(size: 11)).foregroundStyle(dim)
                    }
                    Spacer()
                }
                .padding(12)
                .background(Theme.cardColor, in: RoundedRectangle(cornerRadius: 10))
            }
            if !onboarding.checking && !onboarding.anyAgentReady {
                Text("You can still use plain terminals. Add an agent any time from Help → Check Agents.")
                    .font(.system(size: 11)).foregroundStyle(dim)
            }
            HStack {
                Button("Check again") { onboarding.checkAgents() }
                    .disabled(onboarding.checking)
                    .accessibilityIdentifier("agents-check-again")
                if onboarding.checking { ProgressView().controlSize(.small) }
                Spacer()
                Button(onboarding.agentsOnly ? "Done" : "Continue") { onboarding.next(from: .agents) }
                    .buttonStyle(.borderedProminent).tint(Theme.accentColor).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("agents-continue")
            }
        }
    }
}

struct AgentRow: View {
    let agent: AgentKind
    let onboarding: OnboardingModel
    @State private var copied = false

    private var readiness: AgentReadiness? { onboarding.checking ? nil : onboarding.readiness[agent] }

    var body: some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.displayName).fontWeight(.semibold)
                Text(AgentCheckCopy.status(agent, readiness))
                    .font(.system(size: 11)).foregroundStyle(Theme.textColor.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
                if readiness == .notInstalled, let command = AgentCheck.installCommands[agent] {
                    Text(command).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    if let alternative = AgentCheck.alternativeInstallCommands[agent] {
                        Text("or: \(alternative)").font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                            .foregroundStyle(Theme.textColor.opacity(0.6))
                    }
                }
            }
            Spacer()
            ForEach(AgentCheckCopy.actions(readiness), id: \.self) { action in
                Button(action == .copyInstall && copied ? "Copied" : action.title) { perform(action) }
                    .accessibilityIdentifier("agent-\(agent.rawValue)-\(action.rawValue)")
            }
        }
        .padding(12)
        .background(Theme.cardColor, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agent-row-\(agent.rawValue)")
    }

    @ViewBuilder private var icon: some View {
        switch readiness {
        case nil: ProgressView().controlSize(.small).frame(width: 16)
        case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: Theme.live))
        case .couldNotCheck: Image(systemName: "questionmark.circle").foregroundStyle(Color(nsColor: Theme.needsYou))
        default: Image(systemName: "xmark.circle.fill").foregroundStyle(Color(nsColor: Theme.error))
        }
    }

    private func perform(_ action: AgentAction) {
        switch action {
        case .copyInstall:
            guard let command = AgentCheck.installCommands[agent] else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
            copied = true
        case .openGuide:
            if let url = AgentCheck.guideURLs[agent] { NSWorkspace.shared.open(url) }
        case .signIn:
            onboarding.signIn(agent)
        case .checkAgain:
            onboarding.checkAgents()
        }
    }
}
