import Foundation

/// One usage window as Claude reports it to its status line.
public struct UsageWindow: Equatable, Sendable, Codable {
    /// 0...100, rounded.
    public var percent: Int
    public var resetsAt: Date?

    public init(percent: Int, resetsAt: Date? = nil) {
        self.percent = percent; self.resetsAt = resetsAt
    }
}

/// A model-scoped weekly window (`rate_limits.model_scoped[]`), e.g. "Fable".
public struct ScopedUsageWindow: Equatable, Sendable, Codable {
    public var label: String
    public var window: UsageWindow

    public init(label: String, window: UsageWindow) {
        self.label = label; self.window = window
    }
}

/// The limits in one status-line payload. Every part is optional: Claude sends limits only for Pro/Max sign-ins and
/// only after the session's first API response.
public struct UsageSnapshot: Equatable, Sendable {
    public static let maxScopedWindows = 4
    public static let maxLabelLength = 40

    public var fiveHour: UsageWindow?
    public var sevenDay: UsageWindow?
    public var modelScoped: [ScopedUsageWindow]

    public init(fiveHour: UsageWindow? = nil, sevenDay: UsageWindow? = nil, modelScoped: [ScopedUsageWindow] = []) {
        self.fiveHour = fiveHour; self.sevenDay = sevenDay; self.modelScoped = modelScoped
    }

    public var hasLimits: Bool { fiveHour != nil || sevenDay != nil || !modelScoped.isEmpty }

    /// Reads `rate_limits` from a decoded status-line object. Anything malformed is left out, never thrown.
    public static func parse(statusLine object: [String: Any]) -> UsageSnapshot {
        guard let limits = object["rate_limits"] as? [String: Any] else { return UsageSnapshot() }
        var snapshot = UsageSnapshot(fiveHour: window(limits["five_hour"], percentKey: "used_percentage"),
                                     sevenDay: window(limits["seven_day"], percentKey: "used_percentage"))
        for raw in limits["model_scoped"] as? [Any] ?? [] {
            guard snapshot.modelScoped.count < maxScopedWindows,
                  let entry = raw as? [String: Any],
                  let label = cleanLabel(entry["display_name"]),
                  let window = window(entry, percentKey: "utilization") else { continue }
            snapshot.modelScoped.append(ScopedUsageWindow(label: label, window: window))
        }
        return snapshot
    }

    static func window(_ raw: Any?, percentKey: String) -> UsageWindow? {
        guard let entry = raw as? [String: Any], let percent = percent(entry[percentKey]) else { return nil }
        return UsageWindow(percent: percent, resetsAt: date(entry["resets_at"]))
    }

    /// A finite number, clamped to 0...100 and rounded. JSON booleans arrive as NSNumber too: refused.
    static func percent(_ raw: Any?) -> Int? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let value = number.doubleValue
        guard value.isFinite else { return nil }
        return Int(min(100, max(0, value)).rounded())
    }

    /// Epoch seconds (five_hour / seven_day) or an ISO 8601 string (model_scoped); both are accepted everywhere.
    static func date(_ raw: Any?) -> Date? {
        if let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            let seconds = number.doubleValue
            return seconds.isFinite && seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
        }
        guard let text = raw as? String, text.count <= 64 else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    /// Without control characters, trimmed, at most `maxLabelLength` characters; empty → nil.
    static func cleanLabel(_ raw: Any?) -> String? {
        guard let text = raw as? String else { return nil }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        let label = String(String(scalars).trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxLabelLength))
        return label.isEmpty ? nil : label
    }
}
