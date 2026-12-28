import Foundation

// Restore after shutdown: each wrapper keeps a record of its open session (OpenRecords.swift); after a restart /
// logout the app offers to reopen what was left with `claude --resume <id>`. Pure or plain file IO: unit-testable.

/// Terminal a restored session reopens in. VS Code's integrated terminal and anything else → Terminal.app.
public enum TerminalKind: String, Codable {
    case terminal
    case iterm

    public init(hostAppPath: String?) {
        self = (hostAppPath as NSString?)?.lastPathComponent == "iTerm.app" ? .iterm : .terminal
    }
}

/// One session as remembered for a restore.
public struct SavedSession: Codable, Equatable, Identifiable {
    public var id: String { sessionId }
    public var sessionId: String
    public var cwd: String
    public var name: String?
    /// The name was typed in the app but Claude hadn't applied it yet: re-applied after the restore.
    public var renamePending: Bool
    public var mode: PermissionMode?
    public var terminal: TerminalKind
    /// Registry ms timestamp of the last use (same as `Session.lastUsed`).
    public var lastUsed: Double
    /// Seconds since 1970 when the session disappeared; nil while it's live.
    public var endedAt: Double?

    public init(sessionId: String, cwd: String, name: String? = nil, renamePending: Bool = false,
                mode: PermissionMode? = nil, terminal: TerminalKind = .terminal, lastUsed: Double = 0,
                endedAt: Double? = nil) {
        self.sessionId = sessionId
        self.cwd = cwd
        self.name = name
        self.renamePending = renamePending
        self.mode = mode
        self.terminal = terminal
        self.lastUsed = lastUsed
        self.endedAt = endedAt
    }

    /// The mode the session reopens in: never bypass.
    public var restoredMode: PermissionMode? { mode == .bypassPermissions ? .manual : mode }

    public var shortCwd: String { cwd.replacingOccurrences(of: Paths.home, with: "~") }
    public var displayName: String { name ?? URL(fileURLWithPath: cwd).lastPathComponent }
}

/// Sessions offered for restore, kept until restored, dismissed or expired (`restore-offer.json`).
public struct RestoreOffer: Codable, Equatable {
    public var createdAt: Double
    public var sessions: [SavedSession]

    public init(createdAt: Double, sessions: [SavedSession]) {
        self.createdAt = createdAt
        self.sessions = sessions
    }

    /// A still-pending offer is never replaced by an empty one (two restarts in a row): new candidates are merged
    /// in by id. Offers older than `Restore.offerLifetime` are dropped.
    public static func merged(pending: RestoreOffer?, new: [SavedSession], now: Double) -> RestoreOffer? {
        var byId: [String: SavedSession] = [:]
        if let pending, now - pending.createdAt < Restore.offerLifetime {
            for s in pending.sessions { byId[s.sessionId] = s }
        }
        for s in new { byId[s.sessionId] = s }
        guard !byId.isEmpty else { return nil }
        let createdAt = new.isEmpty ? (pending?.createdAt ?? now) : now
        return RestoreOffer(createdAt: createdAt, sessions: Restore.mostRecentFirst(Array(byId.values)))
    }
}

public enum Restore {
    /// A session that ended this long before the last moment of its login (the shutdown) is not offered: that
    /// tab was closed earlier.
    public static let endedGrace: Double = 90
    public static let offerLifetime: Double = 3 * 24 * 3600
    /// A transcript written this long after its login's last moment means the session lived on: not offered.
    public static let usedAfterSlack: Double = 5 * 60
    /// Each shim re-saves its record at least this often, so its time stays close to a forced power-off.
    public static let heartbeat: Double = 60

    /// Did the user end the session themselves? Claude exited on its own (`/exit`, Ctrl-C twice — those reach
    /// Claude as keys, not signals —, `/logout`, any exit code) while the wrapper got no signal and its terminal
    /// was still there. A closed tab, Terminal quitting at shutdown (SIGHUP), SIGTERM or a crash by signal → no.
    public static func isDeliberateEnd(status: Int32?, signals: [String], terminalClosed: Bool) -> Bool {
        guard let status, status & 0x7F == 0 else { return false }
        return signals.isEmpty && !terminalClosed
    }

    /// Mode asked for on Claude's command line.
    public static func requestedMode(args: [String]) -> PermissionMode? {
        if args.contains("--dangerously-skip-permissions") { return .bypassPermissions }
        for (i, a) in args.enumerated() {
            if a == "--permission-mode", i + 1 < args.count { return PermissionMode(hookValue: args[i + 1]) }
            if a.hasPrefix("--permission-mode=") { return PermissionMode(hookValue: String(a.dropFirst(18))) }
        }
        return nil
    }

    /// Sessions to offer: those still open when a previous login ended (restart, shutdown, logout, forced off), or
    /// when the terminal app hosting them went away during this login (`quitTerminal`: quit or crashed, its
    /// wrapper dead), from the shims' records. Pure.
    /// - Each ending (a login, or one terminal app instance) has a last moment, its latest `endedAt ?? heartbeat`;
    ///   records ended well before it don't count (tabs closed earlier).
    /// - Not running now, has a transcript, not written to after that ending (`transcriptModified` is nil
    ///   when there is none: nothing was ever sent, it can't be resumed).
    /// - One per session id (the most recently used), pending renames applied, most recent first.
    public static func offer(records: [OpenRecord], currentLoginId: String, liveIds: Set<String>,
                             pendingNames: [String: String], transcriptModified: (String) -> Double?,
                             now: Double, quitTerminal: (OpenRecord) -> Bool = { _ in false }) -> [SavedSession] {
        let ended = records.filter { r in
            !r.session.sessionId.isEmpty && (r.loginId != currentLoginId || quitTerminal(r))
        }
        let lastMoment = Dictionary(grouping: ended, by: { ending($0, currentLoginId: currentLoginId) })
            .mapValues { $0.map(\.lastSeen).max() ?? 0 }
        var byId: [String: SavedSession] = [:]
        for r in ended {
            let end = lastMoment[ending(r, currentLoginId: currentLoginId)] ?? 0
            guard now - end < offerLifetime, r.lastSeen >= end - (endedGrace + heartbeat) else { continue }
            var s = r.session
            guard !liveIds.contains(s.sessionId), let modified = transcriptModified(s.sessionId),
                  modified <= end + usedAfterSlack else { continue }
            if let name = pendingNames[s.sessionId] {
                s.name = name
                s.renamePending = true
            }
            if let other = byId[s.sessionId], other.lastUsed >= s.lastUsed { continue }
            byId[s.sessionId] = s
        }
        return mostRecentFirst(Array(byId.values))
    }

    /// What ended a record's session: its login, or (this login) its terminal app instance.
    static func ending(_ r: OpenRecord, currentLoginId: String) -> String {
        guard r.loginId == currentLoginId else { return r.loginId }
        return "\(r.loginId) terminal \(r.terminalPid ?? 0)@\(Int(r.terminalStarted ?? 0))"
    }

    static func mostRecentFirst(_ sessions: [SavedSession]) -> [SavedSession] {
        sessions.sorted { a, b in a.lastUsed != b.lastUsed ? a.lastUsed > b.lastUsed : a.sessionId < b.sessionId }
    }

    // MARK: Command

    /// `--permission-mode` value. The CLI says "manual" where hooks / our enum say "default"; bypass is never
    /// re-granted on its own.
    public static func cliMode(_ mode: PermissionMode) -> String {
        switch mode {
        case .manual, .bypassPermissions: return "manual"
        default: return mode.rawValue
        }
    }

    /// The zsh script a restored tab runs: it deletes itself, goes to the session's folder and resumes it through
    /// the shim. A script rather than a typed command so the user's shell never parses the folder name (fish quotes
    /// differently from POSIX shells). nil when something can't be passed safely.
    public static func script(for s: SavedSession, shim: String) -> String? {
        guard isValidSessionId(s.sessionId), !hasControlCharacters(s.cwd), !hasControlCharacters(shim) else { return nil }
        var resume = "\(shellQuote(shim)) --resume \(s.sessionId)"
        if let mode = s.restoredMode { resume += " --permission-mode \(cliMode(mode))" }
        return "rm -f -- \"$0\"\ncd -- \(shellQuote(s.cwd)) && \(resume)\n"
    }

    /// The line typed into the new tab: `/bin/zsh <script>`. The tab's own shell stays when Claude exits.
    /// Only plain path characters, so it reads the same in any shell; nil otherwise.
    public static func launchLine(scriptPath: String) -> String? {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-+@ ")
        guard !scriptPath.isEmpty, scriptPath.unicodeScalars.allSatisfy({ plain.contains($0) }) else { return nil }
        return scriptPath.contains(" ") ? "/bin/zsh \"\(scriptPath)\"" : "/bin/zsh \(scriptPath)"
    }

    /// Write the restore script for `s` under our run directory (owner-only) and return the line to type.
    public static func prepare(_ s: SavedSession, shim: String = Paths.claudeShim, directory: String = Paths.run) -> (path: String, line: String)? {
        let path = "\(directory)/restore-\(s.sessionId).zsh"
        guard let body = script(for: s, shim: shim), let line = launchLine(scriptPath: path) else { return nil }
        Paths.ensureDirectories()
        unlink(path)
        guard FileManager.default.createFile(atPath: path, contents: Data(body.utf8), attributes: [.posixPermissions: 0o600])
        else { return nil }
        return (path, line)
    }

    /// Scripts never run (the tab didn't open): removed at app start.
    public static func sweepScripts(directory: String = Paths.run, olderThan age: Double = 600) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: directory) else { return }
        for name in names where name.hasPrefix("restore-") && name.hasSuffix(".zsh") {
            let path = "\(directory)/\(name)"
            let modified = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date ?? .distantPast
            if Date().timeIntervalSince(modified) > age { unlink(path) }
        }
    }

    public static func isValidSessionId(_ id: String) -> Bool {
        id.count == 36 && id.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "0123456789abcdefABCDEF-").contains($0) }
    }

    public static func hasControlCharacters(_ s: String) -> Bool {
        s.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// POSIX single quotes: `it's` → `'it'\''s'`.
    public static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// AppleScript string literal.
    public static func appleScriptLiteral(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // MARK: System facts

    /// Boot + login session id. `kern.bootsessionuuid` changes at each boot (not at sleep/wake, unlike a
    /// clock-derived boot time); the audit session id changes at each login.
    public static func currentLoginId() -> String {
        // Tests pretend a restart with another id.
        if let forced = ProcessInfo.processInfo.environment["CSM_LOGIN_ID"], !forced.isEmpty { return forced }
        let boot = sysctlString("kern.bootsessionuuid") ?? "boot-\(Int(bootTime()))"
        var info = auditinfo_addr()
        let asid = getaudit_addr(&info, Int32(MemoryLayout<auditinfo_addr>.size)) == 0 ? "\(info.ai_asid)" : "?"
        return "\(boot)/\(asid)"
    }

    /// Seconds since 1970 when this Mac booted.
    public static func bootTime() -> Double {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0 else { return 0 }
        return Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000
    }

    static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let s = String(cString: buffer)
        return s.isEmpty ? nil : s
    }

    /// Claude keeps a transcript per session under `~/.claude/projects/<folder>/<id>.jsonl` (read-only here):
    /// when it was last written, nil if there is none (nothing was ever sent, it can't be resumed).
    public static func transcriptModified(sessionId: String, projectsDir: String = Paths.claudeProjects) -> Double? {
        guard isValidSessionId(sessionId),
              let folders = try? FileManager.default.contentsOfDirectory(atPath: projectsDir) else { return nil }
        for folder in folders {
            let path = "\(projectsDir)/\(folder)/\(sessionId).jsonl"
            if let date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date {
                return date.timeIntervalSince1970
            }
        }
        return nil
    }
}

/// Small owner-only JSON files under our root, written atomically.
public enum JSONFile {
    public static func load<T: Decodable>(_ type: T.Type, from path: String) -> T? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// false when it couldn't be written (disk full, permissions).
    @discardableResult
    public static func save<T: Encodable>(_ value: T, to path: String) -> Bool {
        Paths.ensureDirectories()
        guard let data = try? JSONEncoder().encode(value) else { return false }
        let tmp = "\(path).tmp-\(getpid())"
        guard FileManager.default.createFile(atPath: tmp, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
        guard rename(tmp, path) == 0 else {
            unlink(tmp)
            return false
        }
        return true
    }

    public static func remove(_ path: String) {
        unlink(path)
    }
}
