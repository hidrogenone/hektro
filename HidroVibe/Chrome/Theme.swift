import AppKit
import HidroVibeKit
import SwiftUI

/// Colour tokens of the active theme. The names
/// are the ones every view already uses; they now read `ThemeStore`, so SwiftUI views update by
/// themselves and AppKit views re-read them in `applyTheme()`. Agent colours stay distinct from the
/// accent in every theme (Codex is blue on purpose).
@MainActor
enum Theme {
    nonisolated static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        RGB(hex, alpha: Double(alpha)).nsColor
    }

    private static var palette: ThemePalette { ThemeStore.shared.resolved.chrome }

    static var canvas: NSColor { palette.canvas.nsColor }
    /// The board's own fill: the canvas, see-through by the Window transparency setting.
    static var boardCanvas: NSColor {
        palette.canvas.withAlpha(1 - ThemeStore.shared.prefs.board.transparency).nsColor
    }
    static var gridDot: NSColor { palette.gridDot.nsColor }
    static var card: NSColor { palette.card.nsColor }
    /// The terminal's background, so a card and its terminal cannot drift apart.
    static var terminalBackground: NSColor { ThemeStore.shared.resolved.terminal.background.nsColor }
    static var hairline: NSColor { palette.hairline.nsColor }
    static var accent: NSColor { palette.accent.nsColor }
    static var onAccent: NSColor { palette.onAccent.nsColor }
    static var brand: NSColor { palette.brand.nsColor }
    static var onBrand: NSColor { palette.onBrand.nsColor }
    static var claude: NSColor { palette.claude.nsColor }
    static var codex: NSColor { palette.codex.nsColor }
    static var shell: NSColor { palette.shell.nsColor }
    static var text: NSColor { palette.text.nsColor }
    static var textDim: NSColor { palette.textDim.nsColor }
    static var needsYou: NSColor { palette.needsYou.nsColor }
    static var error: NSColor { palette.error.nsColor }
    static var live: NSColor { palette.live.nsColor }

    static var accentColor: Color { Color(nsColor: accent) }
    static var onAccentColor: Color { Color(nsColor: onAccent) }
    static var brandColor: Color { Color(nsColor: brand) }
    static var onBrandColor: Color { Color(nsColor: onBrand) }
    static var textColor: Color { Color(nsColor: text) }
    static var cardColor: Color { Color(nsColor: card) }
    static var hairlineColor: Color { Color(nsColor: hairline) }
}

extension RGB {
    var color: Color { Color(nsColor: nsColor) }
}
