import HidroVibeKit
import SwiftUI

/// A small board drawn from a palette: canvas, a card, an accent bar and a text bar.
struct ThemeTileView: View {
    let palette: ThemePalette
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 7).fill(palette.canvas.color)
                    RoundedRectangle(cornerRadius: 4).fill(palette.card.color)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.hairline.color, lineWidth: 0.5))
                        .padding(EdgeInsets(top: 9, leading: 7, bottom: 7, trailing: 7))
                    Capsule().fill(palette.accent.color).frame(width: 26, height: 3).offset(x: 12, y: 15)
                    Capsule().fill(palette.textDim.color).frame(width: 38, height: 3).offset(x: 12, y: 22)
                }
                .frame(width: 74, height: 46)
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(0.12)))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(isSelected ? Theme.accentColor : .clear, lineWidth: 2).padding(-3))
                Text(palette.name)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(height: 26, alignment: .top) // every tile reserves two lines so rows stay aligned
            }
            .frame(width: 80)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("theme-tile-\(palette.id)")
        .accessibilityLabel(palette.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct ThemeTileRow: View {
    let themes: [ThemePalette]
    @Binding var selection: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(themes) { palette in
                ThemeTileView(palette: palette, isSelected: palette.id == selection) { selection = palette.id }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}
