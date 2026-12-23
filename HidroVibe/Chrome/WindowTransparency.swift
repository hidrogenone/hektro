import AppKit
import HidroVibeKit
import SwiftUI

/// Window transparency: the desktop shows through the board, blurred. Cards and
/// terminals keep their own opaque backgrounds.
struct WindowTransparencyBackground: NSViewRepresentable {
    let amount: Double

    final class HostView: NSVisualEffectView, ThemeAware {
        var amount: Double = 0 { didSet { sync() } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            sync()
        }

        func applyTheme() { sync() }

        private func sync() {
            isHidden = amount <= 0
            guard let window else { return }
            window.isOpaque = amount <= 0
            window.backgroundColor = amount > 0 ? .clear : Theme.canvas
        }
    }

    func makeNSView(context: Context) -> HostView {
        let view = HostView()
        view.blendingMode = .behindWindow
        view.material = .hudWindow
        view.state = .active
        view.amount = amount
        return view
    }

    func updateNSView(_ view: HostView, context: Context) {
        view.amount = amount
    }
}
