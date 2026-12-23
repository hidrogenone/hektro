// HidroVibe/Fleet/LivePanelView.swift
import HidroVibeKit
import SwiftUI

@MainActor
private func liveDotColor(_ member: FleetMember) -> Color {
    switch FleetSummary.category(member) {
    case .working: Theme.accentColor
    case .waiting: Color(nsColor: Theme.needsYou)
    case .idle: Color(nsColor: Theme.textDim)
    case .finished: Color(nsColor: Theme.live)
    }
}

/// The list under the "N live" pill: every running console, its state and what it was last asked.
/// A click zooms the board on that terminal alone.
struct LivePanelView: View {
    let model: AppModel

    var body: some View {
        _ = model.fleet.revision // re-read on every console change
        let rows = model.liveRows()
        return VStack(alignment: .leading, spacing: 0) {
            Text(rows.isEmpty ? "Nothing is running" : "\(rows.count) running — click one to zoom on it")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(nsColor: Theme.textDim))
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(rows) { row in LiveRowButton(model: model, row: row) }
                }
                .padding(.horizontal, 6).padding(.bottom, 8)
            }
            .frame(maxHeight: 420)
        }
        .frame(width: 400)
        .background(Theme.cardColor)
        .accessibilityIdentifier("live-panel")
    }
}

private struct LiveRowButton: View {
    let model: AppModel
    let row: LiveRow
    @State private var hovered = false

    var body: some View {
        Button { model.zoomToConsole(row.id) } label: {
            HStack(alignment: .top, spacing: 10) {
                Circle().fill(liveDotColor(row.member)).frame(width: 8, height: 8).padding(.top, 5)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(row.member.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text("\(row.member.agent.displayName) · \(row.stateTitle) · \(row.workspaceName)")
                            .font(.system(size: 11)).foregroundStyle(Color(nsColor: Theme.textDim)).lineLimit(1)
                    }
                    Text(row.taskText).font(.system(size: 12)).lineLimit(2).multilineTextAlignment(.leading)
                        .foregroundStyle(row.task == nil ? Color(nsColor: Theme.textDim) : Theme.textColor)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(hovered ? Theme.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.textColor)
        .onHover { hovered = $0 }
        .accessibilityIdentifier("live-row-\(row.member.name)")
        .accessibilityLabel("\(row.member.name), \(row.stateTitle), \(row.taskText)")
    }
}

/// Under the terminal the board is zoomed on from the live list: its name, state and, briefly, what it
/// is working on. It sits in the bottom chrome band the zoom keeps clear, so it never covers the card.
struct LiveCaptionView: View {
    let model: AppModel

    var body: some View {
        _ = model.fleet.revision
        return Group {
            if let row = model.liveFocusRow {
                HStack(spacing: 8) {
                    Circle().fill(liveDotColor(row.member)).frame(width: 8, height: 8)
                    Text(row.member.name).font(.system(size: 12, weight: .semibold)).lineLimit(1).layoutPriority(1)
                    Text(row.stateTitle).font(.system(size: 11)).foregroundStyle(Color(nsColor: Theme.textDim)).lineLimit(1)
                        .layoutPriority(1)
                    Text(row.taskText).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                        .accessibilityIdentifier("live-caption-task")
                    Button { model.dismissLiveFocus() } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).padding(4).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Back to where the board was").accessibilityIdentifier("live-caption-close")
                }
                .foregroundStyle(Theme.textColor)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(Theme.cardColor, in: Capsule())
                .overlay(Capsule().stroke(Theme.accentColor, lineWidth: 1))
                .frame(maxWidth: 640)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("live-caption")
            }
        }
    }
}
