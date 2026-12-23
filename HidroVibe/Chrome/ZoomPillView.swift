import SwiftUI

struct ZoomPillView: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Button("−") { model.zoom(by: 0.8) }.buttonStyle(.plain)
            Text("\(model.zoomPercent)%").monospacedDigit().accessibilityIdentifier("zoom-label")
            Button("+") { model.zoom(by: 1.25) }.buttonStyle(.plain)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Theme.textColor)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Theme.cardColor, in: Capsule())
        .overlay(Capsule().stroke(Theme.hairlineColor, lineWidth: 1))
    }
}
