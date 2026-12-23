// Packages/HidroVibeKit/Sources/HidroVibeKit/Send/OutputWatcher.swift
import Foundation

/// New console output as plain text, for "When output mentions…" loops. Fed on the
/// PTY read thread; `take()` hands out what arrived since the last take (newest 16 KB at most).
public final class OutputWatcher: @unchecked Sendable {
    public static let capacity = 16_384
    static let carryLimit = 4096
    private let lock = NSLock()
    private var pending = ""
    private var received = 0
    /// Bytes of an escape sequence split across two reads.
    private var carry: [UInt8] = []

    var carryCount: Int { lock.withLock { carry.count } }

    public init() {}

    /// Total bytes ever fed; reading it takes nothing away from `take()`.
    public var receivedBytes: Int { lock.withLock { received } }

    public func feed(_ bytes: ArraySlice<UInt8>) {
        lock.withLock {
            received += bytes.count
            let joined = carry + bytes
            let (text, rest) = Self.strip(joined)
            carry = rest.count > Self.carryLimit ? [] : rest // an unterminated sequence is dropped, not hoarded
            pending += text
            if pending.count > Self.capacity { pending = String(pending.suffix(Self.capacity)) }
        }
    }

    public func take() -> String {
        lock.withLock {
            defer { pending = "" }
            return pending
        }
    }

    /// Plain text of complete input (tests and one-shot use).
    public static func plainText(_ bytes: [UInt8]) -> String { strip(bytes).text }

    /// Removes CSI (ESC [ ... final), string sequences (OSC, DCS, SOS, PM, APC: ESC ] P X ^ _ ... BEL or
    /// ESC \), three-byte charset/line-attribute escapes (ESC ( ) * + - . / # plus one byte), other
    /// two-byte ESC sequences and C0 controls except LF and TAB; CR becomes LF. An unfinished escape
    /// sequence or an incomplete UTF-8 character at the end is returned as `rest` for the next read.
    static func strip(_ bytes: [UInt8]) -> (text: String, rest: [UInt8]) {
        var out: [UInt8] = []
        var i = 0
        func unfinished(_ from: Int) -> (text: String, rest: [UInt8]) {
            (String(decoding: out, as: UTF8.self), Array(bytes[from...]))
        }
        while i < bytes.count {
            let byte = bytes[i]
            if byte == 0x1B {
                guard i + 1 < bytes.count else { return unfinished(i) }
                let next = bytes[i + 1]
                if next == UInt8(ascii: "[") {
                    var j = i + 2
                    while j < bytes.count, !(0x40...0x7E).contains(bytes[j]) { j += 1 }
                    guard j < bytes.count else { return unfinished(i) }
                    i = j + 1
                } else if [UInt8(ascii: "]"), UInt8(ascii: "P"), UInt8(ascii: "X"), UInt8(ascii: "^"),
                          UInt8(ascii: "_")].contains(next) {
                    var j = i + 2
                    var end: Int?
                    while j < bytes.count {
                        if bytes[j] == 0x07 { end = j + 1; break }
                        if bytes[j] == 0x1B, j + 1 < bytes.count, bytes[j + 1] == UInt8(ascii: "\\") { end = j + 2; break }
                        j += 1
                    }
                    guard let end else { return unfinished(i) }
                    i = end
                } else if "()*+-./#".utf8.contains(next) {
                    guard i + 2 < bytes.count else { return unfinished(i) }
                    i += 3
                } else {
                    i += 2
                }
                continue
            }
            if byte == 0x0D { out.append(0x0A) }
            else if byte == 0x0A || byte == 0x09 || byte >= 0x20 && byte != 0x7F { out.append(byte) }
            i += 1
        }
        // An incomplete multi-byte character at the end waits for the next read.
        var held: [UInt8] = []
        var k = out.count - 1
        var back = 0
        while k >= 0, back < 3, out[k] & 0xC0 == 0x80 { k -= 1; back += 1 }
        if k >= 0, out[k] >= 0xC0 {
            let need = out[k] >= 0xF0 ? 4 : out[k] >= 0xE0 ? 3 : 2
            if out.count - k < need { held = Array(out[k...]); out.removeSubrange(k...) }
        }
        return (String(decoding: out, as: UTF8.self), held)
    }
}
