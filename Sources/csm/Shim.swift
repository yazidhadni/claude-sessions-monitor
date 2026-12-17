import CPTY
import CSMCore
import Foundation

// Signal handlers can't capture context: they write the signal number to this pipe.
private var signalPipeWrite: Int32 = -1
private var originalTermios = termios()
private var termiosSaved = false

private let signalHandler: @convention(c) (Int32) -> Void = { sig in
    var byte = UInt8(truncatingIfNeeded: sig)
    _ = write(signalPipeWrite, &byte, 1)
}

private func restoreTerminal() {
    if termiosSaved {
        tcsetattr(0, TCSANOW, &originalTermios)
    }
}

/// `claude` → real Claude Code inside a PTY we own.
/// Bytes are copied unchanged both ways; a side socket lets the app read the screen and press keys.
enum Shim {
    /// Claude subcommands / flags that are not an interactive TUI session: exec directly.
    static let subcommands: Set<String> = [
        "agents", "attach", "auth", "auto-mode", "doctor", "gateway", "import", "install", "logs", "mcp",
        "plugin", "plugins", "purge", "respawn", "rm", "setup-token", "stop", "kill", "ultrareview",
        "update", "upgrade",
    ]
    static let passthroughFlags: Set<String> = ["-p", "--print", "-v", "--version", "-h", "--help", "--bg", "--background"]

    static func shouldWrap(_ args: [String], environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        if environment["CSM_DISABLE"] == "1" { return false }
        guard isatty(0) == 1, isatty(1) == 1 else { return false }
        if args.contains(where: passthroughFlags.contains) { return false }
        if let first = args.first, subcommands.contains(first) { return false }
        return true
    }

    static func run(args: [String]) -> Never {
        guard let real = RealClaude.resolve() else {
            fputs("claude-sessions-monitor: real `claude` not found on PATH (set realClaude in \(Paths.config))\n", stderr)
            exit(127)
        }
        guard shouldWrap(args) else { execReal(real, args) }
        var childArgs = args
        if !args.contains(where: { $0 == "--settings" || $0.hasPrefix("--settings=") }) {
            HookSettings.ensureFile()
            childArgs = ["--settings", Paths.hookSettings] + args
        }
        PTYSession(real: real, args: childArgs).run()
    }

    static func execReal(_ real: String, _ args: [String]) -> Never {
        let argv = ([real] + args).map { strdup($0) } + [nil]
        execv(real, argv)
        perror("claude-sessions-monitor: exec")
        exit(127)
    }
}

final class PTYSession {
    let real: String
    let args: [String]
    let allowsBypass: Bool

    private var child: pid_t = 0
    private var master: Int32 = -1
    private var signalRead: Int32 = -1
    private var listenFd: Int32 = -1
    private var socketPath = ""
    private var stdinOpen = true
    private var screen = Screen(rows: 40, cols: 120)
    /// This session's record for restore after a restart.
    private var keeper: RecordKeeper?
    private var clients: [Int32: Data] = [:]

    // For the exit log: what happened just before the session ended.
    private let startedAt = Date()
    private var signalsReceived: [String] = []
    private var stdinClosedAt: Date?
    private var lastAppAction: (op: String, at: Date)?
    private var lastEpipe: String?

    // Closed-loop mode switch: press Shift+Tab, look at the footer, repeat.
    private var modeTarget: PermissionMode?
    private var modeSteps = 0
    private var lastModeKey = 0.0
    private var modeBeforeKey: PermissionMode?
    private static let maxModeSteps = 8

    // Delayed key writes (so a command + Enter isn't taken as a paste).
    private var scheduled: [(due: Double, bytes: [UInt8])] = []

    // Some menus (AskUserQuestion-style) only move the highlight on a digit key and need a
    // separate Enter to confirm; permission-style menus confirm on the digit alone. Rather than
    // guess which kind it is, watch for the highlight actually landing on the pressed option and
    // only then send Enter — so a menu that already confirmed (and moved on to something else,
    // e.g. the normal input box) never gets an unsolicited Enter that could submit stray text.
    private var pendingConfirm: (title: String, option: Int, attempts: Int)?
    private var lastConfirmCheck = 0.0
    private static let maxConfirmAttempts = 8

    init(real: String, args: [String]) {
        self.real = real
        self.args = args
        allowsBypass = args.contains { $0 == "--dangerously-skip-permissions" || $0 == "--allow-dangerously-skip-permissions" }
    }

    func run() -> Never {
        var size = winsize()
        if cpty_get_winsize(0, &size) != 0 || size.ws_row == 0 {
            size.ws_row = 40
            size.ws_col = 120
        }
        var term = termios()
        tcgetattr(0, &term)
        originalTermios = term
        termiosSaved = true

        let argv = ([real] + args).map { strdup($0) } + [nil]
        child = cpty_spawn(real, argv, environ, &term, &size, &master)
        guard child > 0 else {
            perror("claude-sessions-monitor: forkpty")
            exit(1)
        }
        screen = Screen(rows: Int(size.ws_row), cols: Int(size.ws_col))

        setRaw()
        atexit { restoreTerminal() }
        installSignalHandlers()

        Paths.ensureDirectories()
        socketPath = Paths.shimSocket(claudePid: child)
        listenFd = UnixSocket.listen(path: socketPath) ?? -1
        ExitLog.sweepStaleSockets()
        keeper = RecordKeeper(claudePid: child, args: args)

        loop()
    }

    // MARK: - Event loop

    private func loop() -> Never {
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            var fds = [pollfd(fd: signalRead, events: Int16(POLLIN), revents: 0),
                       pollfd(fd: master, events: Int16(POLLIN), revents: 0)]
            if stdinOpen { fds.append(pollfd(fd: 0, events: Int16(POLLIN), revents: 0)) }
            if listenFd >= 0 { fds.append(pollfd(fd: listenFd, events: Int16(POLLIN), revents: 0)) }
            for fd in clients.keys { fds.append(pollfd(fd: fd, events: Int16(POLLIN), revents: 0)) }

            let timeout: Int32 = (modeTarget != nil || pendingConfirm != nil || !scheduled.isEmpty) ? 50 : 1000
            let ready = poll(&fds, nfds_t(fds.count), timeout)
            if ready < 0 && errno != EINTR { finish(status: nil) }

            if ready > 0 {
                for pfd in fds where pfd.revents != 0 {
                    switch pfd.fd {
                    case signalRead: handleSignals()
                    case master: readMaster(&buffer)
                    case 0: readStdin(&buffer)
                    case listenFd: acceptClient()
                    default: readClient(pfd.fd)
                    }
                }
            }
            runScheduled()
            tickModeSwitch()
            tickPendingConfirm()
            keeper?.tick(screen: screen)
        }
    }

    private func readMaster(_ buffer: inout [UInt8]) {
        let n = read(master, &buffer, buffer.count)
        if n > 0 {
            buffer.withUnsafeBytes { raw in
                let chunk = UnsafeRawBufferPointer(rebasing: raw[0..<n])
                writeAll(1, chunk)
                screen.feed(chunk)
            }
        } else if n == 0 || (errno != EINTR && errno != EAGAIN) {
            // Slave side closed: Claude is gone. Reap it for the exit code.
            var status: Int32 = 0
            waitpid(child, &status, 0)
            finish(status: status)
        }
    }

    private func readStdin(_ buffer: inout [UInt8]) {
        let n = read(0, &buffer, buffer.count)
        if n > 0 {
            // The person at the keyboard always wins over an app-driven mode switch or confirm-chase.
            modeTarget = nil
            pendingConfirm = nil
            buffer.withUnsafeBytes { writeAll(master, UnsafeRawBufferPointer(rebasing: $0[0..<n])) }
        } else if n == 0 || (errno != EINTR && errno != EAGAIN) {
            stdinOpen = false
            stdinClosedAt = Date()
        }
    }

    private func writeAll(_ fd: Int32, _ bytes: UnsafeRawBufferPointer) {
        guard var p = bytes.baseAddress else { return }
        var left = bytes.count
        while left > 0 {
            let n = write(fd, p, left)
            if n < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                if errno == EPIPE { lastEpipe = fd == 1 ? "terminal" : fd == master ? "claude pty" : "fd \(fd)" }
                return
            }
            left -= n
            p = p.advanced(by: n)
        }
    }

    private func sendKeys(_ s: String) {
        let bytes = Array(s.utf8)
        bytes.withUnsafeBytes { writeAll(master, $0) }
    }

    // MARK: - Signals & child lifecycle

    private func installSignalHandlers() {
        var fds: [Int32] = [0, 0]
        pipe(&fds)
        signalRead = fds[0]
        signalPipeWrite = fds[1]
        for fd in fds {
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        }
        // SIGPIPE too: its default action kills the wrapper silently (no log, no crash report),
        // which takes the Claude session down with it. Writes then just fail with EPIPE.
        for sig in [SIGWINCH, SIGCHLD, SIGHUP, SIGTERM, SIGINT, SIGQUIT, SIGPIPE] {
            signal(sig, signalHandler)
        }
    }

    private func handleSignals() {
        var byte: UInt8 = 0
        while read(signalRead, &byte, 1) == 1 {
            switch Int32(byte) {
            case SIGWINCH: syncWindowSize()
            case SIGCHLD: reapChild()
            case SIGPIPE:
                // Not Claude's business: keep running, but leave a trace of where it came from.
                ExitLog.append("claude=\(child)  wrapper got SIGPIPE (ignored, session kept)\(lastEpipe.map { "  write to \($0) failed" } ?? "")")
            case let sig:
                // Tab closed / terminated: pass it on, exit when Claude exits.
                signalsReceived.append(ExitLog.signalName(sig))
                kill(child, sig)
            }
        }
    }

    private func syncWindowSize() {
        var size = winsize()
        guard cpty_get_winsize(0, &size) == 0, size.ws_row > 0 else { return }
        _ = cpty_set_winsize(master, &size)  // kernel sends SIGWINCH to Claude
        screen.resize(rows: Int(size.ws_row), cols: Int(size.ws_col))
    }

    private func reapChild() {
        var status: Int32 = 0
        let r = waitpid(child, &status, WNOHANG | WUNTRACED)
        guard r == child else { return }
        if status & 0xFF == 0x7F {
            // Claude suspended itself (Ctrl+Z): suspend us too so the shell regains the terminal.
            restoreTerminal()
            kill(getpid(), SIGSTOP)
            // Resumed by `fg`.
            setRaw()
            syncWindowSize()
            kill(child, SIGCONT)
            return
        }
        drainMaster()
        finish(status: status)
    }

    private func drainMaster() {
        _ = fcntl(master, F_SETFL, fcntl(master, F_GETFL) | O_NONBLOCK)
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(master, &buffer, buffer.count)
            guard n > 0 else { break }
            buffer.withUnsafeBytes { writeAll(1, UnsafeRawBufferPointer(rebasing: $0[0..<n])) }
        }
    }

    private func finish(status: Int32?) -> Never {
        resetTerminalModes()
        restoreTerminal()
        logExit(status: status)
        if !socketPath.isEmpty { unlink(socketPath) }
        guard let status else { exit(1) }
        if status & 0x7F == 0 { exit((status >> 8) & 0xFF) }
        exit(128 + (status & 0x7F))
    }

    /// One line in `exits.log`: how Claude ended and what came just before (signals, app keys).
    private func logExit(status: Int32?) {
        let now = Date()
        func ago(_ d: Date) -> String { "\(Int(now.timeIntervalSince(d)))s before" }
        var parts = ["claude=\(child)", status.map(ExitLog.describe) ?? "wrapper error (\(String(cString: strerror(errno))))",
                     "ran \(Int(now.timeIntervalSince(startedAt)) / 60)min",
                     "cwd=\(FileManager.default.currentDirectoryPath.replacingOccurrences(of: Paths.home, with: "~"))"]
        if !signalsReceived.isEmpty { parts.append("wrapper received \(signalsReceived.joined(separator: ", "))") }
        if let d = stdinClosedAt { parts.append("terminal input closed \(ago(d))") }
        if let a = lastAppAction { parts.append("last app action: \(a.op) \(ago(a.at))") }
        if let record = keeper?.finish(status: status, signals: signalsReceived, terminalClosed: stdinClosedAt != nil) {
            parts.append(record)
        }
        ExitLog.append(parts.joined(separator: "  "))
    }

    /// Turn off what Claude may have switched on in the terminal (mouse reporting, bracketed paste,
    /// focus events, kitty keyboard, hidden cursor). Claude does this itself on a clean exit; after an
    /// abrupt end the terminal would otherwise keep typing mouse coordinates into the shell.
    private func resetTerminalModes() {
        guard isatty(1) == 1 else { return }
        let reset = "\u{1B}[?1000l\u{1B}[?1002l\u{1B}[?1003l\u{1B}[?1005l\u{1B}[?1006l\u{1B}[?1015l"
            + "\u{1B}[?1004l\u{1B}[?2004l\u{1B}[<u\u{1B}[?25h"
        Array(reset.utf8).withUnsafeBytes { writeAll(1, $0) }
    }

    private func setRaw() {
        var raw = originalTermios
        cfmakeraw(&raw)
        tcsetattr(0, TCSANOW, &raw)
    }

    // MARK: - Control socket

    private func acceptClient() {
        guard let fd = UnixSocket.acceptSameUser(listenFd) else { return }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        clients[fd] = Data()
    }

    private func readClient(_ fd: Int32) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let n = read(fd, &buffer, buffer.count)
        if n <= 0 {
            if n < 0 && errno == EAGAIN { return }
            closeClient(fd)
            return
        }
        clients[fd, default: Data()].append(contentsOf: buffer[0..<n])
        guard let data = clients[fd], let newline = data.firstIndex(of: 0x0A) else {
            if (clients[fd]?.count ?? 0) > 65536 { closeClient(fd) }
            return
        }
        let response: ShimResponse
        if let request = try? JSONDecoder().decode(ShimRequest.self, from: data[data.startIndex..<newline]) {
            response = handle(request)
        } else {
            response = ShimResponse(ok: false, error: "bad request")
        }
        if var out = try? JSONEncoder().encode(response) {
            out.append(0x0A)
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK)
            _ = UnixSocket.writeAll(fd, out)
        }
        closeClient(fd)
    }

    private func closeClient(_ fd: Int32) {
        close(fd)
        clients[fd] = nil
    }

    func handle(_ request: ShimRequest) -> ShimResponse {
        let state = ScreenAnalysis.analyze(screen.lines())
        if request.op != .state && request.op != .lines { lastAppAction = (request.op.rawValue, Date()) }
        func fail(_ message: String) -> ShimResponse {
            ShimResponse(ok: false, error: message, state: state, claudePid: child)
        }
        switch request.op {
        case .state:
            return ShimResponse(ok: true, state: state, claudePid: child)

        case .lines:
            return ShimResponse(ok: true, state: state, lines: screen.lines(), claudePid: child)

        case .answer:
            // Re-checked here, atomically with the key press: if the prompt was already
            // answered in the terminal, nothing is typed.
            guard let menu = state.menu else { return fail("no prompt on screen") }
            if let expected = request.expectTitle, expected != menu.title { return fail("prompt changed") }
            guard let option = menu.options.first(where: { $0.number == request.option }) else {
                return fail("unknown option")
            }
            sendKeys(String(option.number))
            if !option.isFreeTextEntry {
                // If this is a menu that only highlights on a digit (not one that confirms
                // immediately, like a permission prompt), chase it with Enter once the highlight lands.
                pendingConfirm = (menu.title, option.number, 0)
                lastConfirmCheck = Date().timeIntervalSince1970
            }
            // The free-text entry: just navigate there and stop. Typing (op .answerText) comes next;
            // auto-confirming here would submit an empty answer, which Claude Code treats as "declined".
            return ShimResponse(ok: true, state: state, claudePid: child)

        case .cancel:
            guard let menu = state.menu else { return fail("no prompt on screen") }
            if let expected = request.expectTitle, expected != menu.title { return fail("prompt changed") }
            sendKeys(Keys.escape)
            return ShimResponse(ok: true, state: state, claudePid: child)

        case .setMode:
            guard let target = request.mode else { return fail("missing mode") }
            guard state.inputText != nil else { return fail("input box not visible") }
            if allowsBypass && target != .bypassPermissions && registryStatus() == .busy {
                // Cycling could pass through bypass mode while a tool call is in flight.
                return fail("bypass is in this session's cycle: wait until Claude is idle")
            }
            if state.mode == target { return ShimResponse(ok: true, state: state, claudePid: child) }
            modeTarget = target
            modeSteps = 0
            lastModeKey = 0
            return ShimResponse(ok: true, state: state, claudePid: child)

        case .answerText:
            guard let menu = state.menu else { return fail("no prompt on screen") }
            if let expected = request.expectTitle, expected != menu.title { return fail("prompt changed") }
            guard let option = request.option, menu.selected == option,
                  menu.options.first(where: { $0.number == option }) != nil
            else { return fail("not on the free-text entry — select it first") }
            guard let text = request.text, !text.isEmpty,
                  !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
            else { return fail("invalid text") }
            sendKeys(text)
            schedule(after: 0.25, Keys.enter)
            return ShimResponse(ok: true, state: state, claudePid: child)

        case .command:
            guard let text = request.text, text.hasPrefix("/"),
                  !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
            else { return fail("invalid command") }
            guard state.menu == nil, state.inputEmpty else { return fail("input box busy") }
            sendKeys(text)
            schedule(after: 0.25, Keys.enter)
            return ShimResponse(ok: true, state: state, claudePid: child)

        case .rawKeys:
            guard let text = request.text else { return fail("missing text") }
            sendKeys(text)
            return ShimResponse(ok: true, state: state, claudePid: child)
        }
    }

    private func registryStatus() -> RegistryStatus {
        Registry.entry(pid: child)?.registryStatus ?? .unknown
    }

    private func schedule(after seconds: Double, _ keys: String) {
        scheduled.append((Date().timeIntervalSince1970 + seconds, Array(keys.utf8)))
    }

    private func runScheduled() {
        guard !scheduled.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        let due = scheduled.filter { $0.due <= now }
        scheduled.removeAll { $0.due <= now }
        for item in due { item.bytes.withUnsafeBytes { writeAll(master, $0) } }
    }

    private func tickModeSwitch() {
        guard let target = modeTarget else { return }
        let state = ScreenAnalysis.analyze(screen.lines())
        if state.mode == target || modeSteps >= PTYSession.maxModeSteps || state.inputText == nil {
            modeTarget = nil
            return
        }
        // Next press once the footer reacted to the previous one (or after a timeout).
        let now = Date().timeIntervalSince1970
        let waited = now - lastModeKey
        let reacted = state.mode != modeBeforeKey && waited >= 0.15
        guard modeSteps == 0 || reacted || waited >= 1.5 else { return }
        modeBeforeKey = state.mode
        sendKeys(Keys.shiftTab)
        modeSteps += 1
        lastModeKey = now
    }

    private func tickPendingConfirm() {
        guard let pending = pendingConfirm else { return }
        let now = Date().timeIntervalSince1970
        guard now - lastConfirmCheck >= 0.12 else { return }
        lastConfirmCheck = now
        let state = ScreenAnalysis.analyze(screen.lines())
        guard let menu = state.menu, menu.title == pending.title else {
            // The menu is gone: the digit alone already confirmed it (permission-prompt style).
            pendingConfirm = nil
            return
        }
        if menu.selected == pending.option {
            // Highlight landed on our option but nothing confirmed it yet: press Enter.
            sendKeys(Keys.enter)
            pendingConfirm = nil
            return
        }
        pendingConfirm!.attempts += 1
        if pendingConfirm!.attempts >= PTYSession.maxConfirmAttempts { pendingConfirm = nil }
    }
}
