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
    let entries = Registry.load(directory: dir)
    check(entries.count == 1 && entries.first?.sessionId == "s1", "only live, valid entries: \(entries.map(\.sessionId))")
    check(entries.first?.registryStatus == .waiting, "status parsed")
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

print("\n\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
