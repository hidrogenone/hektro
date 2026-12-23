// HidroVibe/Fleet/TeamComposerView.swift
import HidroVibeKit
import SwiftUI

/// The "Team" popover.
struct TeamComposerView: View {
    let model: AppModel
    @AppStorage(AppSettings.allowClaudeBypassKey) private var allowClaudeBypass = false
    @AppStorage(AppSettings.allowCodexYoloKey) private var allowCodexYolo = false
    @State private var name = "Team"
    @State private var role: TeamRole = .general
    @State private var seats: [AgentKind] = Array(repeating: .claude, count: 4)
    @State private var mode: Mode = .standard

    enum Mode: String, CaseIterable, Identifiable {
        case standard, acceptEdits, plan, auto, autoApprove
        var id: String { rawValue }
        var title: String {
            switch self {
            case .standard: "Default"
            case .acceptEdits: "Accept edits"
            case .plan: "Plan"
            case .auto: "Auto"
            case .autoApprove: "Bypass / YOLO"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New team").font(.headline)
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).accessibilityIdentifier("composer-name")
            Text("Role").font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(TeamRole.allCases, id: \.self) { candidate in
                    Button { pick(candidate) } label: {
                        HStack(spacing: 4) {
                            Circle().fill(tint(candidate)).frame(width: 7, height: 7)
                            Text(candidate.displayName).font(.system(size: 11))
                        }
                        .padding(.vertical, 4).padding(.horizontal, 6)
                        .background(role == candidate ? tint(candidate).opacity(0.25) : Color.clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("composer-role-\(candidate.rawValue)")
                }
            }
            HStack {
                Text("Seats").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Stepper("\(seats.count)", value: Binding(get: { seats.count }, set: resize), in: 1...TeamLayout.maxSeats)
                    .accessibilityIdentifier("composer-seats")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(70), spacing: 6), count: 4), spacing: 6) {
                ForEach(seats.indices, id: \.self) { index in
                    Button { seats[index] = next(seats[index]) } label: {
                        VStack(spacing: 3) {
                            Image(systemName: symbol(seats[index]))
                            Text(short(seats[index])).font(.system(size: 10))
                        }
                        .frame(width: 70, height: 46)
                        .background(agentTint(seats[index]).opacity(0.2), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .help("Click to switch between Claude Code, Codex and Terminal")
                    .accessibilityIdentifier("composer-seat-\(index)")
                }
            }
            HStack {
                Button("All Claude") { fill(.claude) }
                Button("All Codex") { fill(.codex) }
                Button("All Terminal") { fill(.zsh) }.accessibilityIdentifier("composer-all-terminal")
            }
            .controlSize(.small)
            Picker("Mode", selection: $mode) {
                ForEach(availableModes) { Text($0.title).tag($0) }
            }
            .controlSize(.small)
            Button { launch() } label: { Text("Launch \(seats.count)").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(tint(role))
                .accessibilityIdentifier("composer-launch")
        }
        .padding(16)
        .frame(width: 340)
    }

    private var availableModes: [Mode] {
        Mode.allCases.filter { $0 != .autoApprove || allowClaudeBypass || allowCodexYolo }
    }

    private func pick(_ candidate: TeamRole) {
        // A name the user did not type follows the role.
        if name == "Team" || TeamRole.allCases.map(\.displayName).contains(name) { name = candidate.displayName }
        role = candidate
    }

    private func resize(_ count: Int) {
        if count > seats.count { seats += Array(repeating: seats.last ?? .claude, count: count - seats.count) }
        else { seats = Array(seats.prefix(count)) }
    }

    private func fill(_ agent: AgentKind) { seats = Array(repeating: agent, count: seats.count) }

    private func next(_ agent: AgentKind) -> AgentKind {
        switch agent {
        case .claude: .codex
        case .codex: .zsh
        case .zsh: .claude
        }
    }

    private func permission(for agent: AgentKind) -> PermissionMode? {
        switch (agent, mode) {
        case (.zsh, _), (_, .standard): nil
        case (.claude, .acceptEdits): .acceptEdits
        case (.claude, .plan): .plan
        case (.claude, .auto): .auto
        case (.claude, .autoApprove): allowClaudeBypass ? .bypassPermissions : nil
        case (.codex, .autoApprove): allowCodexYolo ? .bypassPermissions : nil
        case (.codex, _): nil
        }
    }

    private func launch() {
        let request = TeamRequest(name: name, role: role,
                                  seats: seats.map { TeamSeat(agent: $0, permissionMode: permission(for: $0)) })
        model.fleet.composerOpen = false
        model.spawnTeam(request)
    }

    private func tint(_ role: TeamRole) -> Color { Color(nsColor: AppModel.color(hex: role.tintHex)) }
    private func agentTint(_ agent: AgentKind) -> Color {
        switch agent {
        case .claude: Color(nsColor: Theme.claude)
        case .codex: Color(nsColor: Theme.codex)
        case .zsh: Color(nsColor: Theme.shell)
        }
    }
    private func symbol(_ agent: AgentKind) -> String {
        switch agent {
        case .claude: "sun.max.fill"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .zsh: "terminal"
        }
    }
    private func short(_ agent: AgentKind) -> String {
        switch agent {
        case .claude: "Claude"
        case .codex: "Codex"
        case .zsh: "Terminal"
        }
    }
}
