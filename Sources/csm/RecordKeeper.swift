import CSMCore
import Foundation

/// Keeps this session's `OpenRecord` while it's open (restore after a restart), from inside its own wrapper, so
/// it doesn't depend on the menu-bar app being alive at shutdown. The record goes away only when the user ends
/// the session; a restart, a closed tab, a quit terminal or a crash leaves it behind with an end time.
final class RecordKeeper {
    /// How often the registry and the screen are looked at.
    static let checkInterval: Double = 2

    private let claudePid: pid_t
    private var record: OpenRecord
    private var written: OpenRecord?
    private var lastCheck = 0.0
    private var lastSweep = 0.0

    init(claudePid: pid_t, args: [String], now: Double = Date().timeIntervalSince1970) {
        let me = getpid()
        self.claudePid = claudePid
        let host = ProcessTree.hostApp(of: me)
        let session = SavedSession(sessionId: "", cwd: FileManager.default.currentDirectoryPath,
                                   mode: Restore.requestedMode(args: args),  // until the screen shows one
                                   terminal: TerminalKind(hostAppPath: host?.path),
                                   lastUsed: now * 1000)
        // The terminal app instance: once it's gone (quit, crashed), the session is offered for restore.
        // Tests stand in a process of their own with `CSM_TERMINAL_PID`.
        let forced = ProcessInfo.processInfo.environment["CSM_TERMINAL_PID"].flatMap { Int32($0) }
        let terminalPid = forced ?? host?.pid
        record = OpenRecord(loginId: Restore.currentLoginId(), shimPid: me, claudePid: claudePid, heartbeat: now,
                            session: session, terminalPid: terminalPid,
                            terminalStarted: terminalPid.flatMap(ProcessTree.startTime))
    }

    /// From the shim's loop: cheap unless a check is due.
    func tick(screen: Screen, now: Double = Date().timeIntervalSince1970) {
        guard now - lastCheck >= Self.checkInterval else { return }
        lastCheck = now
        // Session id, name and last use come from Claude's registry (read-only); `/clear` switches the id here.
        if let entry = Registry.entry(pid: claudePid) {
            record.session.sessionId = entry.sessionId
            record.session.name = entry.name
            if let used = entry.statusUpdatedAt ?? entry.startedAt { record.session.lastUsed = used }
            // cwd stays the launch folder: Claude files the conversation under it, `--resume` looks there.
        }
        if let mode = ScreenAnalysis.analyze(screen.lines()).mode { record.session.mode = mode }
        guard !record.session.sessionId.isEmpty else { return }  // nothing to resume yet

        // Written when something changed, and as a heartbeat (its time stands for "still open" after a forced
        // power-off, where nothing gets to write an end time).
        var unchanged = record
        unchanged.heartbeat = written?.heartbeat ?? 0
        if unchanged != written || now - (written?.heartbeat ?? 0) >= Restore.heartbeat {
            record.heartbeat = now
            save()
        }
        if now - lastSweep >= OpenRecords.sweepInterval {
            lastSweep = now
            OpenRecords.sweep(currentLoginId: record.loginId, now: now)
        }
    }

    /// When the session ends. Returns what happened to the record, for the exit log.
    func finish(status: Int32?, signals: [String], terminalClosed: Bool, now: Double = Date().timeIntervalSince1970) -> String? {
        guard written != nil else { return nil }
        if Restore.isDeliberateEnd(status: status, signals: signals, terminalClosed: terminalClosed) {
            OpenRecords.remove(loginId: record.loginId, claudePid: claudePid)
            return "record removed (ended by the user)"
        }
        record.session.endedAt = now
        record.heartbeat = now
        save()
        return "record kept for restore"
    }

    private func save() {
        OpenRecords.write(record)
        written = record
    }
}
