import Foundation
import Testing
@testable import HidroVibeKit

@Suite("TokenCapture")
struct TokenCaptureTests {
    static let body = String(repeating: "Ab3_-", count: 6)          // 30 token characters
    static let token = "sk-ant-oat01-" + body                       // 43 characters
    func bytes(_ text: String) -> ArraySlice<UInt8> { Array(text.utf8)[...] }

    // The real geometry: a 108-character token in a PTY of 88 columns prints its
    // first 87 characters on one line, wraps, and prints the last 21 on the next.
    static let real = "sk-ant-oat01-" + String(repeating: "Ab3_-", count: 19) // 13 + 95 = 108
    static let head = String(real.prefix(87))
    static let tail = String(real.dropFirst(87))

    @Test func theRealGeometryIsWhatTheSpikeMeasured() {
        #expect(Self.real.count == ClaudeToken.expectedLength)
        #expect(Self.head.count == 87 && Self.tail.count == 21)
        #expect(ClaudeToken.isPlausible(Self.real))
    }

    @Test func aPlainLine() {
        var capture = TokenCapture(expectedLength: Self.token.count)
        #expect(capture.feed(bytes("Your token:\r\n\r\n\(Self.token)\r\n\r\nStore it safely.\r\n")) == Self.token)
    }

    @Test func colouredAndCursorMoved() {
        var capture = TokenCapture(expectedLength: Self.token.count)
        let text = "\u{1B}[2K\u{1B}[1G\u{1B}[1m\u{1B}[38;2;215;119;87m\(Self.token)\u{1B}[39m\u{1B}[22m\r\n"
        #expect(capture.feed(bytes(text)) == Self.token)
    }

    @Test func splitAcrossTwoReads() {
        var capture = TokenCapture(expectedLength: Self.token.count)
        #expect(capture.feed(bytes("Token: " + String(Self.token.prefix(20)))) == nil)
        #expect(capture.feed(bytes(String(Self.token.dropFirst(20)) + "\r\n")) == Self.token)
    }

    @Test func wrappedAtTheTerminalWidthWithIndentation() {
        var capture = TokenCapture(expectedLength: Self.token.count)
        let head = String(Self.token.prefix(25)), tail = String(Self.token.dropFirst(25))
        let text = "  \(head)\r\n  \(tail)\r\n\r\nStore it safely"
        #expect(capture.feed(bytes(text)) == Self.token)
    }

    // (a) What `claude setup-token` prints at 88 columns.
    @Test func theRealWrappedTokenIsCaptured() {
        var capture = TokenCapture()
        let text = "Your OAuth token (valid for 1 year):\r\n\r\n\(Self.head)\r\n\(Self.tail)\r\n\r\nStore the token securely"
        #expect(capture.feed(bytes(text)) == Self.real)
    }

    // (b) The first read ends right after the wrap.
    @Test func aReadThatEndsAtTheWrapWaitsForTheRest() {
        var capture = TokenCapture()
        #expect(capture.feed(bytes("\r\n\(Self.head)\r\n")) == nil)
        #expect(capture.feed(bytes("\(Self.tail)\r\n\r\nStore the token securely")) == Self.real)
    }

    // (c) A token longer than expected is never cut to 108 characters.
    @Test func aLongerTokenIsNotCut() {
        var capture = TokenCapture()
        let longer = Self.real + "xy"
        #expect(capture.feed(bytes("\(String(longer.prefix(87)))\r\n\(String(longer.dropFirst(87)))\r\n\r\nStore")) == nil)
        var unwrapped = TokenCapture()
        #expect(unwrapped.feed(bytes(longer + "\r\n")) == nil)
    }

    // (d) 108 token characters at the very end of a read may continue in the next one.
    @Test func aTokenAtTheEndOfAReadWaitsForWhatFollows() {
        var capture = TokenCapture()
        #expect(capture.feed(bytes("\(Self.head)\r\n\(Self.tail)")) == nil)
        #expect(capture.feed(bytes("\r\n\r\nStore the token securely")) == Self.real)
        var longer = TokenCapture()
        #expect(longer.feed(bytes("\(Self.head)\r\n\(Self.tail)")) == nil)
        #expect(longer.feed(bytes("Zz\r\n")) == nil) // it was longer after all
    }

    // A line break after the 108th character looks like a wrap: the length guard stops the join, so the
    // next line is never appended; a token character right after the 108th means a longer token, never a cut.
    @Test func neverTakesTheNextLineWhenTheTokenIsComplete() {
        var capture = TokenCapture()
        #expect(capture.feed(bytes("\(Self.head)\r\n\(Self.tail)\r\nStore it safely")) == Self.real)
        var glued = TokenCapture()
        #expect(glued.feed(bytes("\(Self.head)\r\n\(Self.tail)Store it safely\r\n")) == nil)
    }

    // ESC counts as what follows the token, even when letters come right after the sequence.
    @Test func anEscapeRightAfterTheTokenEndsIt() {
        var capture = TokenCapture()
        #expect(capture.feed(bytes("\(Self.head)\r\n\(Self.tail)\u{1B}[0m\r\n")) == Self.real)
        var moved = TokenCapture()
        #expect(moved.feed(bytes("\(Self.head)\r\n\(Self.tail)\u{1B}[24;1HStore the token securely")) == Self.real)
        var cut = TokenCapture()
        #expect(cut.feed(bytes("\(Self.head)\r\n\(Self.tail)\u{1B}")) == Self.real) // the rest of the sequence is still on its way
    }

    @Test func escapesAroundTheWrapAreNotPartOfTheToken() {
        var capture = TokenCapture()
        let text = "\u{1B}[1m\(Self.head)\u{1B}[22m\r\n\u{1B}[1m  \(Self.tail)\u{1B}[22m\r\n\r\nStore the token securely"
        #expect(capture.feed(bytes(text)) == Self.real)
        var midToken = TokenCapture()
        let split = "\(String(Self.real.prefix(40)))\u{1B}[38;5;208m\(String(Self.real.dropFirst(40)))\r\n"
        #expect(midToken.feed(bytes(split)) == Self.real)
    }

    @Test func aTokenThatEndsTooEarlyIsNotTaken() {
        var capture = TokenCapture(expectedLength: Self.token.count + 5)
        #expect(capture.feed(bytes(Self.token + " done\r\n")) == nil)
    }

    @Test func noTokenAndOnlyOnce() {
        var capture = TokenCapture(expectedLength: Self.token.count)
        #expect(capture.feed(bytes("Opening browser to sign in…\r\n")) == nil)
        #expect(capture.feed(bytes(Self.token + "\r\n")) == Self.token)
        #expect(capture.feed(bytes(Self.token + "\r\n")) == nil)
    }
}
