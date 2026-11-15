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
  (2026-11-15, see git log on `main`) — a floating `NSPanel` with `.nonactivatingPanel` style may
  need a click-delivery fix (`acceptsFirstMouse`) for *every* button to register reliably on the
  first click, not just this one. If that fix (already on `main`) turns out to also fix collapse,
  rebasing this branch on top of `main` may be all that's needed.

To resume: `git checkout feature/live-agent-view`, rebase onto latest `main`, retest.
