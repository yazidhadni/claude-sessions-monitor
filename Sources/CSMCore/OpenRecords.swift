import Foundation

/// One open session, as its own wrapper (the `csm` shim) records it: kept while the session is open and deleted
/// only when the user ends it on purpose. Whatever is left from a previous login is what a restart killed, so
/// restore doesn't depend on the menu-bar app being alive at shutdown.
public struct OpenRecord: Codable, Equatable {
    /// `Restore.currentLoginId()` when the shim started.
    public var loginId: String
    public var shimPid: Int32
    public var claudePid: Int32
    /// Last time the shim saw the session open.
    public var heartbeat: Double
    /// `sessionId` is empty until Claude has registered it; `endedAt` is set when it ended without the user.
    public var session: SavedSession
    /// The terminal app hosting the session (Terminal, iTerm, VS Code…): pid and start time. Once that app is gone
    /// (quit or crashed), the session is offered like after a restart. Nil in records of older shims.
    public var terminalPid: Int32?
    public var terminalStarted: Double?

    public init(loginId: String, shimPid: Int32, claudePid: Int32, heartbeat: Double, session: SavedSession,
                terminalPid: Int32? = nil, terminalStarted: Double? = nil) {
        self.loginId = loginId
        self.shimPid = shimPid
        self.claudePid = claudePid
        self.heartbeat = heartbeat
        self.session = session
        self.terminalPid = terminalPid
        self.terminalStarted = terminalStarted
    }

    /// When the session was last known to be open.
    public var lastSeen: Double { session.endedAt ?? heartbeat }
}

public enum OpenRecords {
    /// Clean up records of tabs closed during this login this often (app and every shim): the shorter, the less
    /// a tab closed just before a restart can look like one the restart killed.
    public static let sweepInterval: Double = 30

    /// `open/<login hash>-<claude pid>.json`: a pid reused after a reboot never lands on a previous login's record.
    public static func path(loginId: String, claudePid: Int32, directory: String = Paths.openRecords) -> String {
        "\(directory)/\(loginHash(loginId))-\(claudePid).json"
    }

    /// FNV-1a, 8 hex digits: stable across runs (unlike `hashValue`).
    static func loginHash(_ loginId: String) -> String {
        var h: UInt32 = 2_166_136_261
        for byte in loginId.utf8 { h = (h ^ UInt32(byte)) &* 16_777_619 }
        return String(format: "%08x", h)
    }

    public static func write(_ r: OpenRecord, directory: String = Paths.openRecords) {
        Paths.ensureDirectories()
        JSONFile.save(r, to: path(loginId: r.loginId, claudePid: r.claudePid, directory: directory))
    }

    public static func remove(loginId: String, claudePid: Int32, directory: String = Paths.openRecords) {
        JSONFile.remove(path(loginId: loginId, claudePid: claudePid, directory: directory))
    }

    /// Every record with its file path.
    public static func load(directory: String = Paths.openRecords) -> [(path: String, record: OpenRecord)] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return [] }
        return names.filter { $0.hasSuffix(".json") }.compactMap { name in
            let path = "\(directory)/\(name)"
            return JSONFile.load(OpenRecord.self, from: path).map { (path, $0) }
        }
    }

    /// Remove dead records of the current login: their tab was closed (or the shim died) without a restart.
    /// Records from other logins, and those whose terminal app is gone (quit or crashed), are left for the offer.
    /// `isAlive`: the record's wrapper is still running (not just a process that got its pid since).
    public static func sweep(currentLoginId: String, now: Double, directory: String = Paths.openRecords,
                             isAlive: (OpenRecord) -> Bool = wrapperAlive,
                             terminalGone: (OpenRecord) -> Bool = terminalGone) {
        for (path, r) in load(directory: directory) where r.loginId == currentLoginId {
            if !isAlive(r) && now - r.lastSeen > Restore.endedGrace && !terminalGone(r) { unlink(path) }
        }
    }

    /// The record's terminal app is no longer running: its pid is free or runs a process started at another time.
    /// False when unknown (older record, or no app found above the shim).
    public static func terminalGone(_ r: OpenRecord) -> Bool {
        guard let pid = r.terminalPid, let started = r.terminalStarted else { return false }
        guard Process.isAlive(pid), let now = ProcessTree.startTime(pid) else { return true }
        return abs(now - started) > 1
    }

    /// The shim is alive if its pid runs a process started before its last heartbeat: a pid reused by a newer
    /// process doesn't count.
    public static func wrapperAlive(_ r: OpenRecord) -> Bool {
        guard Process.isAlive(r.shimPid) else { return false }
        guard let started = ProcessTree.startTime(r.shimPid) else { return true }
        return started <= r.heartbeat + 1
    }

    /// The restore offer from what previous logins left open, or terminal apps quit during this login, merged
    /// into `restore-offer.json`. At app start and every `sweepInterval` while the app runs.
    /// The records it used are deleted only after the offer is saved (a crash in between can only repeat them,
    /// and the merge by id absorbs that). `dryRun` computes and describes only (`csm doctor`).
    /// `report`: one line per decision, also appended to `exits.log` unless dry run; with `logEmpty` false
    /// (periodic calls) nothing is logged when there was nothing to collect.
    public static func collectOffer(now: Double = Date().timeIntervalSince1970, liveIds: Set<String>,
                                    currentLoginId: String = Restore.currentLoginId(),
                                    directory: String = Paths.openRecords, offerPath: String = Paths.restoreOffer,
                                    pendingNames: [String: String] = PendingNames.load(),
                                    transcriptModified: (String) -> Double? = { Restore.transcriptModified(sessionId: $0) },
                                    isAlive: (OpenRecord) -> Bool = wrapperAlive,
                                    terminalGone: (OpenRecord) -> Bool = terminalGone,
                                    dryRun: Bool = false, logEmpty: Bool = true,
                                    log: (String) -> Void = ExitLog.append) -> (offer: RestoreOffer?, report: [String]) {
        let all = load(directory: directory)
        let previous = all.filter { $0.record.loginId != currentLoginId }
        let quitTerminal = all.filter { $0.record.loginId == currentLoginId && !isAlive($0.record) && terminalGone($0.record) }
        let quitPids = Set(quitTerminal.map(\.record.claudePid))
        let quit: (OpenRecord) -> Bool = { $0.loginId == currentLoginId && quitPids.contains($0.claudePid) }
        let used = previous + quitTerminal
        let records = used.map(\.record)
        let candidates = Restore.offer(records: records, currentLoginId: currentLoginId, liveIds: liveIds,
                                       pendingNames: pendingNames, transcriptModified: transcriptModified, now: now,
                                       quitTerminal: quit)
        let pending = JSONFile.load(RestoreOffer.self, from: offerPath).flatMap { now - $0.createdAt < Restore.offerLifetime ? $0 : nil }
        let offer = RestoreOffer.merged(pending: pending, new: candidates, now: now)

        var report: [String] = []
        if used.isEmpty {
            if logEmpty { report.append("restore: no records from a previous login or a quit terminal") }
        } else {
            let offered = Set(candidates.map(\.sessionId))
            func line(_ group: [(path: String, record: OpenRecord)], _ what: String) {
                guard !group.isEmpty else { return }
                let ids = Set(group.map(\.record.session.sessionId).filter { !$0.isEmpty })
                let running = ids.intersection(liveIds).count
                let noTranscript = ids.subtracting(liveIds).filter { transcriptModified($0) == nil }.count
                let shown = ids.intersection(offered).count
                let other = ids.count - shown - running - noTranscript
                var why: [String] = []
                if running > 0 { why.append("\(running) running again") }
                if noTranscript > 0 { why.append("\(noTranscript) nothing sent yet") }
                if other > 0 { why.append("\(other) ended earlier or used afterwards") }
                report.append("restore: \(shown) of \(ids.count) sessions from \(what) offered"
                    + (why.isEmpty ? "" : " (not offered: \(why.joined(separator: ", ")))"))
            }
            line(previous, "a previous login")
            line(quitTerminal, "a quit terminal")
        }
        if !used.isEmpty || logEmpty, let pending, !pending.sessions.isEmpty {
            report.append("restore: \(pending.sessions.count) already pending")
        }
        guard !dryRun else { return (offer, report) }
        guard !used.isEmpty else { report.forEach(log); return (offer, report) }

        // The records are only let go once the offer holding them is safely on disk.
        if let offer, !JSONFile.save(offer, to: offerPath) {
            report.append("restore: couldn't save the offer, records kept for next time")
        } else {
            for (path, _) in used { unlink(path) }
        }
        report.forEach(log)
        return (offer, report)
    }
}

/// Names typed in the app that Claude hasn't applied yet (`/rename` pending). A file, so they also reach the
/// restore offer when the app wasn't running.
public enum PendingNames {
    public static func load(path: String = Paths.pendingNames) -> [String: String] {
        JSONFile.load([String: String].self, from: path) ?? [:]
    }

    public static func save(_ names: [String: String]) {
        JSONFile.save(names, to: Paths.pendingNames)
    }

    public static func sanitize(_ raw: String) -> String {
        let cleaned = raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        return String(String.UnicodeScalarView(cleaned)).trimmingCharacters(in: .whitespaces).prefix(60).description
    }
}
