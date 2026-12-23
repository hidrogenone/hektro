import Foundation

/// The fields of a Claude Code hook payload that Hektro uses.
public struct HookEvent: Equatable, Sendable {
    public var name: String
    public var sessionId: String?
    public var notificationType: String?
    public var toolName: String?
    public var lastAssistantMessage: String?
    public var error: String?
    public var source: String?
    public var message: String?

    public init(name: String, sessionId: String? = nil, notificationType: String? = nil, toolName: String? = nil,
                lastAssistantMessage: String? = nil, error: String? = nil, source: String? = nil, message: String? = nil) {
        self.name = name; self.sessionId = sessionId; self.notificationType = notificationType; self.toolName = toolName
        self.lastAssistantMessage = lastAssistantMessage; self.error = error; self.source = source; self.message = message
    }
}

public struct HookMessage: Equatable, Sendable {
    public var consoleId: UUID
    public var agent: String
    public var event: HookEvent
}

public enum HookMessageDecoder {
    /// A session id becomes a `--resume` argument and part of a file name, so it must look like an id.
    static func safeSessionId(_ id: String) -> String? {
        guard (1...128).contains(id.utf8.count), !id.hasPrefix("-"),
              id.utf8.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 || $0 == 95 })
        else { return nil }
        return id
    }

    public static func decode(_ data: Data) -> HookMessage? {
        guard let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              envelope["v"] as? Int == 1,
              envelope["kind"] == nil, // a status-line frame (StatusLineMessageDecoder) is never a hook
              let idString = envelope["consoleId"] as? String, let consoleId = UUID(uuidString: idString),
              let agent = envelope["agent"] as? String,
              let payload = envelope["payload"] as? [String: Any],
              let name = payload["hook_event_name"] as? String else { return nil }
        let event = HookEvent(
            name: name,
            sessionId: (payload["session_id"] as? String).flatMap(safeSessionId),
            notificationType: payload["notification_type"] as? String,
            toolName: payload["tool_name"] as? String,
            lastAssistantMessage: payload["last_assistant_message"] as? String,
            error: payload["error"] as? String,
            source: payload["source"] as? String,
            message: payload["message"] as? String)
        return HookMessage(consoleId: consoleId, agent: agent, event: event)
    }
}
