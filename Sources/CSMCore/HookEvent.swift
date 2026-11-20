import Foundation

/// Minimal event forwarded from a hook to the app.
/// Only short labels leave the hook: never tool output, file contents or full prompts
/// (sessions may handle sensitive data).
public struct HookEvent: Codable, Equatable {
    public var sessionId: String
    public var event: String
    public var claudePid: Int32
    public var cwd: String?
    public var toolName: String?
    public var target: String?
    public var permissionMode: String?
    public var notificationType: String?
    public var message: String?
    /// Git branch of `cwd`, read by the hook (which has the terminal's folder access).
    public var branch: String?
    public var time: Double

    public init(sessionId: String, event: String, claudePid: Int32, cwd: String? = nil, toolName: String? = nil,
                target: String? = nil, permissionMode: String? = nil, notificationType: String? = nil,
                message: String? = nil, branch: String? = nil, time: Double = Date().timeIntervalSince1970) {
        self.sessionId = sessionId
        self.event = event
        self.claudePid = claudePid
        self.cwd = cwd
        self.toolName = toolName
        self.target = target
        self.permissionMode = permissionMode
        self.notificationType = notificationType
        self.message = message
        self.branch = branch
        self.time = time
    }

    /// Build an event from the raw hook stdin payload.
    public static func from(payload: [String: Any], claudePid: Int32) -> HookEvent? {
        guard let sessionId = payload["session_id"] as? String,
              let event = payload["hook_event_name"] as? String
        else { return nil }
        let toolName = payload["tool_name"] as? String
        let toolInput = payload["tool_input"] as? [String: Any]
        return HookEvent(
            sessionId: sessionId,
            event: event,
            claudePid: claudePid,
            cwd: payload["cwd"] as? String,
            toolName: toolName,
            target: toolName.flatMap { summarizeTarget(tool: $0, input: toolInput ?? [:]) },
            permissionMode: payload["permission_mode"] as? String,
            notificationType: payload["notification_type"] as? String,
            message: (payload["message"] as? String).map { truncate($0, 120) },
            branch: GitBranch.read(cwd: payload["cwd"] as? String)
        )
    }

    /// Short human label for what a tool call touches.
    public static func summarizeTarget(tool: String, input: [String: Any]) -> String? {
        if let path = (input["file_path"] ?? input["notebook_path"] ?? input["path"]) as? String {
            return shortPath(path)
        }
        if let command = input["command"] as? String {
            let firstLine = command.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? command
            return truncate(firstLine, 80)
        }
        if let pattern = input["pattern"] as? String { return truncate(pattern, 60) }
        if let url = input["url"] as? String { return URL(string: url)?.host ?? truncate(url, 60) }
        if let query = input["query"] as? String { return truncate(query, 60) }
        if let description = input["description"] as? String { return truncate(description, 60) }
        return nil
    }

    static func shortPath(_ path: String) -> String {
        let parts = path.split(separator: "/")
        return parts.suffix(2).joined(separator: "/")
    }

    public static func truncate(_ s: String, _ max: Int) -> String {
        let clean = s.replacingOccurrences(of: "\n", with: " ")
        return clean.count <= max ? clean : String(clean.prefix(max - 1)) + "…"
    }
}
