// HidroVibe/Fleet/MissionMapView.swift
import HidroVibeKit
import SwiftUI

/// "Board map": every console of the active workspace, by orchestrator and team.
struct MissionMapView: View {
    let model: AppModel
    @State private var filter: FleetCategory?
    @State private var search = ""
    @State private var selected: UUID?

    private struct AnchorKey: PreferenceKey {
        static let defaultValue: [UUID: Anchor<CGRect>] = [:]
        static func reduce(value: inout [UUID: Anchor<CGRect>], nextValue: () -> [UUID: Anchor<CGRect>]) {
            value.merge(nextValue()) { $1 }
        }
    }

    var body: some View {
        let _ = model.fleet.revision
        let workspace = model.activeWorkspace
        let members = workspace.map { model.fleetMembers(in: $0.id) } ?? []
        let teams = workspace?.teams ?? []
        let orchestrators = workspace?.orchestrators ?? []
        let counts = FleetSummary.counts(members)
        let shown = FleetSummary.filter(members, category: filter, search: search, teams: teams)
        let shownIds = Set(shown.map(\.id))
        let edges = FleetSummary.edges(orchestrators: orchestrators, teams: teams, members: members)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Board map").font(.title3.weight(.semibold))
                    Text(FleetSummary.headline(orchestrators: orchestrators.count, teams: teams.count, members: members))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { model.fleet.mapOpen = false }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 6) {
                pill("All", nil, counts.all)
                ForEach(FleetCategory.allCases, id: \.self) { pill($0.title, $0, counts.count($0)) }
                Spacer()
                TextField("Search consoles and teams", text: $search).textFieldStyle(.roundedBorder).frame(width: 220)
                    .accessibilityIdentifier("map-search")
            }
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    HStack(alignment: .top, spacing: 40) {
                        column("Orchestrators") {
                            ForEach(orchestrators) { o in
                                node(o.id, title: o.name, subtitle: "\(o.linkedTeamIds.count + o.linkedConsoleIds.count) links", tint: Theme.accentColor,
                                     axId: "map-orchestrator-\(o.name)")
                            }
                        }
                        column("Teams") {
                            ForEach(teams) { t in
                                let n = members.filter { $0.teamId == t.id }.count
                                node(t.id, title: t.name, subtitle: "\(n) consoles", tint: Color(nsColor: AppModel.color(hex: t.role.tintHex)),
                                     axId: "map-team-\(t.name)")
                            }
                        }
                        column("Consoles") {
                            ForEach(members.filter { shownIds.contains($0.id) }) { m in
                                node(m.id, title: m.name, subtitle: m.isPaused ? "Paused" : FleetSummary.category(m).title, tint: dotColor(m),
                                     axId: "map-console-\(m.name)", onDoubleTap: { model.fleet.mapOpen = false; model.showOnBoard(m.id) })
                            }
                        }
                    }
                    .padding(8)
                }
                .overlayPreferenceValue(AnchorKey.self) { anchors in
                    GeometryReader { proxy in
                        Path { path in
                            for edge in edges {
                                guard let a = anchors[edge.from], let b = anchors[edge.to] else { continue }
                                let from = proxy[a], to = proxy[b]
                                let start = CGPoint(x: from.maxX, y: from.midY), end = CGPoint(x: to.minX, y: to.midY)
                                path.move(to: start)
                                path.addCurve(to: end, control1: CGPoint(x: start.x + 30, y: start.y), control2: CGPoint(x: end.x - 30, y: end.y))
                            }
                        }
                        .stroke(Theme.hairlineColor, lineWidth: 1.2)
                    }
                    .allowsHitTesting(false)
                }
                Divider()
                details(members: members, teams: teams, orchestrators: orchestrators).frame(width: 240)
            }
            Text("Click to see details · Double-click to jump to it on the board").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 980, height: 640)
    }

    private func pill(_ title: String, _ category: FleetCategory?, _ count: Int) -> some View {
        Button { filter = category } label: {
            Text("\(title) \(count)").font(.system(size: 11, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 5)
                .background(filter == category ? Theme.accentColor.opacity(0.3) : Color.clear, in: Capsule())
                .overlay(Capsule().stroke(Theme.hairlineColor))
        }
        .buttonStyle(.plain)
    }

    private func column<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
        .frame(width: 190, alignment: .leading)
    }

    /// One row. A row with `onDoubleTap` also offers it as the AX action "Show on board": a double
    /// click is not reachable through Accessibility.
    private func node(_ id: UUID, title: String, subtitle: String, tint: Color, axId: String,
                      onDoubleTap: (() -> Void)? = nil) -> some View {
        HStack(spacing: 8) {
            Circle().fill(tint).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(8)
        .background(selected == id ? Theme.accentColor.opacity(0.18) : Theme.cardColor, in: RoundedRectangle(cornerRadius: 10))
        .anchorPreference(key: AnchorKey.self, value: .bounds) { [id: $0] }
        .onTapGesture(count: 2) { onDoubleTap?() } // before the single tap, or the single tap starves it
        .onTapGesture { selected = id }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(axId)
        .modifier(ShowOnBoardAction(action: onDoubleTap))
    }

    private struct ShowOnBoardAction: ViewModifier {
        let action: (() -> Void)?
        @ViewBuilder
        func body(content: Content) -> some View {
            if let action { content.accessibilityAction(named: "Show on board", action) } else { content }
        }
    }

    private func dotColor(_ member: FleetMember) -> Color {
        switch FleetSummary.category(member) {
        case .working: Theme.accentColor
        case .waiting: Color(nsColor: Theme.needsYou)
        case .idle: Color(nsColor: Theme.textDim)
        case .finished: Color(nsColor: Theme.live)
        }
    }

    @ViewBuilder
    private func details(members: [FleetMember], teams: [TeamRecord], orchestrators: [OrchestratorRecord]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let member = members.first(where: { $0.id == selected }) {
                Text(member.name).font(.headline)
                Text(member.agent.displayName).font(.caption).foregroundStyle(.secondary)
                Text("\(member.isPaused ? "Paused" : FleetSummary.category(member).title) · in this state for \(FleetSummary.durationText(from: member.stateSince, to: Date()))")
                    .font(.caption)
                if let team = teams.first(where: { $0.id == member.teamId }) { Text("Team: \(team.name)").font(.caption) }
                Button("Show on board") { model.fleet.mapOpen = false; model.showOnBoard(member.id) }.buttonStyle(.borderedProminent)
                Button(member.isPaused ? "Resume" : "Pause") {
                    member.isPaused ? model.unpauseConsoles([member.id]) : model.pauseConsoles([member.id])
                }
                Button("Stop…", role: .destructive) { model.stopConsoles([member.id]) }
            } else if let team = teams.first(where: { $0.id == selected }) {
                Text(team.name).font(.headline)
                Text("\(members.filter { $0.teamId == team.id }.count) consoles · \(team.role.displayName)").font(.caption)
                Button("Show team on board") { model.fleet.mapOpen = false; model.board.scrollView.fitAll(boardRects: [team.frame.cgRect]) }
            } else if let o = orchestrators.first(where: { $0.id == selected }) {
                Text(o.name).font(.headline)
                Text("\(o.linkedTeamIds.count) teams · \(o.linkedConsoleIds.count) consoles linked").font(.caption)
            } else {
                Text("Click any item on the map for its details.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.leading, 14)
    }
}
