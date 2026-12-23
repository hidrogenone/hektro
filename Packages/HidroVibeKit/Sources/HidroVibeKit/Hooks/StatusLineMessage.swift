import Foundation

/// A status-line frame from `hv-hook claude statusline`.
public struct StatusLineMessage: Equatable, Sendable {
    public var consoleId: UUID
    public var snapshot: UsageSnapshot

    public init(consoleId: UUID, snapshot: UsageSnapshot) {
        self.consoleId = consoleId; self.snapshot = snapshot
    }
}

public enum StatusLineMessageDecoder {
    /// `{"v":1,"consoleId":…,"agent":"claude","kind":"status","payload":{…}}`; anything else → nil.
    public static func decode(_ data: Data) -> StatusLineMessage? {
        guard let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              envelope["v"] as? Int == 1,
              envelope["kind"] as? String == "status",
              envelope["agent"] as? String == "claude",
              let idString = envelope["consoleId"] as? String, let consoleId = UUID(uuidString: idString),
              let payload = envelope["payload"] as? [String: Any] else { return nil }
        return StatusLineMessage(consoleId: consoleId, snapshot: UsageSnapshot.parse(statusLine: payload))
    }
}
