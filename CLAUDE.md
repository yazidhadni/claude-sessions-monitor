# claude-sessions-monitor — notes for Claude Code sessions

See `README.md` for what this is and how it works, `TODO.md` for what's next, `docs/DESIGN.md` for the UI spec.

## Rules

- **Claude Code is third-party and is never modified**: not its binary, install dir, or `~/.claude/settings.json`.
  Everything goes through the wrapper (`claude` on `PATH` = `csm`) and per-session `--settings`.
  Claude's registry (`~/.claude/sessions/*.json`) and transcripts are read-only.
- **Public repo**: never commit company, client or personal data (paths, PR links, ticket ids, names) in code,
  docs, test captures (`Sources/csm-tests/Fixtures/*.raw`) or screenshots (`docs/flight-deck.png`). Use neutral
  names (`webshop-ui`, `APP-1536`). Hook events carry only short labels, never file contents or tool output.
- **Git identity is repo-local**: the personal one already set in `.git/config` (not the global work identity).
  Pushes go to `github.com/yazidhadni/claude-sessions-monitor`. `git push` and `gh` both use the active `gh`
  account, which is usually the work one: switch first, push, switch back —
  `gh auth switch -u yazidhadni && git push; gh auth switch -u <previous default>`.
- Never push without asking first.

## Build, test, install

```bash
Scripts/build.sh release            # swiftc, not SwiftPM (SwiftPM breaks on Command-Line-Tools-only installs)
build/release/csm-tests             # unit tests, plain executable (no XCTest)
E2E_CONFIG=release E2E_CWD=<a trusted folder> python3 -I Scripts/e2e_shim.py [--prompt]   # live, vs real Claude
build/release/csm install --app build/release/app.noindex/ClaudeSessionsMonitor.app       # install, no launch
```

- Tests that start Claude or the app must run sandboxed: `CSM_ROOT` under `build/` and a hermetic `PATH`
  (see `Scripts/e2e_shim.py`). Never launch or restart the user's real app or touch real shim sockets in
  `~/.claude-sessions-monitor/run/` while they have live sessions.
- `E2E_CWD` must be a folder Claude already trusts, or the session stops at the trust prompt
  (whose default option is "No, exit").
- Installing replaces binaries with new files (remove + copy), so running sessions keep working on the old
  version; only sessions started afterwards use the new one.
- The app icon is drawn by `Scripts/make-icon.swift` (run from the repo root); `Resources/AppIcon.icns` is committed.

## Restore after restart

Each shim keeps `open/<login hash>-<claude pid>.json` (`RecordKeeper`, `OpenRecords`) while its session is open and
deletes it only on a deliberate end (`Restore.isDeliberateEnd`: Claude exited by itself, no signal to the wrapper,
terminal still there). The app only reads: at launch `OpenRecords.collectOffer` turns other logins' records into the
offer (saved first, records deleted after) and logs a `restore:` line. Same login, terminal app gone (record's
`terminalPid` + `terminalStarted` no longer running, wrapper dead): `sweep` keeps the record and the app collects
it every `sweepInterval` too (Cmd+Q on Terminal without a restart). Login id = `kern.bootsessionuuid` + audit
session; tests pretend a restart with `CSM_LOGIN_ID` and a terminal app with `CSM_TERMINAL_PID`. `csm doctor` shows a
dry run. `e2e_shim.py --prompt` checks the record lifecycle (written, removed on Ctrl-C ×2, kept on SIGHUP, offered
after a pretend restart or once the stand-in terminal is killed) and that
`csm restore-command` resumes the same id, name and mode.
Don't test the AppleScript reopen against the user's real Terminal while they work without asking.

## After a Claude Code update

Screen detection relies on undocumented TUI text. After an update run `csm doctor` and the e2e tests.
Patterns live in `Sources/CSMCore/ScreenAnalysis.swift`; add a fixture + test for each new shape
(e.g. 2.1.33x added a dimmed `Try "…"` placeholder in the empty input box and a `← 1 agent` footer chip).
Question menus are found by their key-hint footer ("Enter to select · … · Esc to cancel"), except the
"Review your answers" step of a multi-question form, which has none and is found by the `← … ✔ Submit →` tab bar.

## Debugging sessions that end on their own

Each wrapped session writes one line to `~/.claude-sessions-monitor/exits.log` (exit code or signal, signals
received, terminal closed, last app action). `wrapper vanished without cleanup` = the wrapper was force-killed
(no chance to log).

SIGPIPE was the cause of sessions dying silently (its default action killed the wrapper, and Claude with it).
Since 2026-12-06 the wrapper catches it and logs `wrapper got SIGPIPE (ignored, session kept)`: zero sessions
lost since. Its source is still unknown: it hits every open wrapper in the same second. Ruled out (2026-12-17):
the app quitting or relaunching (8 times in a row with none), and the shim's sockets (they set `SO_NOSIGPIPE`,
which macOS honors for `write()`; the log lines also lack "write to … failed", so not the terminal or PTY either).
None at all since 2026-12-16 22:47. Crash reports: `~/Library/Logs/DiagnosticReports/` (`ClaudeSessionsMonitor-*.ips`, `claude-*.ips`).
