import AppKit
import SwiftUI

/// The tab the right edge shows while the pointer is there and Notes is closed: a click opens the panel.
struct NotesEdgeTab: View {
    let notes: NotesModel
    /// How close to the window's right edge the pointer has to be.
    static let zone: CGFloat = 44

    var body: some View {
        Button { notes.open() } label: {
            VStack(spacing: 6) {
                Image(systemName: "note.text").font(.system(size: 14, weight: .semibold))
                Text("⌘4").font(.system(size: 9, weight: .medium)).foregroundStyle(Color(nsColor: Theme.textDim))
            }
            .foregroundStyle(Theme.accentColor)
            .frame(width: 34, height: 72)
            .background(Theme.cardColor, in: UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 10))
            .overlay(UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 10).stroke(Theme.accentColor, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open Notes (⌘4)")
        .accessibilityIdentifier("notes-edge-tab")
        .accessibilityLabel("Open Notes")
    }
}

/// Tells when the pointer is over it without ever taking a click: a tracking area on a view no hit test finds.
struct EdgeHoverSensor: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> Sensor {
        let view = Sensor()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: Sensor, context: Context) { view.onChange = onChange }

    final class Sensor: NSView {
        var onChange: ((Bool) -> Void)?
        private var area: NSTrackingArea?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            // assumeInside off: AppKit sends mouseEntered when the area appears under a resting pointer.
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(area)
            self.area = area
        }

        override func mouseEntered(with event: NSEvent) { onChange?(true) }
        override func mouseExited(with event: NSEvent) { onChange?(false) }
    }
}
