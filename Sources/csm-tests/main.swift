import CSMCore
import Foundation

// Plain assertion runner (XCTest isn't available with the Command Line Tools).

var failures = 0
var passes = 0

func check(_ condition: Bool, _ message: String, file: String = #file, line: Int = #line) {
    if condition {
        passes += 1
    } else {
        failures += 1
        print("FAIL \((file as NSString).lastPathComponent):\(line)  \(message)")
    }
}

func fixture(_ name: String) -> Data {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name).raw")
    guard let data = try? Data(contentsOf: url) else { fatalError("missing fixture \(name)") }
    return data
}

func render(_ names: [String], rows: Int = 40, cols: Int = 120) -> Screen {
    let screen = Screen(rows: rows, cols: cols)
    for name in names { screen.feed(fixture(name)) }
    return screen
}

// MARK: Screen emulator

do {
    let s = Screen(rows: 3, cols: 10)
    s.feed(Data("hello\r\nworld".utf8))
    check(s.lines()[0] == "hello" && s.lines()[1] == "world", "basic CR LF: \(s.lines())")

    let wrap = Screen(rows: 3, cols: 5)
    wrap.feed(Data("abcde\r\nxy".utf8))
    check(wrap.lines()[0] == "abcde" && wrap.lines()[1] == "xy", "deferred wrap: full line + CRLF is one line: \(wrap.lines())")

    let moves = Screen(rows: 3, cols: 20)
    moves.feed(Data("plan mode on\r\u{1B}[1Gauto".utf8))
    check(moves.lines()[0] == "auto mode on", "partial redraw keeps unchanged cells: \(moves.lines())")

    let erase = Screen(rows: 2, cols: 10)
    erase.feed(Data("abcdef\u{1B}[3G\u{1B}[K".utf8))
    check(erase.lines()[0] == "ab", "erase to end of line: \(erase.lines())")

    let scroll = Screen(rows: 2, cols: 5)
    scroll.feed(Data("1\r\n2\r\n3".utf8))
    check(scroll.lines() == ["2", "3"], "scroll at bottom: \(scroll.lines())")

    let wide = Screen(rows: 1, cols: 6)
    wide.feed(Data("日本x".utf8))
    check(wide.lines()[0] == "日本x", "wide chars take two cells: \(wide.lines())")
}

// MARK: Mode detection on real Claude Code 2.1.309 output

do {
    // Replay the Shift+Tab cycle step by step and check each footer.
    let screen = Screen(rows: 40, cols: 120)
    screen.feed(fixture("session_idle_start"))
    let steps: [(String, PermissionMode)] = [
        ("mode_manual", .manual), ("mode_accept_edits", .acceptEdits), ("mode_plan", .plan), ("mode_auto", .auto),
    ]
    for (name, expected) in steps {
        screen.feed(fixture(name))
        let mode = ScreenAnalysis.analyze(screen.lines()).mode
        check(mode == expected, "\(name): footer mode \(mode as Any)")
    }
    let cycle = render(["session_mode_cycle"])
    check(ScreenAnalysis.analyze(cycle.lines()).mode == .auto, "full cycle capture ends in auto")
}

// MARK: Permission prompt

do {
    let screen = render(["session_permission_prompt"])
    let state = ScreenAnalysis.analyze(screen.lines())
    check(state.menu != nil, "permission menu detected\n" + screen.lines().joined(separator: "\n"))
    if let menu = state.menu {
        check(menu.title == "Do you want to proceed?", "menu title: \(menu.title)")
        check(menu.options.count == 4, "4 options: \(menu.options)")
        check(menu.options.first?.label == "Yes", "first option Yes: \(menu.options)")
        check(menu.selected == 1, "option 1 highlighted: \(menu.selected as Any)")
        check(menu.context.contains { $0.contains("python3 -c") }, "context has the command: \(menu.context)")
    }
    check(state.inputText == nil, "no input box while prompting")

    let after = render(["session_after_approve"])
    let afterState = ScreenAnalysis.analyze(after.lines())
    check(afterState.menu == nil, "menu gone after approving\n" + after.lines().joined(separator: "\n"))
    check(afterState.inputText != nil, "input box back after approving")
    check(afterState.mode == .manual, "manual mode footer after approving: \(afterState.mode as Any)")
}

// MARK: Input box

do {
    let lines = [
        "  some output",
        String(repeating: "─", count: 40),
        "❯  [⧉ 1 line selected]",
        String(repeating: "─", count: 40),
        "  ⏸ manual mode on",
    ]
    let state = ScreenAnalysis.analyze(lines)
    check(state.inputEmpty, "IDE selection chip is not typed text: \(state.inputText as Any)")
    check(state.mode == .manual, "mode from footer")

    var typed = lines
    typed[2] = "❯ fix the bug"
    check(ScreenAnalysis.analyze(typed).inputText == "fix the bug", "typed text detected")

    let fakeFooter = ["Claude said: plan mode on is nice"] + lines
    check(ScreenAnalysis.analyze(fakeFooter).mode == .manual, "conversation text above input box ignored")
}

// MARK: Numbered lists in answers are not menus

do {
    let lines = [
        "⏺ Steps:",
        "  1. Do this",
        "  2. Do that",
        String(repeating: "─", count: 40),
        "❯ ",
        String(repeating: "─", count: 40),
    ]
    check(ScreenAnalysis.analyze(lines).menu == nil, "numbered list without key hints is not a menu")
}

// MARK: Hook events

do {
    let payload: [String: Any] = [
        "session_id": "abc", "hook_event_name": "PreToolUse", "permission_mode": "plan", "cwd": "/x",
        "tool_name": "Bash", "tool_input": ["command": "pytest -q\nsecond line", "description": "run tests"],
    ]
    let e = HookEvent.from(payload: payload, claudePid: 42)
    check(e?.target == "pytest -q", "bash target = first line: \(e?.target as Any)")
    check(e?.permissionMode == "plan" && e?.claudePid == 42, "mode + pid carried")

    let edit = HookEvent.summarizeTarget(tool: "Edit", input: ["file_path": "/Users/me/repo/backend/core/models.py"])
    check(edit == "core/models.py", "file target shortened: \(edit as Any)")

    let long = HookEvent.summarizeTarget(tool: "Bash", input: ["command": String(repeating: "a", count: 200)])
    check((long?.count ?? 0) <= 80, "bash command truncated")

    check(HookEvent.from(payload: ["foo": 1], claudePid: 1) == nil, "invalid payload ignored")

    // Branch comes from the hook (terminal's folder access), so the app never reads project folders.
    let repoDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
    let withCwd = HookEvent.from(payload: ["session_id": "s", "hook_event_name": "Stop", "cwd": repoDir], claudePid: 1)
    check(withCwd?.branch != nil, "hook event carries the git branch of its cwd: \(withCwd?.branch as Any)")
    check(GitBranch.read(cwd: "/") == nil, "no branch outside a repo")
    check(PermissionMode(hookValue: "manual") == .manual && PermissionMode(hookValue: "default") == .manual, "mode aliases")
}

// MARK: Registry

do {
    let dir = NSTemporaryDirectory() + "csm-registry-test-\(getpid())"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let me = getpid()
    let json = """
    {"pid":\(me),"sessionId":"s1","cwd":"/tmp","name":"demo","status":"waiting","waitingFor":"input needed","kind":"interactive","startedAt":1794647717652,"futureField":true}
    """
    FileManager.default.createFile(atPath: "\(dir)/\(me).json", contents: Data(json.utf8))
    FileManager.default.createFile(atPath: "\(dir)/999999.json", contents: Data(#"{"pid":999999,"sessionId":"dead"}"#.utf8))
    FileManager.default.createFile(atPath: "\(dir)/junk.json", contents: Data("not json".utf8))
    let entries = Registry.load(directory: dir, bootTime: 1794647700)
    check(entries.count == 1 && entries.first?.sessionId == "s1", "only live, valid entries: \(entries.map(\.sessionId))")
    check(entries.first?.registryStatus == .waiting, "status parsed")
    // Left by a hard power-off: started before this boot, its pid now belongs to another process.
    check(Registry.load(directory: dir, bootTime: 1794647800).isEmpty, "entry started before boot is a ghost")
    try? FileManager.default.removeItem(atPath: dir)
}

// MARK: Hook settings

do {
    let data = HookSettings.json(csmPath: "/x/csm")
    let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    let hooks = obj?["hooks"] as? [String: Any]
    check(Set(hooks?.keys.map { $0 } ?? []) == Set(HookSettings.events), "all events hooked")
    check(obj?.keys.count == 1, "settings contain only hooks")
}


// MARK: AskUserQuestion-style menus (an extra divider before a trailing "Chat about this" entry,
// and digit keys that only move the highlight instead of confirming immediately)

do {
    let screen = render(["askq_00_start", "askq_01_menu"])
    let state = ScreenAnalysis.analyze(screen.lines())
    check(state.menu != nil, "AskUserQuestion menu detected\n" + screen.lines().joined(separator: "\n"))
    if let menu = state.menu {
        check(menu.title.lowercased().contains("cach"), "menu title: \(menu.title)")
        check(menu.options.count == 5, "5 options incl. Type something / Chat about this: \(menu.options)")
        check(menu.options.map(\.number) == [1, 2, 3, 4, 5], "options numbered 1...5: \(menu.options.map(\.number))")
        check(menu.options.last?.label == "Chat about this", "trailing option after the divider: \(menu.options.last as Any)")
        check(menu.options[3].label == "Type something.", "type-something option: \(menu.options[3])")
        check(menu.selected == 1, "first option selected by default: \(menu.selected as Any)")
    }

    let selected = render(["askq_00_start", "askq_01_menu", "askq_02_type_something_selected"])
    let selectedState = ScreenAnalysis.analyze(selected.lines())
    check(selectedState.menu?.selected == 4, "highlight moved to Type something: \(selectedState.menu?.selected as Any)")
    check(selectedState.menu != nil, "still a menu, not yet confirmed (digit alone didn't confirm)")

    let typing = render(["askq_00_start", "askq_01_menu", "askq_02_type_something_selected", "askq_03_typing"])
    let typingState = ScreenAnalysis.analyze(typing.lines())
    check(typingState.menu?.options.first { $0.number == 4 }?.label == "In-memory, write-through caching",
          "typed text replaces the Type-something option's label live: \(typingState.menu?.options as Any)")

    let after = render(["askq_00_start", "askq_01_menu", "askq_02_type_something_selected", "askq_03_typing", "askq_04_after_confirm"])
    let afterLines = after.lines()
    let afterState = ScreenAnalysis.analyze(afterLines)
    check(afterState.menu?.title != "Cache backend pick?", "original menu confirmed/dismissed, not still showing: \(afterState.menu?.title as Any)")
    check(afterLines.contains { $0.contains("In-memory, write-through caching") },
          "the typed free-text answer was actually submitted to Claude")
}

// MARK: Renamed session — the input box's top rule embeds the session name
// ("──── test-fixture-name ─"), which must not stop it being recognized as a rule.

do {
    let r = render(["named_00_start", "named_01_renamed"])
    let state = ScreenAnalysis.analyze(r.lines())
    check(state.inputEmpty, "input box still detected right after /rename: \(state.inputText as Any)")
    check(state.mode == .manual, "mode still detected after /rename")

    let afterReply = render(["named_00_start", "named_01_renamed", "named_02_after_reply"])
    let replyState = ScreenAnalysis.analyze(afterReply.lines())
    check(replyState.inputEmpty, "input box still detected after a reply on a renamed session: \(replyState.inputText as Any)")

    // Same input-box shape as the "Input box" test above, but with the named top rule.
    let namedRuleLines = [
        "  some output",
        "──────────────────────────────────────────── test-fixture-name ─",
        "❯ fix the bug",
        String(repeating: "─", count: 40),
        "  ⏸ manual mode on",
    ]
    check(ScreenAnalysis.analyze(namedRuleLines).inputText == "fix the bug",
          "input box detected with a named top rule: \(ScreenAnalysis.analyze(namedRuleLines).inputText as Any)")

    let ordinaryLongLine = ["This line just happens to be a fairly long sentence of plain conversation text."]
    check(ScreenAnalysis.analyze(ordinaryLongLine).inputText == nil, "ordinary long text is not mistaken for a rule")
}

// MARK: Placeholder suggestion (Claude Code 2.1.33x)

do {
    func box(_ input: String) -> ScreenState {
        ScreenAnalysis.analyze([String(repeating: "─", count: 40), input, String(repeating: "─", count: 40),
                                "  ⏵⏵ auto mode on (shift+tab to cycle) · ← 1 agent"])
    }
    check(box("❯ Try \"edit tasks.py to…\"").inputEmpty, "placeholder suggestion counts as an empty input box")
    check(box("❯ Try \"edit tasks.py\" please").inputText == "Try \"edit tasks.py\" please", "real text starting with Try is kept")
    check(box("❯ Try \"edit tasks.py to…\"").mode == .auto, "mode read with the agents chip in the footer")
}

// MARK: Multi-question form: "Review your answers" step (no key-hint footer, only the tab bar)

do {
    let state = ScreenAnalysis.analyze(render(["askq_multi_review"]).lines())
    check(state.menu?.title == "Review your answers", "review step detected: \(state.menu as Any)")
    check(state.menu?.options.map(\.label) == ["Submit answers", "Cancel"], "review options: \(state.menu?.options as Any)")
    check(state.menu?.selected == 1, "Submit highlighted")
    check(state.menu?.context == ["Which color 1? → Blue", "Which size 1? → Large"],
          "answers shown as context: \(state.menu?.context as Any)")

    // A question step of the same form still uses the footer path (tab bar is context, not the title).
    let question = ScreenAnalysis.analyze([
        String(repeating: "─", count: 40), "←  ☐ Color  ☐ Size  ✔ Submit  →", "Which color?",
        "❯ 1. Red", "  2. Blue", "  3. Type something.", "Enter to select · Tab/Arrow keys to navigate · Esc to cancel",
    ])
    check(question.menu?.title == "Which color?", "question step title: \(question.menu as Any)")

    // Numbered lines in normal output are not a menu without a footer or the form's tab bar.
    check(ScreenAnalysis.analyze(["Steps:", "1. Build", "2. Test"]).menu == nil, "plain numbered list is not a menu")
}

// MARK: Top-bar icon

do {
    check(MenuBarLook(approvals: 0, working: 0) == .quiet, "no activity → quiet")
    check(MenuBarLook(approvals: 0, working: 2) == .working(2), "working count")
    check(MenuBarLook(approvals: 1, working: 3) == .needsYou(1), "needs-you wins over working")
    check(MenuBarLook.quiet.count == "" && MenuBarLook.working(2).count == " 2", "count text")
}

// MARK: Notification actions

do {
    let permission = PromptMenu(title: "Do you want to proceed?", options: [
        MenuOption(number: 1, label: "Yes"),
        MenuOption(number: 2, label: "Yes, and don't ask again for: python3 manage.py *"),
        MenuOption(number: 3, label: "Yes, and switch to auto mode"),
        MenuOption(number: 4, label: "No"),
    ], selected: 1, context: [])
    let a = ApprovalActions.forMenu(permission)
    check(a.map(\.option) == [1, 2, 3, 4], "4 options kept: \(a.map(\.option))")
    check(a.allSatisfy { $0.title.count <= ApprovalActions.maxTitle }, "titles cut: \(a.map(\.title))")
    check(a[1].title.hasSuffix("…") && a[0].title == "Yes", "long label shortened, short kept: \(a.map(\.title))")
    check(a.map(\.destructive) == [false, false, false, true], "only No is destructive")
    check(a[3].identifier == "opt-4", "identifier")

    let many = PromptMenu(title: "Pick", options: (1...6).map { MenuOption(number: $0, label: "Option \($0)") },
                          selected: 1, context: [])
    check(ApprovalActions.forMenu(many).map(\.option) == [1, 2, 3, 6], "max 4, last always kept")

    let question = PromptMenu(title: "Which color?", options: [
        MenuOption(number: 1, label: "Red"), MenuOption(number: 2, label: "Blue"),
        MenuOption(number: 3, label: MenuOption.freeTextLabel),
    ], selected: 1, context: [])
    let q = ApprovalActions.forMenu(question)
    check(q.last?.kind == .reply && q.last?.title == "Reply…" && q.last?.option == 3, "Type something → reply: \(q)")

    let review = ScreenAnalysis.analyze(render(["askq_multi_review"]).lines()).menu
    let r = review.map(ApprovalActions.forMenu) ?? []
    check(r.map(\.title) == ["Submit answers", "Cancel"] && r.map(\.destructive) == [false, true],
          "review step: \(r)")
}

// MARK: Restore after restart

do {
    let a = "11111111-1111-1111-1111-111111111111"
    let b = "22222222-2222-2222-2222-222222222222"
    let c = "33333333-3333-3333-3333-333333333333"
    func saved(_ id: String, lastUsed: Double = 0, endedAt: Double? = nil, mode: PermissionMode? = nil) -> SavedSession {
        SavedSession(sessionId: id, cwd: "/tmp/webshop-ui", name: "demo", mode: mode, lastUsed: lastUsed, endedAt: endedAt)
    }
    // Deliberate end: Claude exited by itself, no signal to the wrapper, terminal still there.
    let exit0: Int32 = 0, exit1: Int32 = 1 << 8, killedHup: Int32 = SIGHUP
    check(Restore.isDeliberateEnd(status: exit0, signals: [], terminalClosed: false), "/exit or Ctrl-C ×2 → deliberate")
    check(Restore.isDeliberateEnd(status: exit1, signals: [], terminalClosed: false), "Claude exiting with an error → deliberate too")
    check(!Restore.isDeliberateEnd(status: 129 << 8, signals: ["SIGHUP (1)"], terminalClosed: true), "restart / tab closed → kept")
    check(!Restore.isDeliberateEnd(status: exit0, signals: ["SIGTERM (15)"], terminalClosed: false), "SIGTERM → kept")
    check(!Restore.isDeliberateEnd(status: exit0, signals: [], terminalClosed: true), "terminal gone → kept")
    check(!Restore.isDeliberateEnd(status: killedHup, signals: [], terminalClosed: false), "killed by a signal → kept")
    check(!Restore.isDeliberateEnd(status: nil, signals: [], terminalClosed: false), "wrapper error → kept")

    // Offer from the shims' records.
    let all: (String) -> Double? = { _ in 1000 }  // transcripts last written at the shutdown
    func rec(_ id: String, login: String = "old/1", pid: Int32 = 100, heartbeat: Double = 1000, endedAt: Double? = nil,
             lastUsed: Double = 0, mode: PermissionMode? = nil) -> OpenRecord {
        OpenRecord(loginId: login, shimPid: pid, claudePid: pid + 1, heartbeat: heartbeat,
                   session: saved(id, lastUsed: lastUsed, endedAt: endedAt, mode: mode))
    }
    func offer(_ records: [OpenRecord], live: Set<String> = [], names: [String: String] = [:],
               transcript: (String) -> Double? = all, now: Double = 2000) -> [String] {
        Restore.offer(records: records, currentLoginId: "new/1", liveIds: live, pendingNames: names,
                      transcriptModified: transcript, now: now).map(\.sessionId)
    }
    let shutdown = [rec(a, pid: 100, endedAt: 1000, lastUsed: 1), rec(b, pid: 110, endedAt: 1001, lastUsed: 2)]
    check(offer(shutdown) == [b, a], "previous login's sessions killed by the restart → offered, most recent first")
    check(Restore.offer(records: shutdown, currentLoginId: "old/1", liveIds: [], pendingNames: [:],
                        transcriptModified: all, now: 2000).isEmpty, "same login (sleep/wake, app relaunch) → nothing")
    check(offer([rec(a, heartbeat: 950), rec(b, heartbeat: 990)]).count == 2,
          "forced power-off: no end time, recent heartbeats → offered")
    check(offer([rec(a, endedAt: 600), rec(b, endedAt: 1000)]) == [b], "tab closed minutes before the restart → not offered")
    check(offer([rec(a, heartbeat: 700), rec(b, endedAt: 1000)]) == [b], "wrapper died long before (stale heartbeat) → not offered")
    check(offer(shutdown, live: [a]) == [b], "already running again → not offered")
    check(offer(shutdown, transcript: { $0 == a ? 1000 : nil }) == [a], "nothing ever sent (no transcript) → not offered")
    check(offer(shutdown, transcript: { $0 == a ? 1000 + Restore.usedAfterSlack + 60 : 1000 }) == [b],
          "transcript written long after that login ended → not offered")
    check(offer(shutdown, now: 1001 + Restore.offerLifetime + 1).isEmpty, "login older than the offer lifetime → dropped")
    check(offer([rec("", endedAt: 1000), rec(b, endedAt: 1000)]) == [b], "no session id yet → ignored")
    let dup = [rec(a, pid: 100, endedAt: 1000, lastUsed: 5, mode: .plan), rec(a, pid: 200, endedAt: 1000, lastUsed: 9, mode: .auto)]
    let merged = Restore.offer(records: dup, currentLoginId: "new/1", liveIds: [], pendingNames: [:], transcriptModified: all, now: 2000)
    check(merged.count == 1 && merged.first?.mode == .auto, "same id in two processes → once, the most recent")
    let renamed = Restore.offer(records: shutdown, currentLoginId: "new/1", liveIds: [], pendingNames: [a: "new-name"],
                                transcriptModified: all, now: 2000).first { $0.sessionId == a }
    check(renamed?.name == "new-name" && renamed?.renamePending == true, "rename typed in the app, not applied yet → kept")
    check(offer(shutdown + [rec(c, login: "older/1", pid: 120, endedAt: 900)]).sorted() == [a, b, c].sorted(),
          "each previous login judged on its own end")

    // Record files: per login and pid, collected after a restart, swept within a login.
    let dir = NSTemporaryDirectory() + "csm-records-test-\(getpid())"
    let offerFile = dir + "/offer.json"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    check(OpenRecords.path(loginId: "old/1", claudePid: 7, directory: dir) != OpenRecords.path(loginId: "new/1", claudePid: 7, directory: dir),
          "same pid in another login → another file")
    for r in shutdown + [rec(c, login: "new/1", pid: 300, endedAt: 1000)] { OpenRecords.write(r, directory: dir) }
    let filePerms = (try? FileManager.default.attributesOfItem(atPath: OpenRecords.path(loginId: "old/1", claudePid: 101, directory: dir)))?[.posixPermissions] as? Int
    check(filePerms == 0o600, "record file is owner-only: \(String(filePerms ?? 0, radix: 8))")
    check(OpenRecords.load(directory: dir).count == 3, "records load")
    let dry = OpenRecords.collectOffer(now: 2000, liveIds: [], currentLoginId: "new/1", directory: dir, offerPath: offerFile,
                                       pendingNames: [:], transcriptModified: all, dryRun: true, log: { _ in })
    check(dry.offer?.sessions.map(\.sessionId) == [b, a], "dry run computes the offer: \(String(describing: dry.offer))")
    check(OpenRecords.load(directory: dir).count == 3 && !FileManager.default.fileExists(atPath: offerFile), "dry run touches nothing")
    check(dry.report.first?.contains("2 of 2") == true, "report explains: \(dry.report)")
    let real = OpenRecords.collectOffer(now: 2000, liveIds: [], currentLoginId: "new/1", directory: dir, offerPath: offerFile,
                                        pendingNames: [:], transcriptModified: all, log: { _ in })
    check(JSONFile.load(RestoreOffer.self, from: offerFile)?.sessions.map(\.sessionId) == real.offer?.sessions.map(\.sessionId),
          "offer saved")
    check(OpenRecords.load(directory: dir).map(\.record.session.sessionId) == [c], "previous login's records consumed, this login's kept")
    OpenRecords.sweep(currentLoginId: "new/1", now: 1000 + Restore.endedGrace - 1, directory: dir, isAlive: { _ in false })
    check(OpenRecords.load(directory: dir).count == 1, "just-closed tab kept a moment (a restart may follow)")
    OpenRecords.sweep(currentLoginId: "new/1", now: 2000, directory: dir, isAlive: { _ in true })
    check(OpenRecords.load(directory: dir).count == 1, "wrapper still alive → kept")
    OpenRecords.sweep(currentLoginId: "new/1", now: 2000, directory: dir, isAlive: { _ in false })
    check(OpenRecords.load(directory: dir).isEmpty, "tab closed during this login → swept")
    OpenRecords.write(rec(a, login: "old/1", endedAt: 1000), directory: dir)
    OpenRecords.sweep(currentLoginId: "new/1", now: 9999, directory: dir, isAlive: { _ in false })
    check(OpenRecords.load(directory: dir).count == 1, "sweep never touches another login's records")
    // The offer can't be saved → the records stay for next time.
    OpenRecords.write(rec(b, login: "old/1", pid: 130, endedAt: 1000), directory: dir)
    _ = OpenRecords.collectOffer(now: 2000, liveIds: [], currentLoginId: "new/1", directory: dir,
                                 offerPath: "/nonexistent-csm-dir/offer.json", pendingNames: [:], transcriptModified: all, log: { _ in })
    check(OpenRecords.load(directory: dir).count == 2, "offer not saved → records not deleted")
    try? FileManager.default.removeItem(atPath: dir)

    // A wrapper counts as alive only if its pid runs a process started before its last heartbeat.
    let me = OpenRecord(loginId: "l", shimPid: getpid(), claudePid: 0, heartbeat: Date().timeIntervalSince1970,
                        session: saved(a))
    check(OpenRecords.wrapperAlive(me), "running wrapper is alive")
    var reused = me
    reused.heartbeat = 1_000_000  // record far older than the process now holding that pid
    check(!OpenRecords.wrapperAlive(reused), "pid reused by a newer process → not that wrapper")
    var gone = me
    gone.shimPid = 999_999
    check(!OpenRecords.wrapperAlive(gone), "no such process → dead")

    // The terminal app: gone once its pid is free or runs a process started at another time.
    var term = me
    term.terminalPid = getpid()
    term.terminalStarted = ProcessTree.startTime(getpid())
    check(!OpenRecords.terminalGone(term), "terminal app still running → not gone")
    term.terminalStarted = (term.terminalStarted ?? 0) - 3600
    check(OpenRecords.terminalGone(term), "pid reused by another process → terminal gone")
    term.terminalPid = 999_999
    check(OpenRecords.terminalGone(term), "no such process → terminal gone")
    check(!OpenRecords.terminalGone(me), "unknown terminal (older record) → never counted as gone")
    let oldJSON = #"{"loginId":"l","shimPid":1,"claudePid":2,"heartbeat":3,"session":{"sessionId":"x","cwd":"/tmp","renamePending":false,"terminal":"terminal","lastUsed":0}}"#
    check((try? JSONDecoder().decode(OpenRecord.self, from: Data(oldJSON.utf8)))?.terminalPid == nil,
          "record from an older shim (no terminal fields) still decodes")

    // Terminal app quit during this login (no restart): its sessions are offered too.
    do {
        func trec(_ id: String, pid: Int32, terminal: Int32 = 500, endedAt: Double, lastUsed: Double = 0) -> OpenRecord {
            var r = rec(id, login: "new/1", pid: pid, endedAt: endedAt, lastUsed: lastUsed)
            r.terminalPid = terminal
            r.terminalStarted = 10
            return r
        }
        let quitAll: (OpenRecord) -> Bool = { _ in true }
        func tOffer(_ records: [OpenRecord], quit: @escaping (OpenRecord) -> Bool = quitAll, live: Set<String> = [],
                    transcript: (String) -> Double? = all) -> [String] {
            Restore.offer(records: records, currentLoginId: "new/1", liveIds: live, pendingNames: [:],
                          transcriptModified: transcript, now: 2000, quitTerminal: quit).map(\.sessionId)
        }
        let quitSet = [trec(a, pid: 100, endedAt: 1000, lastUsed: 1), trec(b, pid: 110, endedAt: 1003, lastUsed: 2)]
        check(tOffer(quitSet) == [b, a], "terminal quit → its sessions offered without a restart")
        check(tOffer(quitSet, quit: { _ in false }).isEmpty, "terminal still running (tabs closed) → nothing")
        check(tOffer([trec(a, pid: 100, endedAt: 500), trec(b, pid: 110, endedAt: 1000)]) == [b],
              "tab closed long before the terminal quit → not offered")
        check(tOffer([trec(a, pid: 100, terminal: 500, endedAt: 500), trec(b, pid: 110, terminal: 600, endedAt: 1000)],
                     transcript: { $0 == a ? 500 : 1000 }).sorted()
              == [a, b].sorted(), "two terminal apps quit at different times → each judged on its own end")
        check(tOffer(quitSet, live: [a]) == [b], "resumed by hand → not offered")
        check(tOffer(quitSet, transcript: { $0 == a ? 1000 + Restore.usedAfterSlack + 60 : 1000 }) == [b],
              "used after the terminal quit → not offered")

        // Files: swept unless the terminal is gone, then collected by the app.
        let tdir = NSTemporaryDirectory() + "csm-quit-test-\(getpid())"
        let tOfferFile = tdir + "/offer.json"
        try? FileManager.default.createDirectory(atPath: tdir, withIntermediateDirectories: true)
        for r in quitSet { OpenRecords.write(r, directory: tdir) }
        OpenRecords.sweep(currentLoginId: "new/1", now: 2000, directory: tdir, isAlive: { _ in false }, terminalGone: { _ in true })
        check(OpenRecords.load(directory: tdir).count == 2, "sweep keeps records whose terminal app is gone")
        var lines: [String] = []
        let none = OpenRecords.collectOffer(now: 2000, liveIds: [], currentLoginId: "new/1", directory: tdir, offerPath: tOfferFile,
                                            pendingNames: [:], transcriptModified: all, isAlive: { _ in false },
                                            terminalGone: { _ in false }, logEmpty: false, log: { lines.append($0) })
        check(none.offer == nil && lines.isEmpty && OpenRecords.load(directory: tdir).count == 2,
              "terminal still running → nothing collected, nothing logged (periodic call): \(lines)")
        let alive = OpenRecords.collectOffer(now: 2000, liveIds: [], currentLoginId: "new/1", directory: tdir, offerPath: tOfferFile,
                                             pendingNames: [:], transcriptModified: all, isAlive: { _ in true },
                                             terminalGone: { _ in true }, logEmpty: false, log: { _ in })
        check(alive.offer == nil, "wrapper still running (terminal quitting right now) → not yet")
        let got = OpenRecords.collectOffer(now: 2000, liveIds: [], currentLoginId: "new/1", directory: tdir, offerPath: tOfferFile,
                                           pendingNames: [:], transcriptModified: all, isAlive: { _ in false },
                                           terminalGone: { _ in true }, logEmpty: false, log: { lines.append($0) })
        check(got.offer?.sessions.map(\.sessionId) == [b, a], "terminal gone → offered: \(String(describing: got.offer))")
        check(lines.first == "restore: 2 of 2 sessions from a quit terminal offered", "logged: \(lines)")
        check(OpenRecords.load(directory: tdir).isEmpty && JSONFile.load(RestoreOffer.self, from: tOfferFile) != nil,
              "records consumed once the offer is saved")
        OpenRecords.write(trec(c, pid: 120, endedAt: 1000), directory: tdir)
        OpenRecords.sweep(currentLoginId: "new/1", now: 2000, directory: tdir, isAlive: { _ in false }, terminalGone: { _ in false })
        check(OpenRecords.load(directory: tdir).isEmpty, "terminal still running → closed tab swept as before")
        try? FileManager.default.removeItem(atPath: tdir)
    }

    // Mode asked for on the command line.
    check(Restore.requestedMode(args: ["--permission-mode", "plan"]) == .plan, "mode from args")
    check(Restore.requestedMode(args: ["--permission-mode=acceptEdits"]) == .acceptEdits, "mode from args with =")
    check(Restore.requestedMode(args: ["--dangerously-skip-permissions"]) == .bypassPermissions, "bypass from args")
    check(Restore.requestedMode(args: ["-r"]) == nil, "no mode in args")

    // Pending offers survive a second restart.
    let pending = RestoreOffer(createdAt: 1000, sessions: [saved(a, lastUsed: 1)])
    check(RestoreOffer.merged(pending: pending, new: [], now: 2000)?.sessions.map(\.sessionId) == [a], "pending kept when nothing new")
    check(RestoreOffer.merged(pending: pending, new: [saved(b, lastUsed: 5)], now: 2000)?.sessions.map(\.sessionId) == [b, a],
          "new candidates merged in")
    check(RestoreOffer.merged(pending: pending, new: [], now: 1000 + Restore.offerLifetime + 1) == nil, "old offer expires")
    check(RestoreOffer.merged(pending: nil, new: [], now: 1) == nil, "nothing → no offer")

    // Modes.
    check(Restore.cliMode(.manual) == "manual" && Restore.cliMode(.plan) == "plan" && Restore.cliMode(.acceptEdits) == "acceptEdits",
          "CLI mode names")
    check(saved(a, mode: .bypassPermissions).restoredMode == .manual, "bypass reopens in manual")
    check(Restore.script(for: saved(a), shim: "/x/claude")?.contains("--permission-mode") == false, "unknown mode → no flag")
    check(Restore.script(for: saved(a, mode: .bypassPermissions), shim: "/x/claude")?.contains("--permission-mode manual") == true,
          "bypass → --permission-mode manual")

    // Quoting: really run it the way a tab does — the launch line typed into the user's shell (zsh, bash, sh,
    // fish when installed), which runs the restore script — against a fake shim printing its folder and arguments.
    let sandbox = NSTemporaryDirectory() + "csm-quote-test-\(getpid())"
    let shim = "\(sandbox)/my tools/claude"
    try? FileManager.default.createDirectory(atPath: "\(sandbox)/my tools", withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(atPath: "\(sandbox)/run dir", withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: shim, contents: Data("#!/bin/sh\npwd -P\nfor a in \"$@\"; do echo \"$a\"; done\n".utf8),
                                   attributes: [.posixPermissions: 0o755])
    func run(_ shell: String, _ command: String) -> [String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: shell)
        p.arguments = ["-c", command]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .split(separator: "\n").map(String.init)
    }
    var resolved = [CChar](repeating: 0, count: Int(PATH_MAX))
    let realSandbox = realpath(sandbox, &resolved) != nil ? String(cString: resolved) : sandbox
    let shells = ["/bin/zsh", "/bin/bash", "/bin/sh", "/opt/homebrew/bin/fish", "/usr/local/bin/fish"]
        .filter { FileManager.default.isExecutableFile(atPath: $0) }
    for name in ["web shop", "it's", "say \"hi\"", "back\\slash", "it\\'s", "$HOME `x` $(id)", "café-日本", "-dash"] {
        try? FileManager.default.createDirectory(atPath: "\(sandbox)/\(name)", withIntermediateDirectories: true)
        let s = SavedSession(sessionId: a, cwd: "\(sandbox)/\(name)", mode: .plan)
        for shell in shells {
            guard let prepared = Restore.prepare(s, shim: shim, directory: "\(sandbox)/run dir") else {
                check(false, "refused \(name)"); continue
            }
            let got = run(shell, prepared.line)
            check(got == ["\(realSandbox)/\(name)", "--resume", a, "--permission-mode", "plan"],
                  "\(shell) runs the shim in \(name): \(got)")
            check(!FileManager.default.fileExists(atPath: prepared.path), "restore script removes itself")
        }
    }
    let scriptPerms = Restore.prepare(saved(a), shim: shim, directory: "\(sandbox)/run dir").flatMap {
        (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.posixPermissions] as? Int
    }
    check(scriptPerms == 0o600, "restore script is owner-only: \(String(scriptPerms ?? 0, radix: 8))")
    Restore.sweepScripts(directory: "\(sandbox)/run dir", olderThan: -1)
    check((try? FileManager.default.contentsOfDirectory(atPath: "\(sandbox)/run dir"))?.isEmpty == true, "unused scripts swept")
    try? FileManager.default.removeItem(atPath: sandbox)
    check(Restore.launchLine(scriptPath: "/Users/o'brien/x.zsh") == nil, "launch line refuses quotes in its path")
    check(Restore.launchLine(scriptPath: "/Users/me/.claude-sessions-monitor/run/restore-x.zsh")
          == "/bin/zsh /Users/me/.claude-sessions-monitor/run/restore-x.zsh", "plain launch line")
    check(Restore.script(for: SavedSession(sessionId: a, cwd: "/tmp/x\nrm -rf ~"), shim: "/x") == nil, "newline in folder refused")
    check(Restore.script(for: SavedSession(sessionId: a, cwd: "/tmp/\u{1B}[2J"), shim: "/x") == nil, "escape in folder refused")
    check(Restore.script(for: SavedSession(sessionId: "x; rm -rf ~", cwd: "/tmp"), shim: "/x") == nil, "odd session id refused")
    check(Restore.appleScriptLiteral(#"a "b" \c"#) == #""a \"b\" \\c""#, "AppleScript literal")

    // Terminal choice and transcript lookup.
    check(TerminalKind(hostAppPath: "/Applications/iTerm.app") == .iterm, "iTerm stays iTerm")
    check(TerminalKind(hostAppPath: "/Applications/Visual Studio Code.app") == .terminal, "VS Code → Terminal.app")
    check(TerminalKind(hostAppPath: nil) == .terminal, "unknown → Terminal.app")
    let projects = NSTemporaryDirectory() + "csm-projects-test-\(getpid())"
    try? FileManager.default.createDirectory(atPath: "\(projects)/-tmp-webshop-ui", withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: "\(projects)/-tmp-webshop-ui/\(a).jsonl", contents: Data())
    check(Restore.transcriptModified(sessionId: a, projectsDir: projects).map { abs($0 - Date().timeIntervalSince1970) < 60 } == true,
          "transcript found in its project folder, with its write time")
    check(Restore.transcriptModified(sessionId: b, projectsDir: projects) == nil, "missing transcript")
    try? FileManager.default.removeItem(atPath: projects)

    // Login id: stable within a login, never empty.
    check(Restore.currentLoginId() == Restore.currentLoginId() && Restore.currentLoginId().contains("/"), "login id")
    check(Restore.bootTime() > 1_600_000_000, "boot time")
}

print("\n\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
