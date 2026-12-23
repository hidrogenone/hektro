import AppKit

/// A monospaced font the Terminal pane can offer.
public struct TerminalFontChoice: Equatable, Sendable, Identifiable {
    public var postScriptName: String
    public var displayName: String
    public var id: String { postScriptName }
}

public enum TerminalFonts {
    /// Installed fixed-pitch fonts, regular weight and upright only, one per display name, sorted.
    @MainActor public static func available() -> [TerminalFontChoice] {
        let manager = NSFontManager.shared
        var seen = Set<String>()
        return (manager.availableFontNames(with: .fixedPitchFontMask) ?? [])
            .compactMap { name -> TerminalFontChoice? in
                guard let font = NSFont(name: name, size: 12) else { return nil }
                let traits = manager.traits(of: font)
                guard !traits.contains(.boldFontMask), !traits.contains(.italicFontMask),
                      manager.weight(of: font) == 5 else { return nil }
                let display = font.displayName ?? name
                guard seen.insert(display).inserted else { return nil }
                return TerminalFontChoice(postScriptName: name, displayName: display)
            }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }
}
