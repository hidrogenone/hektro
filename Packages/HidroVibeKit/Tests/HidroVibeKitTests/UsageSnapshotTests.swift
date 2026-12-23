import Foundation
import Testing
@testable import HidroVibeKit

@Suite("Usage snapshot")
struct UsageSnapshotTests {
    func object(_ json: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    /// Shape of claude 2.1.300's status-line input.
    static let realShaped = #"""
    {"session_id":"S1","model":{"id":"claude-opus-5-5","display_name":"Opus 5.5"},
     "rate_limits":{"five_hour":{"used_percentage":42.4,"resets_at":1792100400},
                    "seven_day":{"used_percentage":17.6,"resets_at":1792400000},
                    "model_scoped":[{"display_name":"Fable","utilization":7,"resets_at":"2026-10-22T06:00:00.000Z"}]}}
    """#

    @Test func readsAllThreeWindows() throws {
        let s = UsageSnapshot.parse(statusLine: try object(Self.realShaped))
        #expect(s.fiveHour == UsageWindow(percent: 42, resetsAt: Date(timeIntervalSince1970: 1792100400)))
        #expect(s.sevenDay == UsageWindow(percent: 18, resetsAt: Date(timeIntervalSince1970: 1792400000)))
        let iso = ISO8601DateFormatter().date(from: "2026-10-22T06:00:00Z")
        #expect(s.modelScoped == [ScopedUsageWindow(label: "Fable", window: UsageWindow(percent: 7, resetsAt: iso))])
        #expect(s.hasLimits)
    }

    @Test func noRateLimitsMeansNoLimits() throws {
        #expect(UsageSnapshot.parse(statusLine: try object(#"{"session_id":"S1"}"#)) == UsageSnapshot())
        #expect(!UsageSnapshot().hasLimits)
        #expect(UsageSnapshot.parse(statusLine: try object(#"{"rate_limits":"x"}"#)) == UsageSnapshot())
    }

    @Test func percentIsClampedRoundedAndMustBeANumber() throws {
        let s = UsageSnapshot.parse(statusLine: try object(
            #"{"rate_limits":{"five_hour":{"used_percentage":140},"seven_day":{"used_percentage":-3}}}"#))
        #expect(s.fiveHour?.percent == 100)
        #expect(s.sevenDay?.percent == 0)
        for bad in [#""42""#, "true", "null", "{}"] {
            let t = UsageSnapshot.parse(statusLine: try object(#"{"rate_limits":{"five_hour":{"used_percentage":\#(bad)}}}"#))
            #expect(t.fiveHour == nil, "\(bad)")
        }
    }

    @Test func resetAcceptsEpochOrIsoAndDropsJunk() throws {
        let s = UsageSnapshot.parse(statusLine: try object(
            #"{"rate_limits":{"five_hour":{"used_percentage":1,"resets_at":"2026-10-15T18:40:00Z"},"seven_day":{"used_percentage":2,"resets_at":"soon"}}}"#))
        #expect(s.fiveHour?.resetsAt == ISO8601DateFormatter().date(from: "2026-10-15T18:40:00Z"))
        #expect(s.sevenDay == UsageWindow(percent: 2, resetsAt: nil))
        let zero = UsageSnapshot.parse(statusLine: try object(#"{"rate_limits":{"five_hour":{"used_percentage":1,"resets_at":0}}}"#))
        #expect(zero.fiveHour == UsageWindow(percent: 1, resetsAt: nil))
    }

    @Test func scopedWindowsAreBoundedAndCleaned() throws {
        let long = String(repeating: "x", count: 90)
        var entries = [#"{"display_name":"  Fable\n","utilization":5}"#, #"{"display_name":"","utilization":5}"#,
                       #"{"display_name":"Null","utilization":null}"#, #"{"utilization":5}"#,
                       #"{"display_name":"\#(long)","utilization":5}"#]
        entries += (1...6).map { #"{"display_name":"M\#($0)","utilization":\#($0)}"# }
        let s = UsageSnapshot.parse(statusLine: try object(
            #"{"rate_limits":{"model_scoped":[\#(entries.joined(separator: ","))]}}"#))
        #expect(s.modelScoped.map(\.label) == ["Fable", String(repeating: "x", count: 40), "M1", "M2"])
        #expect(s.fiveHour == nil && s.hasLimits)
    }

    @Test func statusFramesDecodeAndTheHookDecoderRefusesThem() throws {
        let id = UUID()
        let frame = #"{"v":1,"consoleId":"\#(id.uuidString)","agent":"claude","kind":"status","payload":\#(Self.realShaped)}"#
        let message = try #require(StatusLineMessageDecoder.decode(Data(frame.utf8)))
        #expect(message.consoleId == id)
        #expect(message.snapshot.fiveHour?.percent == 42)
        #expect(HookMessageDecoder.decode(Data(frame.utf8)) == nil)
        // A status payload that also carries hook_event_name is still only a status frame.
        let named = frame.replacingOccurrences(of: #""session_id":"S1""#, with: #""hook_event_name":"Status","session_id":"S1""#)
        #expect(HookMessageDecoder.decode(Data(named.utf8)) == nil)
        #expect(StatusLineMessageDecoder.decode(Data(named.utf8)) != nil)
    }

    @Test func statusDecoderRefusesJunk() {
        let id = UUID().uuidString
        for junk in [#"{"v":1,"consoleId":"\#(id)","agent":"claude","payload":{}}"#,
                     #"{"v":2,"consoleId":"\#(id)","agent":"claude","kind":"status","payload":{}}"#,
                     #"{"v":1,"consoleId":"nope","agent":"claude","kind":"status","payload":{}}"#,
                     #"{"v":1,"consoleId":"\#(id)","agent":"codex","kind":"status","payload":{}}"#,
                     #"{"v":1,"consoleId":"\#(id)","agent":"claude","kind":"status","payload":null}"#,
                     "not json"] {
            #expect(StatusLineMessageDecoder.decode(Data(junk.utf8)) == nil, "\(junk)")
        }
    }
}
