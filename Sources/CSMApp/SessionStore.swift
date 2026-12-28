import CSMCore
import Foundation

/// What the card shows for a session.
enum SessionPhase: Int, Comparable {
    case needsApproval = 0
    case working = 1
    case waitingInput = 2
    case idle = 3

    static func < (a: SessionPhase, b: SessionPhase) -> Bool { a.rawValue < b.rawValue }
}

struct Session: Identifiable, Equatable {
    var id: String { entry.sessionId }
    var entry: RegistryEntry
    var wrapped: Bool
    var screen: ScreenState?
    var hookMode: PermissionMode?
    var activity: String?
    var activityAt: Date?
    var lastEventAt: Date?
    var pendingApproval: String?
    var branch: String?
    var displayNameOverride: String?
    var seenModes: Set<PermissionMode> = []

    var name: String { displayNameOverride ?? entry.name ?? URL(fileURLWithPath: entry.cwd ?? "").lastPathComponent }
    var mode: PermissionMode? { screen?.mode ?? hookMode }
    var menu: PromptMenu? { screen?.menu }

    var phase: SessionPhase {
        if menu != nil { return .needsApproval }
        switch entry.registryStatus {
        case .busy: return .working
        case .waiting:
            // Unwrapped sessions: rely on the permission hooks to tell approval from other input.
            let reason = entry.waitingFor?.lowercased() ?? ""
            let isPermission = reason.contains("permission") || reason.contains("approv")
            return pendingApproval != nil || isPermission ? .needsApproval : .waitingInput
        default: return .idle
        }
    }

    /// Registry ms timestamp of the last busy/idle change, or the start time for a fresh session.
    var lastUsed: Double { entry.statusUpdatedAt ?? entry.startedAt ?? 0 }

    var statusSince: Date? {
        entry.statusUpdatedAt.map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    var shortCwd: String {
        guard let cwd = entry.cwd else { return "" }
        return cwd.replacingOccurrences(of: Paths.home, with: "~")
    }
}

/// Merges Claude's registry, hook events and shim screen state into `sessions`.
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [Session] = []
    /// Sessions open before the last restart / logout, or when their terminal app quit, offered for reopening.
    @Published private(set) var restoreOffer: [SavedSession] = []
    /// Per offered session: why it didn't reopen.
    @Published private(set) var restoreErrors: [String: String] = [:]
    /// Offered sessions waiting for their tab (the reopen queue can wait on Terminal starting or the Automation
    /// prompt): no timeout, never queued twice.
    @Published private(set) var restoreQueued: Set<String> = []
    /// Offered sessions whose tab opened (id → when): cleared when they show up live, "didn't start" after 30 s.
    @Published private(set) var restoring: [String: Date] = [:]
    /// When the current offer was made (it expires after `Restore.offerLifetime`).
    private var offerCreatedAt: Double = 0

    private var hookState: [String: HookState] = [:]
    private var pendingNames: [String: String] = PendingNames.load()
    private var lastRenameAttempt: [String: Date] = [:]
    private var refreshing = false
    private var timer: Timer?
    private let shimQueue = DispatchQueue(label: "csm.shim", attributes: .concurrent)
    let notifier = Notifier()

    // Restore after restart. Only the instance owning the app socket uses the records and the offer file
    // (`--dump` doesn't). The shims keep the records; the app only reads, offers and cleans up.
    private var persistRestore = false
    private var lastSweep: Date = .distantPast
    static let restoreStartTimeout: TimeInterval = 30

    struct HookState {
        var mode: PermissionMode?
        var activity: String?
        var activityAt: Date?
        var lastEventAt: Date?
        var pendingApproval: String?
        var branch: String?
    }

    var approvalCount: Int { sessions.filter { $0.phase == .needsApproval }.count }

    /// Static content for `--render` design snapshots.
    func loadPreview(_ preview: [Session]) {
        sessions = preview
    }

    /// `persistRestore`: this instance owns the restore files (the menu-bar app, not `--dump`).
    /// `listenForHooks`: false when another instance owns the app socket (listening would take it over).
    func start(persistRestore: Bool = false, listenForHooks: Bool = true) {
        notifier.onAnswer = { [weak self] pid, title, option, text in
            self?.answerFromNotification(pid: pid, expectTitle: title, option: option, text: text)
        }
        notifier.onRestoreAll = { [weak self] in
            guard let self else { return }
            self.restore(ids: Set(self.restoreOffer.map(\.id)))
        }
        self.persistRestore = persistRestore
        if persistRestore { loadRestoreState() }
        if listenForHooks {
            HookListener.start { [weak self] event in
                DispatchQueue.main.async { self?.apply(event) }
            }
        }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.refresh() }
    }

    // MARK: - Hooks

    func apply(_ e: HookEvent) {
        var s = hookState[e.sessionId] ?? HookState()
        let now = Date(timeIntervalSince1970: e.time)
        s.lastEventAt = now
        if let m = e.permissionMode.flatMap(PermissionMode.init(hookValue:)) { s.mode = m }
        if let b = e.branch { s.branch = b }
        switch e.event {
        case "UserPromptSubmit":
            s.activity = "Thinking…"
            s.activityAt = now
            s.pendingApproval = nil
        case "PreToolUse":
            s.activity = Activity.describe(tool: e.toolName, target: e.target)
            s.activityAt = now
        case "PermissionRequest":
            s.pendingApproval = Activity.describe(tool: e.toolName, target: e.target)
        case "PostToolUse":
            s.pendingApproval = nil
        case "Notification":
            if e.notificationType == "permission_prompt" && s.pendingApproval == nil {
                s.pendingApproval = e.message ?? "Permission needed"
            }
        case "Stop":
            s.activity = "Done"
            s.activityAt = now
            s.pendingApproval = nil
        case "SessionEnd":
            hookState[e.sessionId] = nil
            refresh()
            return
        default:
            break
        }
        hookState[e.sessionId] = s
        refresh()
    }

    // MARK: - Refresh

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        let entries = Registry.load()
        let group = DispatchGroup()
        var screens: [Int32: ScreenState] = [:]
        let lock = NSLock()
        for entry in entries where ShimClient.isAvailable(claudePid: entry.pid) {
            group.enter()
            shimQueue.async {
                let state = ShimClient.send(claudePid: entry.pid, ShimRequest(op: .state), timeoutMs: 400)?.state
                lock.lock()
                screens[entry.pid] = state
                lock.unlock()
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            self?.publish(entries: entries, screens: screens)
            self?.refreshing = false
        }
    }

    private func publish(entries: [RegistryEntry], screens: [Int32: ScreenState]) {
        let previous = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var next: [Session] = []
        // The same session can briefly be registered by two processes (`claude -r` while the old one
        // is still closing): keep only the newest, session ids must stay unique.
        var seen: Set<String> = []
        let newestFirst = entries.sorted { ($0.startedAt ?? 0) > ($1.startedAt ?? 0) }
        for entry in newestFirst where seen.insert(entry.sessionId).inserted {
            let h = hookState[entry.sessionId] ?? HookState()
            var s = Session(
                entry: entry,
                wrapped: screens[entry.pid] != nil,
                screen: screens[entry.pid],
                hookMode: h.mode,
                activity: h.activity,
                activityAt: h.activityAt,
                lastEventAt: h.lastEventAt,
                pendingApproval: h.pendingApproval,
                branch: h.branch,  // from hooks: the app never reads project folders itself
                displayNameOverride: pendingNames[entry.sessionId],
                seenModes: previous[entry.sessionId]?.seenModes ?? []
            )
            if let m = s.mode { s.seenModes.insert(m) }
            next.append(s)
        }
        // Sessions needing you first, then working, then idle; inside each group the most recently
        // used first. "Used" = Claude's own last status change (prompt sent or turn finished), not
        // every hook event, so a working session doesn't jump around at each tool call.
        next.sort { a, b in
            if a.phase != b.phase { return a.phase < b.phase }
            if a.lastUsed != b.lastUsed { return a.lastUsed > b.lastUsed }
            return a.id < b.id
        }

        applyPendingNames(next)
        notifier.observe(previous: previous, current: next)
        let liveIds = Set(next.map(\.id))
        // Keep recent state for sessions not registered yet (hooks can beat the registry write).
        hookState = hookState.filter { id, state in
            liveIds.contains(id) || (state.lastEventAt.map { Date().timeIntervalSince($0) < 60 } ?? false)
        }
        if sessions != next { sessions = next }
        trackForRestore(next)
    }

    // MARK: - Restore after restart

    /// At launch: offer what previous logins left open (the shims' records), whether or not this app was
    /// running when the Mac shut down.
    private func loadRestoreState() {
        JSONFile.remove(Paths.legacyOpenSessions)  // first version's app-side snapshot
        collectRestoreOffer(atLaunch: true)
        Restore.sweepScripts()
    }

    /// Collect now (the drop-down is opening), so sessions of a terminal app quit seconds ago are already in it.
    func refreshRestoreOffer() {
        guard persistRestore else { return }
        collectRestoreOffer(atLaunch: false)
    }

    /// Turn the records left by a previous login or a quit terminal app into the offer: at launch, on each sweep
    /// tick (a terminal quit while the app runs shows up within about 30 s) and when the drop-down opens.
    private func collectRestoreOffer(atLaunch: Bool) {
        let now = Date().timeIntervalSince1970
        let live = Set(Registry.load().map(\.sessionId))
        // Announced only when something new is offered (not again for an offer already pending).
        let alreadyPending = atLaunch
            ? Set(JSONFile.load(RestoreOffer.self, from: Paths.restoreOffer)
                .flatMap { now - $0.createdAt < Restore.offerLifetime ? $0.sessions.map(\.sessionId) : nil } ?? [])
            : Set(restoreOffer.map(\.sessionId))
        guard let offer = OpenRecords.collectOffer(now: now, liveIds: live, logEmpty: atLaunch).offer else {
            if atLaunch { restoreOffer = []; offerCreatedAt = now; saveOffer() }
            return
        }
        let next = offer.sessions.filter { !live.contains($0.sessionId) }
        guard atLaunch || next != restoreOffer else { return }
        restoreOffer = next
        offerCreatedAt = offer.createdAt
        if atLaunch { saveOffer() } else { offerChanged() }
        if restoreOffer.contains(where: { !alreadyPending.contains($0.sessionId) }) { notifier.postRestoreOffer(restoreOffer) }
    }

    private func trackForRestore(_ current: [Session]) {
        let now = Date()
        let liveIds = Set(current.map(\.id))

        // Offer: sessions back (reopened here or by hand) leave it; reopenings that never started get an error.
        if !restoreOffer.isEmpty || !restoring.isEmpty {
            let before = restoreOffer
            restoreOffer.removeAll { liveIds.contains($0.sessionId) }
            restoreQueued.subtract(liveIds)
            for (id, since) in restoring {
                if liveIds.contains(id) {
                    restoring[id] = nil
                } else if now.timeIntervalSince(since) > Self.restoreStartTimeout {
                    restoring[id] = nil
                    restoreErrors[id] = "Didn't start: see its terminal tab"
                }
            }
            if restoreOffer != before { offerChanged() }
        }

        // Sessions whose terminal app was quit join the offer; records of tabs closed during this login go
        // (the shims sweep too, while any session runs).
        if persistRestore, now.timeIntervalSince(lastSweep) > OpenRecords.sweepInterval {
            lastSweep = now
            collectRestoreOffer(atLaunch: false)
            OpenRecords.sweep(currentLoginId: Restore.currentLoginId(), now: now.timeIntervalSince1970)
        }
    }

    /// Reopen offered sessions, oldest first so the most recent ends up in front.
    func restore(ids: Set<String>) {
        let picked = restoreOffer
            .filter { ids.contains($0.sessionId) && !restoreQueued.contains($0.sessionId) && restoring[$0.sessionId] == nil }
            .sorted { $0.lastUsed < $1.lastUsed }
        guard !picked.isEmpty else { return }
        for s in picked {
            restoreQueued.insert(s.sessionId)
            restoreErrors[s.sessionId] = nil
            // A rename typed in the app but not applied before the restart: applied once it's back.
            if s.renamePending, let name = s.name { pendingNames[s.sessionId] = name }
        }
        PendingNames.save(pendingNames)
        notifier.clearRestoreOffer()
        Reopen.open(picked) { [weak self] id, error in
            guard let self, self.restoreQueued.remove(id) != nil else { return }  // already back (or dismissed)
            if let error {
                self.restoreErrors[id] = error
            } else {
                self.restoring[id] = Date()  // the "didn't start" clock runs from the tab opening
            }
        }
    }

    func dismissRestore() {
        restoreOffer = []
        restoreErrors = [:]
        restoreQueued = []
        offerChanged()
    }

    private func offerChanged() {
        restoreErrors = restoreErrors.filter { id, _ in restoreOffer.contains { $0.sessionId == id } }
        if restoreOffer.isEmpty { notifier.clearRestoreOffer() }
        saveOffer()
    }

    private func saveOffer() {
        guard persistRestore else { return }
        if restoreOffer.isEmpty {
            JSONFile.remove(Paths.restoreOffer)
        } else {
            JSONFile.save(RestoreOffer(createdAt: offerCreatedAt, sessions: restoreOffer), to: Paths.restoreOffer)
        }
    }

    // MARK: - Actions

    func answer(_ session: Session, option: Int) -> String? {
        guard let menu = session.menu else { return "No prompt on screen" }
        let r = ShimClient.send(claudePid: session.entry.pid, ShimRequest(op: .answer, option: option, expectTitle: menu.title))
        refreshSoon()
        return r?.ok == true ? nil : (r?.error ?? "Session not reachable")
    }

    /// Answer the prompt a notification was built from. `expectTitle` comes from the notification,
    /// not from the screen now: if another prompt is up, the shim types nothing.
    func answer(pid: Int32, expectTitle: String, option: Int) -> String? {
        let r = ShimClient.send(claudePid: pid, ShimRequest(op: .answer, option: option, expectTitle: expectTitle))
        refreshSoon()
        return r?.ok == true ? nil : (r?.error ?? "Session not reachable")
    }

    private func answerFromNotification(pid: Int32, expectTitle: String, option: Int, text: String?) {
        let name = sessions.first { $0.entry.pid == pid }?.name ?? "session"
        if let error = answer(pid: pid, expectTitle: expectTitle, option: option) {
            notifier.postNotSent(name: name, reason: error, pid: pid)
            return
        }
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
        // Same two steps as the panel: the option highlights "Type something.", then the text + Enter.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            let r = ShimClient.send(claudePid: pid, ShimRequest(op: .answerText, option: option, expectTitle: expectTitle, text: text))
            self?.refreshSoon()
            if r?.ok != true { self?.notifier.postNotSent(name: name, reason: r?.error ?? "Session not reachable", pid: pid) }
        }
    }

    /// Submit free text into a menu's "Type something." entry. Call `answer(session, option:)` for
    /// that entry first so it's highlighted; the shim refuses this otherwise.
    func answerText(_ session: Session, option: Int, text: String) -> String? {
        guard let menu = session.menu else { return "No prompt on screen" }
        let r = ShimClient.send(claudePid: session.entry.pid,
                                 ShimRequest(op: .answerText, option: option, expectTitle: menu.title, text: text))
        refreshSoon()
        return r?.ok == true ? nil : (r?.error ?? "Session not reachable")
    }

    func cancel(_ session: Session) -> String? {
        let r = ShimClient.send(claudePid: session.entry.pid, ShimRequest(op: .cancel, expectTitle: session.menu?.title))
        refreshSoon()
        return r?.ok == true ? nil : (r?.error ?? "Session not reachable")
    }

    func setMode(_ session: Session, _ mode: PermissionMode) -> String? {
        let r = ShimClient.send(claudePid: session.entry.pid, ShimRequest(op: .setMode, mode: mode))
        refreshSoon()
        return r?.ok == true ? nil : (r?.error ?? "Session not reachable")
    }

    /// Rename = Claude's own `/rename`. If it can't be typed now (busy, text typed, not wrapped),
    /// the name is shown immediately and applied at the next idle moment.
    func rename(_ session: Session, to raw: String) {
        let name = PendingNames.sanitize(raw)
        guard !name.isEmpty else { return }
        pendingNames[session.id] = name
        PendingNames.save(pendingNames)
        refresh()
    }

    private func applyPendingNames(_ current: [Session]) {
        for s in current {
            guard let name = pendingNames[s.id] else { continue }
            if s.entry.name == name {
                pendingNames[s.id] = nil
                PendingNames.save(pendingNames)
                continue
            }
            guard s.wrapped, s.screen?.inputEmpty == true, s.menu == nil, s.entry.registryStatus != .busy else { continue }
            // Give Claude time to apply the previous attempt before typing again.
            if let last = lastRenameAttempt[s.id], Date().timeIntervalSince(last) < 5 { continue }
            lastRenameAttempt[s.id] = Date()
            let pid = s.entry.pid
            shimQueue.async {
                _ = ShimClient.send(claudePid: pid, ShimRequest(op: .command, text: "/rename \(name)"))
            }
        }
        let live = Set(current.map(\.id))
        // Names of sessions being reopened are kept until they show up.
        let stale = pendingNames.keys.filter { !live.contains($0) && restoring[$0] == nil && !restoreQueued.contains($0) }
        if !stale.isEmpty {
            stale.forEach { pendingNames[$0] = nil }
            PendingNames.save(pendingNames)
        }
    }

    private func refreshSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.refresh() }
    }
}

enum Activity {
    static func describe(tool: String?, target: String?) -> String {
        guard let tool else { return "Working…" }
        let verb: String
        switch tool {
        case "Edit", "MultiEdit", "Write", "NotebookEdit": verb = "Editing"
        case "Read": verb = "Reading"
        case "Bash": verb = "Running"
        case "Grep", "Glob": verb = "Searching"
        case "WebFetch": verb = "Fetching"
        case "WebSearch": verb = "Searching web"
        case "Task", "Agent": verb = "Agent"
        default: verb = tool.hasPrefix("mcp__") ? (tool.split(separator: "_").last.map(String.init) ?? tool) : tool
        }
        guard let target, !target.isEmpty else { return verb }
        return "\(verb) \(target)"
    }
}


/// Receives hook events on the app socket.
enum HookListener {
    static func start(_ onEvent: @escaping (HookEvent) -> Void) {
        Paths.ensureDirectories()
        guard let fd = UnixSocket.listen(path: Paths.appSocket) else {
            NSLog("claude-sessions-monitor: cannot listen on \(Paths.appSocket)")
            return
        }
        Thread.detachNewThread {
            while true {
                guard let client = UnixSocket.acceptSameUser(fd) else { continue }
                var tv = timeval(tv_sec: 1, tv_usec: 0)
                setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                if let line = UnixSocket.readLine(client),
                   let event = try? JSONDecoder().decode(HookEvent.self, from: Data(line.utf8))
                {
                    onEvent(event)
                }
                close(client)
            }
        }
    }

    /// Another instance already owns the socket.
    static func otherInstanceRunning() -> Bool {
        guard let fd = UnixSocket.connect(path: Paths.appSocket, timeoutMs: 200) else { return false }
        close(fd)
        return true
    }
}
