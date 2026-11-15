import Foundation

/// Requests the app sends to a shim's control socket (one per connection).
public struct ShimRequest: Codable {
    public enum Op: String, Codable {
        /// Current screen analysis.
        case state
        /// Raw visible lines (diagnostics only, never stored).
        case lines
        /// Pick a menu option, only if the same menu is still on screen.
        case answer
        /// Press Esc on a menu, only if the same menu is still on screen.
        case cancel
        /// Cycle Shift+Tab until the footer shows the target mode.
        case setMode
        /// Type a slash command + Enter, only if the input box is visible and empty.
        case command
        /// Type a free-text answer into a menu's "Type something." entry + Enter, only if that
        /// entry is the one currently highlighted (reached via .answer first).
        case answerText
        /// Diagnostics only: send raw bytes with no guard at all. Not used by the app.
        case rawKeys
    }

    public var op: Op
    public var option: Int?
    public var expectTitle: String?
    public var mode: PermissionMode?
    public var text: String?

    public init(op: Op, option: Int? = nil, expectTitle: String? = nil, mode: PermissionMode? = nil, text: String? = nil) {
        self.op = op
        self.option = option
        self.expectTitle = expectTitle
        self.mode = mode
        self.text = text
    }
}

public struct ShimResponse: Codable {
    public var ok: Bool
    public var error: String?
    public var state: ScreenState?
    public var lines: [String]?
    public var claudePid: Int32?

    public init(ok: Bool, error: String? = nil, state: ScreenState? = nil, lines: [String]? = nil, claudePid: Int32? = nil) {
        self.ok = ok
        self.error = error
        self.state = state
        self.lines = lines
        self.claudePid = claudePid
    }
}

public enum ShimClient {
    public static func send(claudePid: Int32, _ req: ShimRequest, timeoutMs: Int = 500) -> ShimResponse? {
        UnixSocket.request(path: Paths.shimSocket(claudePid: claudePid), req, timeoutMs: timeoutMs)
    }

    public static func isAvailable(claudePid: Int32) -> Bool {
        FileManager.default.fileExists(atPath: Paths.shimSocket(claudePid: claudePid))
    }
}

/// Key sequences sent to Claude Code's TUI.
public enum Keys {
    public static let enter = "\r"
    public static let escape = "\u{1B}"
    public static let shiftTab = "\u{1B}[Z"
}
