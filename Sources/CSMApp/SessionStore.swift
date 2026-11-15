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
    /// Full current screen, only kept for a session the user expanded ("see what it's doing").
    var liveLines: [String]?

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
    /// Sessions the user expanded to see the live screen. Polled faster than the 1 s state refresh.
    @Published private(set) var expandedIds: Set<String> = []

    private var hookState: [String: HookState] = [:]
    private var pendingNames: [String: String] = PendingNames.load()
    private var lastRenameAttempt: [String: Date] = [:]
    private var refreshing = false
    private var timer: Timer?
    private var expandTimer: Timer?
    private let shimQueue = DispatchQueue(label: "csm.shim", attributes: .concurrent)
    let notifier = Notifier()

    struct HookState {
        var mode: PermissionMode?
        var activity: String?
        var activityAt: Date?
        var lastEventAt: Date?
        var pendingApproval: String?
    }

    var approvalCount: Int { sessions.filter { $0.phase == .needsApproval }.count }

    /// Static content for `--render` design snapshots.
    func loadPreview(_ preview: [Session]) {
        sessions = preview
    }

    func start() {
        HookListener.start { [weak self] event in
            DispatchQueue.main.async { self?.apply(event) }
        }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.refresh() }
        expandTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in self?.refreshExpandedLines() }
    }

    /// Click an agent to see what it's doing: shows its full current screen, live.
    func toggleExpand(_ id: String) {
        if expandedIds.contains(id) {
            expandedIds.remove(id)
            NSLog("claude-sessions-monitor: collapsed \(id), expandedIds=\(expandedIds)")
        } else {
            expandedIds.insert(id)
            refreshExpandedLines()
            NSLog("claude-sessions-monitor: expanded \(id), expandedIds=\(expandedIds)")
        }
    }

    private func refreshExpandedLines() {
        guard !expandedIds.isEmpty else { return }
        for id in expandedIds {
            guard let session = sessions.first(where: { $0.id == id }), session.wrapped else { continue }
            let pid = session.entry.pid
            shimQueue.async { [weak self] in
                let lines = ShimClient.send(claudePid: pid, ShimRequest(op: .lines), timeoutMs: 400)?.lines
                DispatchQueue.main.async {
                    guard let self, let idx = self.sessions.firstIndex(where: { $0.id == id }) else { return }
                    self.sessions[idx].liveLines = lines
                }
            }
        }
    }

    // MARK: - Hooks

    func apply(_ e: HookEvent) {
        var s = hookState[e.sessionId] ?? HookState()
        let now = Date(timeIntervalSince1970: e.time)
        s.lastEventAt = now
        if let m = e.permissionMode.flatMap(PermissionMode.init(hookValue:)) { s.mode = m }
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
        let previous = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        var next: [Session] = []
        for entry in entries {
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
                branch: Git.branch(for: entry.cwd),
                displayNameOverride: pendingNames[entry.sessionId],
                seenModes: previous[entry.sessionId]?.seenModes ?? [],
                liveLines: previous[entry.sessionId]?.liveLines
            )
            if let m = s.mode { s.seenModes.insert(m) }
            next.append(s)
        }
        next.sort { ($0.phase, $0.entry.startedAt ?? 0) < ($1.phase, $1.entry.startedAt ?? 0) }

        applyPendingNames(next)
        notifier.observe(previous: previous, current: next)
        let liveIds = Set(next.map(\.id))
        // Keep recent state for sessions not registered yet (hooks can beat the registry write).
        hookState = hookState.filter { id, state in
            liveIds.contains(id) || (state.lastEventAt.map { Date().timeIntervalSince($0) < 60 } ?? false)
        }
        if !expandedIds.isSubset(of: liveIds) { expandedIds.formIntersection(liveIds) }
        if sessions != next { sessions = next }
    }

    // MARK: - Actions

    func answer(_ session: Session, option: Int) -> String? {
        guard let menu = session.menu else { return "No prompt on screen" }
        let r = ShimClient.send(claudePid: session.entry.pid, ShimRequest(op: .answer, option: option, expectTitle: menu.title))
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
        let stale = pendingNames.keys.filter { !live.contains($0) }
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

/// Names typed in the app that Claude hasn't applied yet (`/rename` pending).
enum PendingNames {
    static func load() -> [String: String] {
        guard let data = FileManager.default.contents(atPath: Paths.pendingNames),
              let names = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return names
    }

    static func save(_ names: [String: String]) {
        Paths.ensureDirectories()
        if let data = try? JSONEncoder().encode(names) {
            FileManager.default.createFile(atPath: Paths.pendingNames, contents: data, attributes: [.posixPermissions: 0o600])
        }
    }

    static func sanitize(_ raw: String) -> String {
        let cleaned = raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        return String(String.UnicodeScalarView(cleaned)).trimmingCharacters(in: .whitespaces).prefix(60).description
    }
}

enum Git {
    private static var cache: [String: (String?, Date)] = [:]

    /// Current branch from .git/HEAD (walks up from cwd; supports worktrees). No subprocess.
    static func branch(for cwd: String?) -> String? {
        guard let cwd else { return nil }
        if let (value, at) = cache[cwd], Date().timeIntervalSince(at) < 10 { return value }
        let value = readBranch(cwd)
        cache[cwd] = (value, Date())
        return value
    }

    private static func readBranch(_ cwd: String) -> String? {
        let fm = FileManager.default
        var dir = URL(fileURLWithPath: cwd)
        while dir.path != "/" {
            let git = dir.appendingPathComponent(".git")
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: git.path, isDirectory: &isDir) {
                var gitDir = git
                if !isDir.boolValue, let text = try? String(contentsOf: git, encoding: .utf8),
                   let line = text.split(separator: "\n").first, line.hasPrefix("gitdir: ")
                {
                    gitDir = URL(fileURLWithPath: String(line.dropFirst(8)), relativeTo: dir)
                }
                guard let head = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8) else { return nil }
                let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("ref: refs/heads/") { return String(trimmed.dropFirst(16)) }
                return String(trimmed.prefix(7))
            }
            dir.deleteLastPathComponent()
        }
        return nil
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
