import AppKit

/// An sRGB colour as 0xRRGGBB plus alpha. Plain data, so the kit can check contrast in tests.
public struct RGB: Equatable, Hashable, Sendable, CustomStringConvertible {
    public var hex: UInt32
    public var alpha: Double

    public init(_ hex: UInt32, alpha: Double = 1) {
        self.hex = hex
        self.alpha = alpha
    }

    public var red: Double { Double((hex >> 16) & 0xff) / 255 }
    public var green: Double { Double((hex >> 8) & 0xff) / 255 }
    public var blue: Double { Double(hex & 0xff) / 255 }

    public func withAlpha(_ alpha: Double) -> RGB { RGB(hex, alpha: alpha) }

    /// WCAG 2.x relative luminance; alpha is ignored.
    public var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2.x contrast ratio, 1...21.
    public func contrast(with other: RGB) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }

    public var description: String {
        String(format: "#%06x", hex) + (alpha < 1 ? String(format: "@%.2f", alpha) : "")
    }
}

/// The terminal's own colours: background, default text and the 16 ANSI colours
/// (black, red, green, yellow, blue, magenta, cyan, white, then the 8 bright ones).
public struct TerminalPalette: Equatable, Sendable {
    public var background: RGB
    public var foreground: RGB
    public var ansi: [RGB]
}

/// One theme. Every token is set; nothing is optional.
public struct ThemePalette: Equatable, Sendable, Identifiable, CustomStringConvertible {
    public var id: String
    public var name: String
    public var isDark: Bool
    public var canvas: RGB
    public var gridDot: RGB
    public var card: RGB
    public var hairline: RGB
    public var text: RGB
    /// `textDim` is `text` at this alpha (0.55; High Contrast 0.75).
    public var textDimAlpha: Double
    public var accent: RGB
    /// Icons and text drawn on an accent fill.
    public var onAccent: RGB
    public var brand: RGB
    /// Text on a brand fill (badges).
    public var onBrand: RGB
    public var claude: RGB
    public var codex: RGB
    public var shell: RGB
    public var needsYou: RGB
    public var error: RGB
    public var live: RGB
    public var terminal: TerminalPalette

    public var textDim: RGB { text.withAlpha(textDimAlpha) }
    /// Terminal selection fill.
    public var selection: RGB { accent.withAlpha(0.30) }
    public var description: String { id }
}
