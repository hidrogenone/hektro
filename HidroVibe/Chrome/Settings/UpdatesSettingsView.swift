import SwiftUI

struct UpdatesSettingsView: View {
    @AppStorage(UpdateController.receiveBetaKey) private var receiveBeta = false
    @Environment(UpdateController.self) private var updates: UpdateController?

    var body: some View {
        Form {
            Section("Updates") {
                if let updates, updates.isEnabled, let updater = updates.updater {
                    Toggle("Check for updates automatically", isOn: Binding(
                        get: { updater.automaticallyChecksForUpdates },
                        set: { updater.automaticallyChecksForUpdates = $0 }))
                    Toggle("Receive beta builds", isOn: $receiveBeta)
                    HStack {
                        Text(updates.lastUpdateCheckDate.map { "Last checked \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Not checked yet")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Check Now") { updates.checkForUpdates() }
                            .disabled(!updates.canCheckForUpdates)
                    }
                } else {
                    Text("Updates are off in this build.").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}
