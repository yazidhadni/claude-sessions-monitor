import Foundation

/// Every file this tool owns lives under `~/.claude-sessions-monitor`.
/// Claude Code's own files (`~/.claude/...`) are only ever read.
public enum Paths {
    public static let home = FileManager.default.homeDirectoryForCurrentUser.path

    /// Overridable for tests (`CSM_ROOT`); inherited by hooks through Claude's environment.
    public static let root = ProcessInfo.processInfo.environment["CSM_ROOT"] ?? "\(home)/.claude-sessions-monitor"
    public static let bin = "\(root)/bin"
    public static let run = "\(root)/run"
    public static let csmBinary = "\(bin)/csm"
    public static let claudeShim = "\(bin)/claude"
    public static let hookSettings = "\(root)/hook-settings.json"
    public static let config = "\(root)/config.json"
    public static let pendingNames = "\(root)/pending-names.json"
    /// One record per open wrapped session, kept by its shim (restore after a restart).
    public static let openRecords = "\(root)/open"
    /// Written by the first version of restore (app-side snapshot); removed at app start.
    public static let legacyOpenSessions = "\(root)/open-sessions.json"
    /// Sessions offered for restore after a restart, until restored or dismissed.
    public static let restoreOffer = "\(root)/restore-offer.json"

    /// Socket the app listens on for hook events.
    public static let appSocket = "\(run)/app.sock"

    /// Socket a shim listens on, keyed by the pid of the real Claude process it wraps.
    public static func shimSocket(claudePid: Int32) -> String {
        "\(run)/shim-\(claudePid).sock"
    }

    /// Claude Code's live session registry (read-only).
    public static let claudeSessions = "\(home)/.claude/sessions"
    public static let claudeUserSettings = "\(home)/.claude/settings.json"
    /// Claude Code's transcripts, one folder per project (read-only, only checked for existence).
    public static let claudeProjects = "\(home)/.claude/projects"

    public static let zshrc = "\(home)/.zshrc"
    public static let appInstallDir = "\(home)/Applications"
    public static let appName = "ClaudeSessionsMonitor.app"

    /// Create our private directories with owner-only permissions.
    public static func ensureDirectories() {
        let fm = FileManager.default
        for dir in [root, bin, run, openRecords] {
            try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            chmod(dir, 0o700)
        }
    }
}
