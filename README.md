# claude-sessions-monitor

A small always-on-top macOS window + menu-bar icon showing every Claude Code session running on this Mac:
what each one is doing, which one needs your approval, its mode — and letting you approve, change mode,
rename, or jump to its terminal. The terminal keeps working exactly as before; both drive the same live session.

```
┌ Claude Sessions ──────────────────────────────┐
│ 3 sessions   1 needs approval              ⏻  │
│ ● APP-1536 checkout        Manual ▾   ↗       │
│   ⎇ APP-1536-chk  ~/…/webshop-ui        2m    │
│   Do you want to proceed?                     │
│   python3 manage.py migrate                   │
│   [1. Yes] [2. Yes, don't ask again…] [4. No] │
│ ● backend tests            Auto ▾     ↗       │
│   Running pytest -q                     41s   │
│ ● docs                     Plan ▾     ↗       │
│   Done — idle                           12m   │
└───────────────────────────────────────────────┘
```

## Install

```bash
Scripts/install.sh
```

Then **open a new terminal tab** (Terminal.app or VS Code) and use `claude` as usual.
Sessions started before installing are shown *view only* (no approve/mode buttons) until restarted.

Requirements: macOS 14+, Xcode Command Line Tools (no Xcode IDE needed).

## What it touches

| Path | What |
|---|---|
| `~/.claude-sessions-monitor/` | `csm` binary, `claude` (a copy of `csm`, not a symlink — see note below), sockets, hook settings |
| `~/.zshrc` | one marked block putting `~/.claude-sessions-monitor/bin` first in `PATH` |
| `~/Applications/ClaudeSessionsMonitor.app` | the menu-bar app |

**Claude Code is never modified**: not its binary, not `~/.claude/settings.json`. Claude's session registry
(`~/.claude/sessions/*.json`) is only read.

Uninstall: `~/.claude-sessions-monitor/bin/csm uninstall` (removes all three).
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
  (mode footer, permission prompt, input box). Non-interactive uses (`claude -p`, `claude mcp …`, pipes) exec
  the real binary directly.
- **Hooks** — the shim starts Claude with `--settings ~/.claude-sessions-monitor/hook-settings.json`
  (session-only, merged with your settings). The hook is observe-only: no output, exit 0, ~30 ms, and it sends
  only short labels (tool name, file name, first 80 chars of a command) — never file contents or tool output.
- **App** — merges the registry (status, name), hook events (current tool, mode) and shim screen state.

### Controls and their safety checks

| Action | How | Guard |
|---|---|---|
| Approve / pick option | presses the option number | the shim re-checks the *same* prompt is still on screen at that instant; if you already answered in the terminal, nothing is typed |
| Cancel | presses Esc | same check |
| Change mode | presses Shift+Tab until the footer shows the target | any key you type in the terminal cancels it; refused while busy if bypass mode is in the session's cycle |
| Rename | types `/rename <name>` | only when the input box is empty and no prompt is up; otherwise the name shows immediately and is applied at the next idle moment |
| Jump | Terminal.app / iTerm: selects the exact tab · VS Code: brings VS Code forward | — |

Notifications: needs approval, finished, no activity for 10 min. Click → jump.

## Troubleshooting

```bash
csm doctor                    # PATH, real claude, app socket, live sessions and what the monitor sees
csm screen <claude-pid>       # what a wrapped session's screen looks like to the monitor
csm ctl <claude-pid> mode plan | answer 1 | cancel | rename <name>
```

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
```

Layout: `CSMCore` (registry, hooks, sockets, screen emulator + analysis), `csm` (shim, hook, install, doctor),
`CSMApp` (SwiftUI menu-bar app), `CPTY` (forkpty in C).

Roadmap: live terminal mirror in the panel, context % / cost, same-branch conflict warning, interrupt/kill.
