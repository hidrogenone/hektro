import AppKit

/// An AppKit view that copies theme colours into layers or controls and must copy them again when
/// the theme or a board setting changes. SwiftUI views read `Theme` in `body` and need
/// nothing.
@MainActor
public protocol ThemeAware: AnyObject {
    func applyTheme()
}

@MainActor
public enum ThemeApplier {
    /// Calls `applyTheme()` on `root` and every `ThemeAware` view under it, parents first, and marks
    /// every view for redisplay so views that draw (the board's dot grid) repaint.
    public static func apply(to root: NSView) {
        (root as? ThemeAware)?.applyTheme()
        root.needsDisplay = true
        for subview in root.subviews { apply(to: subview) }
    }

    /// Every window's whole view tree, title-bar area included (the content view's superview).
    public static func apply(to windows: [NSWindow]) {
        for window in windows {
            guard let content = window.contentView else { continue }
            apply(to: content.superview ?? content)
        }
    }
}
