import HidroVibeKit
import SwiftUI

/// Bottom-right usage pill: one segment per Claude account; a click opens the details.
/// Hidden until a Claude console has sent its first status line (on this launch or a saved one).
struct UsagePillView: View {
    let model: AppModel
    @State private var open = false

    var body: some View {
        // Reset times move with the clock, not only with new numbers.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let segments = UsagePresenter.segments(model.usage, accounts: model.usageAccounts,
                                                   names: model.claudeAccounts.name(of:), now: context.date)
            if !segments.isEmpty {
                Button { open.toggle() } label: {
                    HStack(spacing: 8) {
                        ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                            if index > 0 { Rectangle().fill(Theme.hairlineColor).frame(width: 1, height: 12) }
                            Text(segment.text).foregroundStyle(UsageColors.color(segment.level))
                        }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Theme.cardColor, in: Capsule())
                    .overlay(Capsule().stroke(open ? Theme.accentColor : Theme.hairlineColor, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("usage-pill")
                .accessibilityLabel(segments.map(\.text).joined(separator: ", "))
                .popover(isPresented: $open, arrowEdge: .top) { UsagePopoverView(model: model) }
            }
        }
    }
}

/// Per account: current session, current week, model weeks, reset times and when numbers last changed.
struct UsagePopoverView: View {
    let model: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let accounts = UsagePresenter.details(model.usage, accounts: model.usageAccounts,
                                                  names: model.claudeAccounts.name(of:), now: context.date)
            VStack(alignment: .leading, spacing: 14) {
                Text("Usage").font(.system(size: 13, weight: .bold))
                ForEach(accounts) { account in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(account.name).font(.system(size: 12, weight: .semibold))
                        ForEach(account.rows) { row in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(row.title)
                                    Spacer(minLength: 16)
                                    Text(row.value).monospacedDigit()
                                        .foregroundStyle(UsageColors.color(UsagePresenter.level([row.percent])))
                                }
                                if let percent = row.percent { UsageMeter(percent: percent) }
                                if let reset = row.reset {
                                    Text(reset).font(.system(size: 11)).foregroundStyle(Color(nsColor: Theme.textDim))
                                }
                            }
                        }
                        Text(account.updated).font(.system(size: 11)).foregroundStyle(Color(nsColor: Theme.textDim))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("usage-account")
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.textColor)
            .padding(16)
            .frame(width: 280)
            .background(Theme.cardColor)
        }
    }
}

/// Five steps, like the design mock (42 % = three of five).
struct UsageMeter: View {
    let percent: Int

    var body: some View {
        let filled = min(5, max(0, Int((Double(percent) / 20).rounded(.up))))
        HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(index < filled ? UsageColors.color(UsagePresenter.level([percent])) : Theme.hairlineColor)
                    .frame(height: 5)
            }
        }
    }
}

@MainActor
enum UsageColors {
    static func color(_ level: UsageLevel) -> Color {
        switch level {
        case .normal: Theme.textColor
        case .warning: Color(nsColor: Theme.needsYou)
        case .critical: Color(nsColor: Theme.error)
        }
    }
}
