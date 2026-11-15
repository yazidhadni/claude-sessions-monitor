import Foundation

/// Session-only settings the shim passes to Claude with `--settings`.
/// They add our observe-only hooks; the user's own settings files are never written.
public enum HookSettings {
    public static let events = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest",
        "Notification", "Stop", "SubagentStop", "SessionEnd",
    ]

    public static func json(csmPath: String = Paths.csmBinary) -> Data {
        let command = "'\(csmPath)' hook"
        var hooks: [String: Any] = [:]
        for event in events {
            hooks[event] = [["matcher": "", "hooks": [["type": "command", "command": command, "timeout": 5]]]]
        }
        let settings: [String: Any] = ["hooks": hooks]
        return (try? JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    /// Write the settings file if missing or stale.
    public static func ensureFile() {
        let data = json()
        if FileManager.default.contents(atPath: Paths.hookSettings) != data {
            Paths.ensureDirectories()
            FileManager.default.createFile(atPath: Paths.hookSettings, contents: data, attributes: [.posixPermissions: 0o600])
        }
    }
}

/// Optional user config (`~/.claude-sessions-monitor/config.json`).
public struct Config: Codable {
    /// Absolute path of the real Claude Code binary; auto-detected when nil.
    public var realClaude: String?

    public static func load() -> Config {
        guard let data = FileManager.default.contents(atPath: Paths.config),
              let config = try? JSONDecoder().decode(Config.self, from: data)
        else { return Config() }
        return config
    }
}
