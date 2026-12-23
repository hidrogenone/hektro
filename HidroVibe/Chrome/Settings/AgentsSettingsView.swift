import HidroVibeKit
import SwiftUI

struct AgentsSettingsView: View {
    let onboarding: OnboardingModel
    let claudeAccounts: ClaudeAccountsModel
    let searchPath: @MainActor () async -> String
    /// The Claude accounts section's one sheet, presented here on the Form (a sheet on a Section inside
    /// a Form is not reliably shown on macOS); the name step turns into the sign-in in the same sheet.
    @State private var accountSheet: ClaudeAccountSheet.Step?
    @AppStorage(AppSettings.allowClaudeBypassKey) private var allowClaudeBypass = false
    @AppStorage(AppSettings.allowCodexYoloKey) private var allowCodexYolo = false
    @AppStorage(AppSettings.brainAgentKey) private var brain = BrainAgent.claude.rawValue

    var body: some View {
        Form {
            ClaudeAccountsSection(accounts: claudeAccounts, sheet: $accountSheet)
            Section {
                Toggle("Allow bypass permissions for Claude Code", isOn: $allowClaudeBypass)
                Toggle("Allow YOLO mode for Codex", isOn: $allowCodexYolo)
                Text("Off by default. When on, the new-console menu offers the mode. Turning it off changes nothing for consoles already running; the next time one of them starts, it starts without the mode.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true) // wrap instead of truncating in the form row
            }
            Section("Orchestration") {
                Picker("Brain", selection: $brain) {
                    ForEach(BrainAgent.allCases, id: \.rawValue) { Text($0.displayName).tag($0.rawValue) }
                }
                Text("Used for orchestrator commands, handoff briefs and loop goals that an agent judges. It runs your own logged-in Claude Code or Codex in the background and counts toward that plan's usage.")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section("Help") {
                Toggle("Show tips", isOn: Binding(get: { onboarding.tipsEnabled }, set: { onboarding.tipsEnabled = $0 }))
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: Binding(get: { accountSheet != nil }, set: { if !$0 { accountSheet = nil } })) {
            ClaudeAccountSheet(step: $accountSheet, accounts: claudeAccounts, searchPath: searchPath)
        }
    }
}
