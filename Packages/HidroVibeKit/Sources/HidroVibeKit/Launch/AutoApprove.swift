import Foundation

/// The permission mode a console is actually launched with.
///
/// Auto-approve (`bypassPermissions` for Claude, YOLO for Codex) is gated by a Settings opt-in. A
/// card that stored the mode while the opt-in was on is launched without it once the opt-in is off;
/// its stored value is kept, so turning the opt-in back on restores it.
public enum AutoApprove {
    public static let offNotice = "Auto-approve is off in Settings — started without it."

    /// True for the modes the Settings opt-in gates.
    public static func isGated(_ mode: PermissionMode?) -> Bool { mode == .bypassPermissions }

    /// `stored` when allowed or not gated; otherwise an explicit `.default` and `downgraded == true`.
    /// Not nil: with no `--permission-mode` Claude uses the user's own `defaultMode`, which can be
    /// `bypassPermissions` itself, and the off notice would be untrue (Codex: no YOLO flag either way).
    public static func effective(_ stored: PermissionMode?, allowed: Bool) -> (mode: PermissionMode?, downgraded: Bool) {
        isGated(stored) && !allowed ? (.default, true) : (stored, false)
    }
}
