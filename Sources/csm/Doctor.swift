import CSMCore
import Foundation

enum Doctor {
    static func run() {
        let env = ProcessInfo.processInfo.environment
        let firstClaude = (env["PATH"] ?? "").split(separator: ":").map { "\($0)/claude" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        report("`claude` on PATH", firstClaude ?? "none", ok: firstClaude == Paths.claudeShim)
        let real = RealClaude.resolve()
        report("real claude", real ?? "not found", ok: real != nil)
        report("hook settings", Paths.hookSettings, ok: FileManager.default.fileExists(atPath: Paths.hookSettings))
        let appUp = UnixSocket.connect(path: Paths.appSocket, timeoutMs: 200).map { close($0); return true } ?? false
        report("app listening", Paths.appSocket, ok: appUp)

        restoreStatus()

        let sessions = Registry.load()
        print("\nLive sessions: \(sessions.count)")
        for s in sessions {
            let wrapped = ShimClient.isAvailable(claudePid: s.pid)
            var line = "  pid \(s.pid)  \(s.name ?? "?")  status=\(s.status ?? "?")"
            if let waiting = s.waitingFor { line += " (\(waiting))" }
            if wrapped, let r = ShimClient.send(claudePid: s.pid, ShimRequest(op: .state)), let st = r.state {
                line += "  mode=\(st.mode?.rawValue ?? "?")"
                if let menu = st.menu { line += "  prompt=\"\(menu.title)\" options=\(menu.options.count)" }
                if st.inputText != nil { line += "  input=\(st.inputEmpty ? "empty" : "typed")" }
            } else {
                line += wrapped ? "  shim not answering" : "  (not wrapped: read-only)"
            }
            print(line)
        }
    }

    /// Restore after restart: the shims' records and what the app would offer now (read-only).
    static func restoreStatus() {
        let login = Restore.currentLoginId()
        let records = OpenRecords.load().map(\.record)
        let mine = records.filter { $0.loginId == login }
        let open = mine.filter { $0.session.endedAt == nil }.count
        let quit = mine.filter { !OpenRecords.wrapperAlive($0) && OpenRecords.terminalGone($0) }.count
        let live = Set(Registry.load().map(\.sessionId))
        let dry = OpenRecords.collectOffer(liveIds: live, currentLoginId: login, dryRun: true)
        report("restore", "\(open) open records (this login) · \(mine.count - open - quit) recently ended · "
            + "\(quit) from a quit terminal · \(records.count - mine.count) from a previous login · "
            + "offer now: \(dry.offer?.sessions.count ?? 0)", ok: true)
        for line in dry.report { print("  \(line)") }
    }

    static func restoreCommand(args: [String]) {
        guard args.count >= 2 else {
            print("usage: csm restore-command <session-id> <cwd> [mode]   (writes the restore script, prints the line to type)")
            exit(2)
        }
        let mode = args.count > 2 ? PermissionMode(hookValue: args[2]) : nil
        let s = SavedSession(sessionId: args[0], cwd: args[1], mode: mode)
        guard let prepared = Restore.prepare(s) else {
            print("refused: invalid session id or control characters in the folder")
            exit(1)
        }
        print(prepared.line)
    }

    static func dumpScreen(args: [String]) {
        guard let pidString = args.first, let pid = Int32(pidString) else {
            print("usage: csm screen <claude-pid>")
            exit(2)
        }
        guard let r = ShimClient.send(claudePid: pid, ShimRequest(op: .lines)) else {
            print("no shim for pid \(pid)")
            exit(1)
        }
        for line in r.lines ?? [] { print(line) }
        if let st = r.state, let data = try? JSONEncoder().encode(st) {
            print("\nanalysis: \(String(decoding: data, as: UTF8.self))")
        }
    }

    static func control(args: [String]) {
        guard args.count >= 2, let pid = Int32(args[0]) else {
            print("usage: csm ctl <claude-pid> mode <m> | answer <n> | cancel | rename <name>")
            exit(2)
        }
        let title = ShimClient.send(claudePid: pid, ShimRequest(op: .state))?.state?.menu?.title
        let request: ShimRequest
        switch args[1] {
        case "mode":
            guard args.count > 2, let mode = PermissionMode(hookValue: args[2]) else { print("unknown mode"); exit(2) }
            request = ShimRequest(op: .setMode, mode: mode)
        case "answer":
            guard args.count > 2, let n = Int(args[2]) else { print("missing option number"); exit(2) }
            request = ShimRequest(op: .answer, option: n, expectTitle: title)
        case "answertext":
            guard args.count > 3, let n = Int(args[2]) else { print("missing option number / text"); exit(2) }
            request = ShimRequest(op: .answerText, option: n, expectTitle: title, text: args[3...].joined(separator: " "))
        case "cancel":
            request = ShimRequest(op: .cancel, expectTitle: title)
        case "rename":
            guard args.count > 2 else { print("missing name"); exit(2) }
            request = ShimRequest(op: .command, text: "/rename " + args[2...].joined(separator: " "))
        case "raw":
            guard args.count > 2 else { print("missing text"); exit(2) }
            request = ShimRequest(op: .rawKeys, text: args[2...].joined(separator: " "))
        default:
            print("unknown command \(args[1])")
            exit(2)
        }
        guard let r = ShimClient.send(claudePid: pid, request) else {
            print("no shim for pid \(pid)")
            exit(1)
        }
        print(r.ok ? "ok" : "refused: \(r.error ?? "?")")
        exit(r.ok ? 0 : 1)
    }

    static func report(_ label: String, _ value: String, ok: Bool) {
        print("\(ok ? "✓" : "✗") \(label.padding(toLength: 18, withPad: " ", startingAt: 0)) \(value)")
    }
}
