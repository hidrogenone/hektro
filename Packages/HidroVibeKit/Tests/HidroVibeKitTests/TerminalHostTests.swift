import AppKit
import Testing
@testable import HidroVibeKit

@MainActor
@Suite("TerminalHost", .serialized)
struct TerminalHostTests {
    func makeHost() -> (TerminalHost, Box<[UInt8]>) {
        let host = TerminalHost()
        let sent = Box<[UInt8]>([])
        host.onInput = { sent.value.append(contentsOf: $0) }
        return (host, sent)
    }

    @Test func usesTheHidrogenOneTerminalColours() {
        let (host, _) = makeHost()
        func hex(_ color: NSColor) -> String {
            let c = color.usingColorSpace(.sRGB)!
            return String(format: "#%02x%02x%02x", Int((c.redComponent * 255).rounded()),
                          Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
        }
        #expect(hex(host.view.nativeBackgroundColor) == "#161618")
        #expect(hex(host.view.nativeForegroundColor) == "#f5f5f7")
        #expect(hex(TerminalHost.defaultBackground) == "#161618")
        #expect(hex(TerminalHost.defaultForeground) == "#f5f5f7")
    }

    @Test func answers7501ProbeBeforeDA1() async throws {
        let (host, sent) = makeHost()
        // Claude sends the 7501 probe and DA1 in one batch; the 7501 reply must come first.
        host.feed(Array("\u{1b}]7501;?\u{1b}\\\u{1b}[c".utf8)[...])
        try await eventuallyMain { String(decoding: sent.value, as: UTF8.self).contains("c") && sent.value.count > 8 }
        let reply = String(decoding: sent.value, as: UTF8.self)
        let probe = try #require(reply.range(of: "\u{1b}]7501;?"))
        let da1 = try #require(reply.range(of: "\u{1b}[?"))
        #expect(probe.lowerBound < da1.lowerBound)
    }

    @Test func reportsRootProgramStatus() async throws {
        let (host, _) = makeHost()
        let seen = Box<[ProgramStatusUpdate]>([])
        host.onProgramStatus = { seen.value.append($0) }
        host.feed(Array("\u{1b}]7501;state=working:app=claude-code\u{1b}\\".utf8)[...])
        try await eventuallyMain { seen.value.last?.state == "working" }
        // base64("approve Bash") = YXBwcm92ZSBCYXNo
        host.feed(Array("\u{1b}]7501;state=blocked:kind=permission:msg=YXBwcm92ZSBCYXNo:app=claude-code\u{1b}\\".utf8)[...])
        try await eventuallyMain { seen.value.last?.state == "blocked" }
        #expect(seen.value.last == ProgramStatusUpdate(state: "blocked", kind: "permission", message: "approve Bash"))
    }

    @Test func ignoresSubagentStatusRecords() async throws {
        let (host, _) = makeHost()
        let seen = Box<[ProgramStatusUpdate]>([])
        host.onProgramStatus = { seen.value.append($0) }
        host.feed(Array("\u{1b}]7501;state=working:id=sub/1:app=claude-code\u{1b}\\".utf8)[...])
        try await Task.sleep(for: .milliseconds(300))
        #expect(seen.value.isEmpty)
        // A root record arriving afterwards is the only update the host may report.
        host.feed(Array("\u{1b}]7501;state=working:app=claude-code\u{1b}\\".utf8)[...])
        try await eventuallyMain { !seen.value.isEmpty }
        try await Task.sleep(for: .milliseconds(100))
        #expect(seen.value == [ProgramStatusUpdate(state: "working", kind: nil, message: nil)])
    }

    @Test func surfacesOsc9NotificationsButNotProgress() async throws {
        let (host, _) = makeHost()
        let seen = Box<[TerminalNotification]>([])
        host.onNotification = { seen.value.append($0) }
        host.feed(Array("\u{1b}]9;4;1;50\u{7}\u{1b}]9;Approval requested: rm -rf build\u{7}".utf8)[...])
        try await eventuallyMain { !seen.value.isEmpty }
        #expect(seen.value == [TerminalNotification(code: 9, text: "Approval requested: rm -rf build")])
    }

    @Test func shiftEnterBecomesLineFeed() throws {
        let (host, sent) = makeHost()
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.shift], timestamp: 0,
            windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36))
        #expect(host.translateKeyDown(event))
        #expect(sent.value == [0x0A])
    }

    @Test func plainEnterIsNotTranslated() throws {
        let (host, sent) = makeHost()
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36))
        #expect(!host.translateKeyDown(event))
        #expect(sent.value.isEmpty)
    }

    // MARK: fix round 1

    private func enterKeyDown(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36))
    }

    @Test func shiftEnterWithCapsLockBecomesLineFeed() throws {
        let (host, sent) = makeHost()
        #expect(host.translateKeyDown(try enterKeyDown([.shift, .capsLock])))
        #expect(sent.value == [0x0A])
    }

    @Test func otherModifiersWithEnterAreNotTranslated() throws {
        let (host, sent) = makeHost()
        for flags: NSEvent.ModifierFlags in [[.shift, .command], [.shift, .option], [.shift, .control], [.command], [.capsLock]] {
            #expect(!host.translateKeyDown(try enterKeyDown(flags)))
        }
        #expect(sent.value.isEmpty)
    }

    @Test func kittyProtocolDisablesShiftEnterTranslation() async throws {
        let (host, sent) = makeHost()
        // Without the protocol the translation applies...
        #expect(host.view.keyboardEnhancementFlags.isEmpty)
        // ...and once the program pushes kitty flags (CSI > 1 u) SwiftTerm encodes Shift+Enter itself.
        host.feed(Array("\u{1b}[>1u".utf8)[...])
        try await eventuallyMain { !host.view.keyboardEnhancementFlags.isEmpty }
        sent.value.removeAll()
        #expect(!host.translateKeyDown(try enterKeyDown([.shift])))
        #expect(sent.value.isEmpty)
    }

    @Test func reportsClearedWhenTheRootRecordGoesAway() async throws {
        let (host, _) = makeHost()
        let seen = Box<[ProgramStatusUpdate]>([])
        host.onProgramStatus = { seen.value.append($0) }
        host.feed(Array("\u{1b}]7501;state=working:app=claude-code\u{1b}\\".utf8)[...])
        try await eventuallyMain { seen.value.last?.state == "working" }
        host.feed(Array("\u{1b}]7501;state=clear\u{1b}\\".utf8)[...])
        try await eventuallyMain { seen.value.last?.state == "cleared" }
        #expect(seen.value.last == ProgramStatusUpdate(state: "cleared", kind: nil, message: nil))
    }

    @Test func parsesOsc777Notify() {
        #expect(TerminalHost.notification(from: 777, payload: Array("notify;Title;Body".utf8))
            == TerminalNotification(code: 777, text: "Title: Body"))
        // Only a title, and a body that itself contains a semicolon.
        #expect(TerminalHost.notification(from: 777, payload: Array("notify;Title".utf8))
            == TerminalNotification(code: 777, text: "Title"))
        #expect(TerminalHost.notification(from: 777, payload: Array("notify;Title;a;b".utf8))
            == TerminalNotification(code: 777, text: "Title: a;b"))
        // Not a notify payload, and codes that are not notifications.
        #expect(TerminalHost.notification(from: 777, payload: Array("preexec".utf8)) == nil)
        #expect(TerminalHost.notification(from: 0, payload: Array("title".utf8)) == nil)
        #expect(TerminalHost.notification(from: 9, payload: Array("4;3;10".utf8)) == nil)
    }

    @Test func ignoresEmptyNotifications() {
        #expect(TerminalHost.notification(from: 9, payload: []) == nil)
        #expect(TerminalHost.notification(from: 9, payload: Array("  \t ".utf8)) == nil)
        #expect(TerminalHost.notification(from: 777, payload: Array("notify".utf8)) == nil)
        #expect(TerminalHost.notification(from: 777, payload: Array("notify;;".utf8)) == nil)
        #expect(TerminalHost.notification(from: 777, payload: Array("notify; ; ".utf8)) == nil)
    }

    @Test func printNoticeAndFeedWorkFromABackgroundThread() async throws {
        let (host, _) = makeHost()
        let ran = Box<Bool>(false)
        DispatchQueue.global().async {
            #expect(!Thread.isMainThread)
            host.feed(Array("from the feed\r\n".utf8)[...])
            host.printNotice("hello notice")
            ran.value = true
        }
        try await eventuallyMain {
            let text = host.view.visibleRowsText(0..<24).joined(separator: "\n")
            return ran.value && text.contains("from the feed") && text.contains("hello notice")
        }
    }
}
