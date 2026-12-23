import HidroVibeKit
import SwiftUI

struct BoardSettingsView: View {
    private let store = ThemeStore.shared

    var body: some View {
        Form {
            Section {
                LabeledContent("Background") {
                    HStack(spacing: 12) {
                        ForEach(BoardBackground.allCases, id: \.self) { kind in
                            BackgroundChip(kind: kind, isSelected: store.prefs.board.background == kind) {
                                store.update { $0.board.background = kind }
                            }
                        }
                    }
                }
                SettingsToggle("Snap cards to grid", subtitle: "Cards line up on a 20 pt grid as you move or resize them.",
                               isOn: store.binding(\.board.snapToGrid))
                Picker("New card size", selection: store.binding(\.board.cardSize)) {
                    ForEach(CardSizePreset.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section {
                Picker("Card corners", selection: store.binding(\.board.corners)) {
                    ForEach(CardCorners.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                SettingsToggle("Card shadows", isOn: store.binding(\.board.shadows))
                SettingsToggle("Dim idle cards",
                               subtitle: "Cards with nothing happening fade a little, so WORKING and NEEDS YOU stand out.",
                               isOn: store.binding(\.board.dimIdleCards))
            }
            Section {
                LabeledContent {
                    HStack {
                        Slider(value: store.binding(\.board.transparency), in: BoardPrefs.transparencyRange).frame(width: 160)
                        Text("\(Int((store.prefs.board.transparency * 100).rounded()))%")
                            .monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Window transparency")
                        Text("The board shows the desktop, blurred, behind it. Cards and terminals stay solid.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// A preview chip of a board background, drawn with the active theme's colours.
struct BackgroundChip: View {
    let kind: BoardBackground
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Canvas { context, size in
                    context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(nsColor: Theme.canvas))) // theme-audit: allow (44 pt chip preview, not a window fill)
                    let ink = GraphicsContext.Shading.color(Color(nsColor: Theme.gridDot))
                    switch kind {
                    case .dots:
                        for x in stride(from: 4.0, to: size.width, by: 7) {
                            for y in stride(from: 4.0, to: size.height, by: 7) {
                                context.fill(Path(ellipseIn: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5)), with: ink)
                            }
                        }
                    case .grid:
                        var path = Path()
                        for x in stride(from: 4.0, to: size.width, by: 8) {
                            path.move(to: CGPoint(x: x, y: 0))
                            path.addLine(to: CGPoint(x: x, y: size.height))
                        }
                        for y in stride(from: 4.0, to: size.height, by: 8) {
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: size.width, y: y))
                        }
                        context.stroke(path, with: ink, lineWidth: 0.5)
                    case .plain:
                        break
                    }
                }
                .frame(width: 44, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(isSelected ? Theme.accentColor : .clear, lineWidth: 2).padding(-3))
                Text(kind.title).font(.system(size: 10, weight: isSelected ? .semibold : .regular))
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("board-background-\(kind.rawValue)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
