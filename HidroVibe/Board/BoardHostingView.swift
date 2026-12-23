import AppKit
import SwiftUI

/// Hosts SwiftUI on the zoomable board. The board zooms by scaling its clip view, and SwiftUI maps
/// pointer locations inside a hosting view as if nothing above it were scaled: at any zoom but
/// 100 % its own hit test misses the AppKit controls inside it by the zoom factor (13 Oct 2026: a
/// click on the orchestrator's message field landed on the card body; at 80 % no point of the
/// field could be clicked). AppKit's own conversion is right at every zoom, so a click on an AppKit
/// control (a text field, its editor, a button) goes to that control; anything else stays with
/// SwiftUI. Interactive content on the board must therefore be AppKit-backed (see `BoardButton`).
@MainActor
final class BoardHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let local = convert(point, from: superview)
        if bounds.contains(local) {
            for subview in subviews.reversed() where !subview.isHidden {
                if let hit = subview.hitTest(local), isControl(hit) { return hit }
            }
        }
        return super.hitTest(point)
    }

    /// True for a control, a field editor, or a view inside either (below this hosting view).
    private func isControl(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let candidate = current, candidate !== self {
            if candidate is NSControl || candidate is NSText { return true }
            current = candidate.superview
        }
        return false
    }
}

/// An AppKit button for SwiftUI content on the board. `BoardHostingView` hands it the click at any
/// zoom; a SwiftUI `Button` there is missed whenever the board is not at 100 %.
struct BoardButton: NSViewRepresentable {
    enum Look {
        case push
        /// A filled push button (SwiftUI's `.borderedProminent` with a tint).
        case prominent(NSColor)
        /// A borderless SF Symbol; `title` becomes its accessibility label.
        case icon(String, size: CGFloat, tint: NSColor)
    }

    let title: String
    var look: Look = .push
    var small = false
    var enabled = true
    var keyEquivalent = ""
    var help: String?
    var identifier: String?
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "", target: context.coordinator, action: #selector(Coordinator.press))
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        button.controlSize = small ? .small : .regular
        switch look {
        case .push, .prominent:
            button.isBordered = true
            button.bezelStyle = .push
            button.image = nil
            button.title = title
            button.font = .systemFont(ofSize: NSFont.systemFontSize(for: button.controlSize))
            if case .prominent(let color) = look { button.bezelColor = color } else { button.bezelColor = nil }
        case .icon(let symbol, let size, let tint):
            button.isBordered = false
            button.title = ""
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .regular))
            button.imagePosition = .imageOnly
            button.contentTintColor = tint
        }
        button.isEnabled = enabled
        button.keyEquivalent = keyEquivalent
        button.toolTip = help
        button.setAccessibilityLabel(title)
        button.setAccessibilityIdentifier(identifier)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSButton, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }

    @MainActor
    final class Coordinator: NSObject {
        var action: () -> Void = {}
        @objc func press() { action() }
    }
}
