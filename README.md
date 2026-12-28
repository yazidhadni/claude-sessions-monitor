# claude-sessions-monitor

One icon in the macOS top bar showing every Claude Code session running on this Mac: what each one is
doing, which one needs your approval, its mode — and letting you approve, answer Claude's questions,
change mode, rename, or jump to its terminal. The terminal keeps working exactly as before; both drive
the same live session.

```
 top bar:   ✦ (all quiet)   ≋ 2 (working)   ⚠ 1 (needs you, blinks)

 click it:
 ✦ SESSIONS 10   ⚠1 ≋2 ☾7
 ⚠ db-migrations-job   needs you     MANUAL  0:42  ↗
     Do you want to proceed?
     python3 manage.py migrate
     [1 Yes] [2 Yes, don't ask again…] [3 Auto] [4 No]
 › ≋ orders-api      Editing models.py   EDITS   4m  ↗
 › ≋ auto-refactor   Running pytest -q   AUTO    1m  ↗
 ──────────────────────────────────────────────────
 › ✓ docs-cleanup                        PLAN   58s  ↗
 › ☾ pricing-page                        AUTO  2h10  ↗
 ▸ 2 more idle
 Open the full window
```

## Install

Requirements: macOS 14+, zsh (the macOS default shell), Xcode Command Line Tools (`xcode-select --install`;
the Xcode IDE is not needed). It builds from source on your Mac, so there is nothing to trust from a download.

```bash
git clone https://github.com/yazidhadni/claude-sessions-monitor.git
cd claude-sessions-monitor
Scripts/install.sh
```

The script builds, runs the unit tests, installs, and opens the app. Then **open a new terminal tab**
(Terminal.app or VS Code) and use `claude` as usual — `claude -r` included. Sessions started before installing
are shown *view only* (no approve/mode buttons) until restarted in a new tab.

Update: `git pull && Scripts/install.sh`. Sessions already open keep the old version until restarted.

## What it touches

| Path | What |
|---|---|
| `~/.claude-sessions-monitor/` | `csm` binary, `claude` (a copy of `csm`, not a symlink: VS Code names terminal tabs after the binary), sockets, hook settings, `exits.log`, open-session records for restore |
| `~/.zshrc` | one marked block putting `~/.claude-sessions-monitor/bin` first in `PATH` |
| `~/Applications/ClaudeSessionsMonitor.app` | the menu-bar app |
| Login items (System Settings › General) | "Open at login" for the app, so it can offer to restore sessions after a restart (switched on once at first launch; toggle in the right-click menu, never re-added after you remove it) |

**Claude Code is never modified**: not its binary, not `~/.claude/settings.json`. Claude's session registry
(`~/.claude/sessions/*.json`) is only read. The app never opens your project folders (no macOS
"access Desktop/Documents" prompt): the git branch shown on a card is read by the hook, inside your terminal.

Uninstall: `~/.claude-sessions-monitor/bin/csm uninstall` (removes all of these).
Bypass for one session: `CSM_DISABLE=1 claude`, or run `/opt/homebrew/bin/claude` directly.

## How it works

```
 terminal tab ──► claude (csm shim) ──PTY──► real claude (unchanged)
                     │ control socket: screen state + key presses
 hooks (csm hook) ───┼──► app socket ──► ClaudeSessionsMonitor.app
 ~/.claude/sessions/*.json (read-only) ──┘
```

- **Shim** — `claude` on your `PATH` is `csm`. For interactive sessions it starts the real Claude inside a
  pseudo-terminal and copies bytes both ways untouched. A small screen emulator tracks what is displayed
  (mode footer, permission prompts and question menus, input box). Non-interactive uses (`claude -p`,
  `claude mcp …`, pipes) exec the real binary directly.
- **Hooks** — the shim starts Claude with `--settings ~/.claude-sessions-monitor/hook-settings.json`
  (session-only, merged with your settings). The hook is observe-only: no output, exit 0, ~30 ms, and it sends
  only short labels (tool name, file name, first 80 chars of a command, git branch) — never file contents or
  tool output.
- **App** — merges the registry (status, name), hook events (current tool, mode, branch) and shim screen state.

### Where you use it

- **Top-bar icon** — the app's only icon: grey ✦ when all is quiet, cyan ≋ + count while sessions work,
  amber ⚠ + count (blinking, steady with Reduce Motion) when one needs you.
- **Left click** — drops down the session list: one line per session, last used first. Sessions that need you
  are open with their buttons (press 1–4 or click); click any other line for its branch, folder, mode and
  rename. It closes after your last answer and gives focus back to the app you were in. The ⏻ button at
  the bottom (or ⌘Q while it's open) quits the app.
- **Right click** — open the full window (the larger card view), keep it on top, open at login, quit.
- **Notifications** — needs approval, finished, no activity for 10 min. Click → jump. An approval
  notification also has the prompt's options as buttons (and a reply field for questions): hover the banner,
  or set the app to *Alerts* in System Settings › Notifications so it stays until you answer. The buttons are
  checked like the panel's: if you already answered or the question changed, nothing is typed and a
  "Not sent" notification says why. Answered prompts remove their notification.

### Restore after a restart or a quit terminal

Shutting down, restarting or logging out ends every Claude session, idle ones included. Each wrapped session's
own wrapper keeps a small record while it is open (`~/.claude-sessions-monitor/open/`: id, folder, name, mode,
terminal) and deletes it only when you end the session yourself. Whatever a restart left behind, the app offers
back at the next login, the way a browser offers to restore its tabs: a notification ("↺ 6 sessions were left
open", with *Restore all*) and a banner at the top of the list with a checklist. Nothing reopens
without you. It works whether or not the app was running when the Mac went down.

Quitting the terminal app itself (Cmd+Q on Terminal or iTerm, quitting VS Code, or a crash) is handled the same way,
without a restart: each record notes the terminal app's pid and start time, and once that app is gone its sessions
are offered as soon as their wrappers have exited (a few seconds): right away when you open the drop-down, within
about 30 s otherwise (with a notification), or at the app's next launch if it wasn't running. Closing a tab or a window
while the terminal app keeps running counts as closing those sessions on purpose: not offered.

- Each ticked session reopens in a new tab running `claude --resume <id>` in its folder, through the monitor
  (the tab runs a one-shot script from `~/.claude-sessions-monitor/run/`, so no shell has to parse the folder name),
  so it can be controlled as before. Terminal.app and iTerm tabs reopen in the same app; sessions from VS Code's
  terminal (or any other) reopen in Terminal.app. Sessions in the VS Code extension panel aren't offered.
- Name and mode come back. A session in bypass mode reopens in **Manual**: bypass is never re-granted on its own.
- Not offered: sessions you ended yourself (Claude exited on its own: `/exit`, Ctrl-C twice, `/logout`), tabs
  closed while their terminal app kept running, tabs closed a couple of minutes or more before the restart (cleaned up while the app or any other session runs), sessions where nothing was sent yet (no conversation to
  resume), and sessions used again afterwards (e.g. a cancelled shutdown). After `/clear` the new conversation is
  the one offered. Sleep/wake isn't a restart.
- Only sessions started through the monitor are covered (`claude` in a terminal, after installing): a session
  started before an update keeps the wrapper it started with, so restart its tab once to cover it.
- What doesn't come back: a tool call that was running, a pending approval, background shells and agents.
  The conversation does, and Claude sees it was interrupted.
- Terminal and iTerm may also reopen their own (empty) windows at login, next to the restored tabs.
- If a folder no longer exists (a deleted worktree), its tab shows the `cd` error. The app never checks your
  project folders itself (no macOS folder-access prompt).

### Controls and their safety checks

| Action | How | Guard |
|---|---|---|
| Approve / pick option | presses the option number (then Enter for menus that only highlight on a digit) | the shim re-checks the *same* prompt is still on screen at that instant; if you already answered in the terminal, nothing is typed |
| Answer a question with your own text | selects "Type something.", types your text, presses Enter | only while that menu is up and that entry is highlighted |
| Cancel | presses Esc | same check |
| Change mode | presses Shift+Tab until the footer shows the target | any key you type in the terminal cancels it; refused while busy if bypass mode is in the session's cycle |
| Rename | types `/rename <name>` | only when the input box is empty and no prompt is up; otherwise the name shows immediately and is applied at the next idle moment |
| Jump | Terminal.app / iTerm: selects the exact tab · VS Code: brings VS Code forward | — |

The shim also protects the terminal: it ignores SIGPIPE (which would otherwise kill it silently, taking the
session with it), and on exit switches off mouse reporting, bracketed paste and the other modes Claude turns on,
so an abrupt end never leaves mouse coordinates typed into your shell.

## Troubleshooting

```bash
csm doctor                    # PATH, real claude, app socket, live sessions and what the monitor sees
csm screen <claude-pid>       # what a wrapped session's screen looks like to the monitor
csm ctl <claude-pid> mode plan | answer 1 | answertext 4 <text> | cancel | rename <name> | raw <keys>
csm restore-command <session-id> <folder> [mode]   # write a restore script, print the line a new tab types
```

**Restore not offered after a restart or a quit terminal?** `csm doctor` shows the open-session records and what would be offered
now, with the reason for anything left out (read-only). Each session's `exits.log` line says whether its record
was kept or removed, and the app logs a `restore:` line with what it offered (at launch, and whenever it finds
sessions of a quit terminal). After a restart the app offers at launch, so keep *Open at login* on (or open it
after logging in).

**A session stopped on its own?** Each wrapped session writes one line to `~/.claude-sessions-monitor/exits.log`
when it ends:

```
2026-12-06 12:01:53  claude=58196  exit 129  ran 42min  cwd=~/src/app  wrapper received SIGHUP (1)
```

It records how Claude ended (exit code or signal), signals the wrapper received, whether the terminal closed,
and the last thing the app did to that session — never screen content. A wrapper that was force-killed can't
write its line; the next session start logs it as `wrapper vanished without cleanup`. The file rotates to
`exits.log.1` past 256 KB, so both together stay under ~512 KB.

**Mouse coordinates typed into the shell** after a session ended: type `reset` and press Enter.

**Cmd+Space opens an old copy**: build copies live in `build/<config>/app.noindex/`, which Spotlight skips;
only `~/Applications/ClaudeSessionsMonitor.app` should show up.

The registry format and on-screen text are undocumented Claude Code internals. After a Claude Code update,
run `csm doctor`: if prompts/modes stop being detected, the app degrades to view-only (it never types blind);
patterns live in `Sources/CSMCore/ScreenAnalysis.swift`, fixtures in `Sources/csm-tests/Fixtures`.

Set `realClaude` in `~/.claude-sessions-monitor/config.json` to pin the real binary path.

## Development

```bash
Scripts/build.sh [release|debug]                  # swiftc build (SwiftPM breaks on CLT-only installs)
build/debug/csm-tests                             # unit tests: emulator + analysis on real captures
python3 -I Scripts/e2e_shim.py [--prompt]         # live test vs real Claude, sandboxed in build/ (CSM_ROOT)
Scripts/capture_tui.py <out> <cwd> [--prompt …]   # capture raw TUI output for new fixtures
swiftc -O Scripts/make-icon.swift -o build/make-icon && build/make-icon   # redraw Resources/AppIcon.icns
```

Layout: `CSMCore` (registry, hooks, sockets, screen emulator + analysis, exit log), `csm` (shim, hook, install,
doctor), `CSMApp` (SwiftUI menu-bar app), `CPTY` (forkpty in C). Design spec: `docs/DESIGN.md`.

Next: see `TODO.md` (live agent view, parked on `feature/live-agent-view`; keyboard navigation).

## License

MIT, see `LICENSE`. Not affiliated with Anthropic; Claude Code is used unmodified.
