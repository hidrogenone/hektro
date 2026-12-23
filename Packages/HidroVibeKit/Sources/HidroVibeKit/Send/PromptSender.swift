// Packages/HidroVibeKit/Sources/HidroVibeKit/Send/PromptSender.swift
import Foundation

/// How text reaches a console as if typed: one bracketed paste, Enter a moment later.
public enum PromptSender {
    public static let pasteStart: [UInt8] = Array("\u{1b}[200~".utf8)
    public static let pasteEnd: [UInt8] = Array("\u{1b}[201~".utf8)
    /// Between the paste and Enter, so the TUI has taken the paste in before the submit.
    public static let submitDelay: Duration = .milliseconds(150)

    /// CRLF and CR become LF (a CR inside the paste would submit early); ESC and the other C0
    /// controls except LF and TAB are removed (a pasted ESC[201~ would end the paste early).
    public static func pasteBytes(_ text: String) -> [UInt8] {
        let normalised = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let body = Array(normalised.utf8).filter { $0 == 0x0A || $0 == 0x09 || $0 >= 0x20 && $0 != 0x7F }
        return pasteStart + body + pasteEnd
    }
}
