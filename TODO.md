# TODO

## See what an agent is doing (live plain-text view)

Click a session card to expand it into a scrolling plain-text dump of its current terminal
screen (no color, no cursor, read-only — see `docs/DESIGN.md` for the fuller "terminal mirror"
idea this is a cheap first step toward).

**Status**: built, parked. Branch: `feature/live-agent-view` (full implementation, builds, unit
+ live e2e tests pass).

**Known bug**: expanding works; collapsing (clicking the chevron a second time) sometimes doesn't
— the card stays expanded. Not reproduced/diagnosed outside the live app (no way to drive the
GUI from this environment). Likely candidates to check first when picking this back up:
- Whether `SessionStore.toggleExpand` is even being called a second time — the branch adds an
  `NSLog` in `toggleExpand`; reproduce and check `log show --predicate 'process ==
  "ClaudeSessionsMonitor"'` to confirm.
- Whether it's actually the same underlying issue as the "click directly on the window" request
  (2026-11-15) — `main` now has an `acceptsFirstMouse`/`becomesKeyOnlyIfNeeded` fix so every
  button registers on the first click even when the panel isn't key, confirmed working for
  approve/mode/jump. Rebase this branch onto `main` and retest collapse *first*, before digging
  further — it may already be fixed for free.

To resume: `git checkout feature/live-agent-view`, rebase onto latest `main`, retest.

## Keyboard navigation

Right now every action (approve, mode switch, rename, jump) requires a mouse click. Add keyboard
support so the panel is usable without reaching for the mouse:
- Arrow keys (or Tab) to move focus between session cards.
- Enter/Return or number keys `1`–`4` to pick an approval option on the focused/topmost card
  (same idea noted as "optional" in `docs/DESIGN.md`'s approval block spec — guard against a
  stray keypress approving something unintended, e.g. only when the panel is key and a card is
  clearly focused).
- Esc to cancel the focused approval.
- A visible focus ring/highlight on the focused card so it's clear where keyboard input goes.
- Decide whether this requires the panel to become key (conflicts with the "never steals focus"
  design) or can work via a global hotkey while the panel is just frontmost.

## Duplicate "Open at Login" entries

System Settings → General → Login Items lists **ClaudeSessionsMonitor 3 times** (seen
2026-12-24), although only one copy is installed (`~/Applications/ClaudeSessionsMonitor.app`).
`LoginItem` already registers only the installed copy and only when `SMAppService.mainApp.status`
isn't `.enabled`, so the duplicates likely come from reinstalls: `bundle-app.sh` re-signs ad hoc
(`codesign --sign -`) on every build, so each install may look like a new app to Background Task
Management and leave the old entry behind.

To do:
- Confirm the cause: `sfltool dumpbtm` lists every registered item with its path and signature.
- Stop new duplicates on reinstall (e.g. `csm install` unregisters the old copy before replacing
  it, or a stable signing identity instead of ad hoc).
- Clean up existing stale entries without resetting the whole BTM database (`sfltool resetbtm`
  wipes every app's login items).
