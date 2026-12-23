import Foundation

/// Finds the token `claude setup-token` prints, in raw terminal output. The token has a
/// fixed length, so a line break inside it is a wrap and is skipped, and nothing past
/// that length is ever taken. The token is accepted only when the character right after its last one
/// is not a token character: output that ends there waits for the next read, and a token character
/// there means a longer token than expected, which is never cut (the sheet offers the paste field).
/// Returns the token once.
public struct TokenCapture: Sendable {
    public let expectedLength: Int
    private var text = ""
    private var done = false
    /// Output kept while looking; the token is short, so older output is dropped.
    static let window = 64 * 1024

    public init(expectedLength: Int = ClaudeToken.expectedLength) {
        self.expectedLength = expectedLength
    }

    public mutating func feed(_ bytes: ArraySlice<UInt8>) -> String? {
        guard !done else { return nil }
        text += String(decoding: bytes, as: UTF8.self)
        if text.utf8.count > Self.window { text = String(text.suffix(Self.window / 2)) }
        let plain = Self.markEscapes(text)
        guard let start = plain.range(of: ClaudeToken.prefix, options: .backwards)?.lowerBound else { return nil }
        var token = ""
        var index = start
        while index < plain.endIndex, token.count < expectedLength {
            let character = plain[index]
            if ClaudeToken.allowed.contains(character) {
                token.append(character)
                index = plain.index(after: index)
            } else if character == Self.escape {
                // A colour change or cursor move inside the token is not part of it.
                index = plain.index(after: index)
            } else if character == "\r" || character == "\n" || character == "\r\n" {
                // A wrap: skip the break, the next line's indentation and its escapes.
                index = plain.index(after: index)
                while index < plain.endIndex, [" ", "\r", "\n", "\r\n", Self.escape].contains(plain[index]) {
                    index = plain.index(after: index)
                }
            } else {
                break
            }
        }
        guard token.count == expectedLength, ClaudeToken.isPlausible(token) else { return nil }
        // The character right after the last one decides, nothing skipped: none yet → wait for the next
        // read; a token character → the token is longer than expected, never cut; anything else (a line
        // break, an escape, a space) → the token ends here.
        guard index < plain.endIndex, !ClaudeToken.allowed.contains(plain[index]) else { return nil }
        done = true
        text = ""
        return token
    }

    /// What an escape sequence becomes in the text the token is looked for in.
    static let escape: Character = "\u{1B}"

    /// Turns each CSI (`ESC [ … final`), OSC (`ESC ] … BEL` or `ESC \`) and two-byte escape into one
    /// ESC, so the token's end can still see that an escape followed it; an ESC cut off at the end of
    /// a read is kept as one too.
    static func markEscapes(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var scalars = text.unicodeScalars.makeIterator()
        while let scalar = scalars.next() {
            guard scalar == "\u{1B}" else { out.append(scalar); continue }
            out.append(scalar)
            guard let kind = scalars.next() else { break }
            if kind == "[" {
                while let s = scalars.next(), !(0x40...0x7E).contains(s.value) {}
            } else if kind == "]" {
                while let s = scalars.next() {
                    if s == "\u{07}" { break }
                    if s == "\u{1B}" { _ = scalars.next(); break }
                }
            }
        }
        return String(out)
    }
}
