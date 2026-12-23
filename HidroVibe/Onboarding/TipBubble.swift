import SwiftUI

/// A one-time tip next to the control it explains.
struct TipBubble: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lightbulb").foregroundStyle(Theme.accentColor)
            Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Button { onDismiss() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                .buttonStyle(.plain).accessibilityLabel("Dismiss tip")
        }
        .foregroundStyle(Theme.textColor)
        .padding(10)
        .frame(maxWidth: 260, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.hairlineColor, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tip-bubble")
    }
}
