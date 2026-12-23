import AppKit
import SwiftUI

/// What a left-rail button does, shown in a bubble beside it on hover. The rail is icons only and a
/// native help tag waits about a second and only names the button, so the user could not tell what
/// an icon does without clicking it.
struct RailTip: Equatable {
    let title: String
    let detail: String
    var shortcut: String? = nil

    static let select = RailTip(title: "Select", detail: "The pointer: click a card to pick it, drag its top bar to move it.")
    static let newConsole = RailTip(title: "New console",
                                    detail: "Start Claude Code, Codex or a Terminal on this board. ⌘N starts Claude Code.")
    static let fitAll = RailTip(title: "Fit all", detail: "Zoom the board so every card is in view.", shortcut: "⌘1")
    static let arrange = RailTip(title: "Arrange in grid",
                                 detail: "Rows of cards sized like the selected one, or the one you're typing in.",
                                 shortcut: "⌘2")
    static let team = RailTip(title: "New team", detail: "Start several consoles at once, in one frame with a shared role.")
    static let orchestrator = RailTip(title: "New orchestrator",
                                      detail: "A card that types to every console linked to it, or to one with @name.")
    static let map = RailTip(title: "Board map",
                             detail: "Every console at a glance: who works, who needs you, who is idle or finished.")
    static let loops = RailTip(title: "Loops",
                               detail: "Send an instruction on a timer, when an agent finishes, or on matching output.")
    static let more = RailTip(title: "More", detail: "Pause, resume or stop every console; deploy or save a board preset.")
    /// The practice board's menu has no presets.
    static let morePractice = RailTip(title: "More", detail: "Pause, resume or stop every console on this board.")

    /// Top to bottom, as the rail shows them.
    static let rail: [RailTip] = [select, newConsole, fitAll, arrange, team, orchestrator, map, loops, more]

    /// Long enough that sweeping the pointer down the rail does not flash every bubble.
    static let delay: Duration = .milliseconds(250)
    /// Once a bubble was up, the next icon answers at once, like a toolbar.
    static let warmWindow: TimeInterval = 0.6
}

extension EnvironmentValues {
    /// Keeps the bubble with this title up without a pointer (tests render the rail with it).
    @Entry var railTipPinned: String? = nil
}

struct RailTipBubble: View {
    let tip: RailTip
    static let width: CGFloat = 230

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(tip.title).font(.system(size: 12, weight: .semibold))
                if let shortcut = tip.shortcut {
                    Text(shortcut).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textColor.opacity(0.6))
                }
            }
            Text(tip.detail).font(.system(size: 11)).foregroundStyle(Theme.textColor.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Theme.textColor)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(width: Self.width, alignment: .leading)
        // Solid card colour, not material: the bubble sits over terminal text and must read in every theme.
        .background(Theme.cardColor, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.hairlineColor, lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 6, y: 2) // theme-audit: allow (neutral drop shadow)
    }
}

@MainActor
private enum RailTipClock {
    static var lastHidden: Date = .distantPast
    static var isWarm: Bool { Date().timeIntervalSince(lastHidden) < RailTip.warmWindow }
}

private struct RailTipModifier: ViewModifier {
    let tip: RailTip
    @State private var hovering = false
    @State private var shown = false
    /// Set by a press, cleared when the pointer leaves: the bubble stays away once its button was used.
    @State private var dismissed = false
    @Environment(\.railTipPinned) private var pinned

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .task(id: hovering) {
                guard hovering else {
                    dismissed = false
                    hide()
                    return
                }
                // A press opens a menu, popover or sheet over the bubble, and AppKit may not report the
                // pointer leaving while it is up, so the press itself hides the bubble. The monitor only
                // watches; the event goes on to the button unchanged.
                let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { event in
                    MainActor.assumeIsolated {
                        dismissed = true
                        hide()
                    }
                    return event
                }
                defer { monitor.map(NSEvent.removeMonitor) }
                if !RailTipClock.isWarm { try? await Task.sleep(for: RailTip.delay) }
                if !Task.isCancelled && !dismissed { shown = true }
                // Keep the monitor until the pointer leaves (the task is cancelled then).
                try? await Task.sleep(for: .seconds(24 * 3600))
            }
            // Right of the rail: the 30 pt button, the rail's 8 pt padding and an 8 pt gap.
            .overlay(alignment: .leading) {
                if shown || pinned == tip.title {
                    RailTipBubble(tip: tip).fixedSize().offset(x: 46).allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel(tip.title)
            .accessibilityHint(tip.detail)
    }

    private func hide() {
        if shown { RailTipClock.lastHidden = Date() }
        shown = false
    }
}

extension View {
    func railTip(_ tip: RailTip) -> some View { modifier(RailTipModifier(tip: tip)) }
}
