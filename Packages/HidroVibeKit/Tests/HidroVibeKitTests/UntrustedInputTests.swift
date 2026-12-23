import AppKit
import Testing
@testable import HidroVibeKit

@Suite("Untrusted input from programs")
struct UntrustedInputTests {
    @MainActor
    @Test func terminalLinksOpenOnlyWebAddresses() {
        let host = TerminalHost()
        var opened: [String] = []
        host.openURL = { opened.append($0.absoluteString) }
        for link in ["file:///tmp/x.command", "/Applications/Calculator.app", "ssh://host", "javascript:alert(1)", "https:", ""] {
            host.view.terminalDelegate?.requestOpenLink(source: host.view, link: link, params: [:])
        }
        #expect(opened.isEmpty)
        for link in ["https://example.com/a", "HTTP://example.com"] {
            host.view.terminalDelegate?.requestOpenLink(source: host.view, link: link, params: [:])
        }
        #expect(opened.count == 2)
    }

    @Test func aHookSessionIdMustLookLikeAnId() {
        for bad in ["", "-p", "--settings", "../../x", "a b", "a/b", String(repeating: "a", count: 129)] {
            #expect(HookMessageDecoder.safeSessionId(bad) == nil)
        }
        for good in ["7F9619FF-8B86-D011-B42D-00C04FC964FF", "S1", "a_b"] {
            #expect(HookMessageDecoder.safeSessionId(good) == good)
        }
    }
}
