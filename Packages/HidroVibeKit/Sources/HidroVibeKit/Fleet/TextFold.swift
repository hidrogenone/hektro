// Packages/HidroVibeKit/Sources/HidroVibeKit/Fleet/TextFold.swift
import Foundation

/// The comparison key for names and commands: case, diacritics (ă â î ș ț) and runs of spaces ignored.
public enum TextFold {
    public static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
