# Claude Sessions Monitor — Visual Design Proposal

Status: proposal (no code changed). Scope: the floating panel (`Sources/CSMApp/Views.swift`), its window chrome (`App.swift`, `FloatingPanel`) and the menu-bar item.

Goal: a developer with 3–8 Claude Code sessions should know, in under a second, **which agent is blocked on them**, which ones are working, and be able to answer without touching a terminal. The visual system is built around that order of importance:

1. `needsApproval`: impossible to miss
2. `working`: alive, but calm
3. `waitingInput`: your turn, not urgent
4. `idle`: steps back

---

## 1. Two directions

### Direction A — "Flight Deck"

A mission-control HUD. The panel is a near-black smoked-glass slab with a faint dot grid, and each session reads like an instrument readout. Telemetry (branch, path, timer, mode) is set in SF Mono small caps. Names stay in SF Pro so the agents still feel like distinct crew members. Each card has a vertical **phase rail** on its left edge, and the rail's shape carries state: a light scanning down it for `working`, solid for `waitingInput`, a hairline for `idle`, dotted for view-only. An approval request takes over its card: amber hazard band, pulsing amber glow, a terminal "well" showing the exact command, and keycap-numbered options. A **phase spectrum bar** under the header shows how the fleet is doing in one glance (amber | cyan | violet | slate segments). The UI is forced dark: the signal colours only glow against black. The colour budget is strict. Phase colours are the only saturated colours on screen, so whatever is amber is what needs you.

```
╭────────────────────────────────────────────────────────────╮
│ ✦ SESSIONS 04       ▲ 1 AWAITING                  —   ⏻    │
│ ▀▀▀▀▀▀▀▀▀▀▀▀▀▀ ▀▀▀▀▀▀▀▀▀▀▀▀▀▀ ▀▀▀▀▀▀▀▀▀▀▀▀▀▀ ┄┄┄┄┄┄┄┄┄┄┄┄┄ │
│                                                            │
│ ┏━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┓ │
│ ┃╱╱ ▲ APPROVAL REQUIRED ╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱╱ 0:42 ╱╱╱┃ │
│ ┃ db-migrations-job                  [ ◉ MANUAL ⌄ ]  [↗] ┃ │
│ ┃ Do you want to proceed?                                ┃ │
│ ┃ ┌ BASH COMMAND ──────────────────────────────────────┐ ┃ │
│ ┃ │ › python3 manage.py migrate                        │ ┃ │
│ ┃ └────────────────────────────────────────────────────┘ ┃ │
│ ┃ ▐ 1  Yes                                             ▌ ┃ │
│ ┃ │ 2  Yes, and don't ask again for: python3 *         │ ┃ │
│ ┃ │ 3  Yes, and switch to auto mode                    │ ┃ │
│ ┃ │ 4  No                                              │ ┃ │
│ ┃                                         esc  Cancel    ┃ │
│ ┃ ⎇ APP-1536-chk · ~/Desktop/studio/webshop-ui   v2.1.4  ┃ │
│ ┗━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━┛ │
│                                                            │
│ ┌────────────────────────────────────────────────────────┐ │
│ ▓ ≋ orders-api                        [ ✎ EDITS ⌄ ]  [↗] │ │
│ ▓ Editing core/models.py                           4m12s │ │
│ ░ ⎇ feat/orders-api · ~/studio/webshop-ui        v2.1.4  │ │
│ └────────────────────────────────────────────────────────┘ │
│ ┌────────────────────────────────────────────────────────┐ │
│ │ ☾ docs-cleanup                       [ ◇ PLAN ⌄ ]  [↗] │ │
│ │ ⎇ main · ~/studio/docs                     IDLE · 1h12 │ │
│ └────────────────────────────────────────────────────────┘ │
│ ┌┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┐ │
│ ┆ ⌨ legacy-tab                          ⊘ MANUAL     [↗] ┆ │
│ ┆ Waiting for your input                             12m ┆ │
│ ┆ ⎇ main · ~/studio/webshop-v1      ◌ VIEW ONLY   v2.0.9 ┆ │
│ └┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┘ │
╰────────────────────────────────────────────────────────────╯
```

Legend: the `▀` spectrum segments are amber / cyan / slate, plus violet dotted for the view-only waiting session. `▓░` is the cyan rail with a light travelling down it. `▐ 1 … ▌` is the primary option, filled amber with black text. Option 4 "No" uses rose text. The idle card is two rows. The view-only card has a dashed border, a dotted rail, a static lock tag and no chevron.

### Direction B — "Aurora Glass"

A visionOS-flavoured, light/dark-adaptive panel. Frosted vibrancy sits over slowly drifting aurora blobs: three large blurred circles in teal, indigo and magenta, at 20% opacity, that drift over a 30 s loop. Cards are rounded glass tiles with gradient hairline borders, and type is SF Pro Rounded. A working session gets a conic gradient border that slowly orbits the card. An approval card floods with a warm amber-to-magenta aurora, grows 1.04× and floats above the others on a coloured shadow. Its options are glass capsules, and the primary capsule glows. Idle cards go almost fully transparent. It feels premium and very "Apple 2026". It is softer than futuristic, and its contrast depends on whatever wallpaper sits behind the panel.

```
╭────────────────────────────────────────────────────────────╮
│ ░░▒▒▓▓ (aurora drift behind frosted glass) ▓▓▒▒░░          │
│   Claude Sessions              4 · ● 1 needs you        ⏻  │
│                                                            │
│  ╭──────────────────────────────────────────────────────╮  │
│  │▒▒▒▒▒▒▒▒▒▒▒ warm aurora fill (amber → magenta) ▒▒▒▒▒▒▒│  │
│  │  ✺  db-migrations-job              Manual ⌄     ↗    │  │
│  │     Do you want to proceed?                    0:42  │  │
│  │     Bash · python3 manage.py migrate                 │  │
│  │   ( 1  Yes                                     ✦ )   │  │
│  │   ( 2  Yes, don't ask again for python3 *        )   │  │
│  │   ( 3  Yes, and switch to auto mode              )   │  │
│  │   ( 4  No                                        )   │  │
│  │                                        Esc Cancel    │  │
│  ╰──────────────────────────────────────────────────────╯  │
│  ╭~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~╮  │
│  │  ◍  orders-api  · Editing core/models.py      4m  ↗  │  │
│  │     feat/orders-api — ~/studio/webshop-ui            │  │
│  ╰~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~╯  │
│  ╭──────────────────────────────────────────────────────╮  │
│  │  ○  docs-cleanup  · Idle                    1h12  ↗  │  │
│  ╰──────────────────────────────────────────────────────╯  │
│  ╭ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─╮  │
│  │  ◌  legacy-tab · Waiting for input  ◌ view   12m  ↗  │  │
│  ╰ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─╯  │
╰────────────────────────────────────────────────────────────╯
```

Legend: `~~~` is the orbiting conic border on the working card.

### Recommendation: **Flight Deck (A)**

| Criterion | Flight Deck | Aurora Glass |
|---|---|---|
| Approval is impossible to miss | Amber is the only warm colour on black, plus a hazard band, glow and glyph | Warm aurora competes with the backdrop blobs |
| Contrast is under our control | Opaque-ish dark slab, so every pair below is AA | Glass over an unknown wallpaper, so contrast varies |
| Density with 8 sessions | Idle cards drop to 2 rows (~46 pt) | Rounded tiles and padding cost ~20% more height |
| Fits a dev tool next to terminals | Strong (mono telemetry, terminal well) | Neutral |
| Render cost | One static grid, one rail animation per working card | Moving blurred blobs and N conic borders animating all the time |
| "Bold / futuristic" | High: reads as a HUD | Medium: reads as premium |

Flight Deck delivers "bold" without sacrificing the first job, which is spotting the blocked agent. Aurora's motion and translucency fight that job.

---

## 2. Flight Deck — specification

### 2.1 Theme decision: forced dark

The panel floats over any wallpaper and next to terminals, which are mostly dark. A forced dark slab:
- keeps every contrast ratio fixed regardless of the wallpaper or system appearance;
- is the only background where the glow and the phase colours read as signals rather than decoration;
- avoids a second token set that would dilute the identity.

Set `panel.appearance = NSAppearance(named: .darkAqua)` so tooltips, menus and popovers match. The **menu-bar item stays system-adaptive** (see 2.9).

Accessibility variants (same layout, different tokens):
- **Increase Contrast** (`colorSchemeContrast == .increased`): borders get stronger, glow is off, and secondary text gets brighter.
- **Reduce Transparency** (`accessibilityReduceTransparency`): the window background becomes opaque `bg.window`.
- **Reduce Motion**: see 2.6.

### 2.2 Colour tokens

Contrast ratios are computed against `bg.card` (#0E131B) unless noted.

**Surfaces**

| Token | Hex | Use |
|---|---|---|
| `bg.window` | `#07090D` @ 82% over `.hudWindow` vibrancy (100% with Reduce Transparency) | Panel slab |
| `bg.grid` | `#FFFFFF` @ 4% | 1 pt dots, 12 pt pitch, static |
| `bg.card` | `#0E131B` | Session card |
| `bg.cardHover` | `#141B26` | Card hover |
| `bg.cardViewOnly` | `#0E131B` @ 55% | View-only cards look recessed |
| `bg.well` | `#05070A` | Command well, rename field |
| `line.hairline` | `#FFFFFF` @ 8% | Card border, dividers |
| `line.strong` | `#FFFFFF` @ 14% | Hover border, ghost option border, dashed view-only border |
| `line.hairline.hc` | `#FFFFFF` @ 30% | Increase Contrast |

**Text**

| Token | Hex | Contrast | Use |
|---|---|---|---|
| `text.primary` | `#E8EEF6` | 15.9:1 | Names, activity, option labels |
| `text.secondary` | `#8B98A9` | 6.3:1 | Meta (branch, path), elapsed |
| `text.tertiary` | `#708095` | 4.6:1 | Version, context labels, view-only tag |
| `text.secondary.hc` | `#B4C0CF` | 10.2:1 | Increase Contrast |
| `text.onAccent` | `#0B0D10` | 10.9:1 on amber | Text on the filled amber option |

**Phases.** Each phase also has a glyph and a rail shape, so status never relies on colour alone.

| Phase | Token | Hex | Contrast | Glyph | Rail |
|---|---|---|---|---|---|
| needsApproval | `phase.approval` | `#FFB020` (Signal Amber) | 10.2:1 | `exclamationmark.triangle.fill` | 3 pt solid + card border + glow |
| working | `phase.working` | `#22D3EE` (Ion Cyan) | 10.3:1 | `waveform` | 3 pt with a light travelling down it |
| waitingInput | `phase.waiting` | `#A78BFA` (Volt Violet) | 6.8:1 | `keyboard` | 3 pt solid |
| idle | `phase.idle` | `#64748B` (Slate) | 3.9:1 (non-text only) | `moon.zzz.fill` | 1 pt hairline |
| idle after "Done" | `phase.done` | `#34D399` (Mint) | 9.7:1 | `checkmark.circle.fill` | 1 pt hairline, mint |

Tints derived from the phase colours:
- `phase.approval.band` = amber @ 10% (band fill);
- `phase.approval.stripe` = amber @ 18% (hazard stripes);
- `phase.approval.glow` = amber, opacity 0.30 to 0.65 (shadow);
- `phase.working.glow` = cyan @ 60% (rail shadow, radius 4).

**Semantic**

| Token | Hex | Contrast | Use |
|---|---|---|---|
| `danger` | `#FF5C7A` (Rose) | 6.3:1 | "No" option text, Bypass mode, error text |
| `danger.bg` | rose @ 12% | — | Error strip, Bypass chip fill |
| `brand` | `#D97757` (Claude clay) | 5.0:1 | Header `sparkle` glyph only. Never used as a status colour. |

**Permission modes.** Colour is reserved for the phases, so mode chips are monochrome except the two modes that remove safety checks.

| Mode | Chip label | Menu label | Glyph | Tint |
|---|---|---|---|---|
| manual | `MANUAL` | Manual | `hand.raised.fill` | `text.secondary` |
| acceptEdits | `EDITS` | Accept edits | `pencil.line` | `text.secondary` |
| plan | `PLAN` | Plan | `map` | `text.secondary` |
| dontAsk | `DON'T ASK` | Don't ask | `bell.slash.fill` | `text.secondary` |
| auto | `AUTO` | Auto | `bolt.fill` | `#BEF264` (Lime, 14.3:1), glyph + label |
| bypassPermissions | `BYPASS` | Bypass (dangerous) | `exclamationmark.octagon.fill` | `danger` text on `danger.bg` fill, 1 pt rose border |

### 2.3 Typography

System fonts only. Mono is `.system(size:weight:design: .monospaced)` (SF Mono). Names and options use SF Pro.

| Token | Font | Size | Weight | Tracking | Case | Use |
|---|---|---|---|---|---|---|
| `type.header.label` | SF Mono | 11 | semibold | +1.2 | CAPS | `SESSIONS` |
| `type.header.count` | SF Mono | 15 | bold | 0 | — | `04` (zero-padded, `.monospacedDigit()`) |
| `type.name` | SF Pro | 13 | semibold | −0.1 | as typed | Session name |
| `type.activity` | SF Mono | 12 | regular | 0 | — | "Editing core/models.py" |
| `type.meta` | SF Mono | 11 | regular | 0 | — | Branch · path |
| `type.tag` | SF Mono | 10 | bold | +0.8 | CAPS | Mode chip, `IDLE`, `VIEW ONLY`, band label, context label |
| `type.elapsed` | SF Mono | 11 | medium | 0 | — | Timer, `.monospacedDigit()` |
| `type.version` | SF Mono | 10 | regular | 0 | — | `v2.1.4` |
| `type.approval.title` | SF Pro | 13 | semibold | 0 | — | "Do you want to proceed?" |
| `type.command` | SF Mono | 12 | medium | 0 | — | Command in the well |
| `type.option` | SF Pro | 12 | medium | 0 | — | Option labels |
| `type.keycap` | SF Mono | 10 | bold | 0 | — | `1` `2` `esc` |
| `type.empty.title` | SF Mono | 11 | semibold | +1.5 | CAPS | `NO ACTIVE SESSIONS` |
| `type.empty.body` | SF Pro | 12 | regular | 0 | — | Hint text |
| `type.error` | SF Mono | 11 | regular | 0 | — | Error strip |

Minimum size is 10 pt, and only for tracked caps tags. All other text is 11–13 pt.

### 2.4 Spacing, radius, borders, glow

- **Spacing scale**: 2 · 4 · 6 · 8 · 10 · 12 · 16 pt.
- **Window**: content inset 8 pt; header 32 pt tall plus a 3 pt spectrum bar with 6 pt below it.
- **Card**: padding 10 pt horizontal (14 pt leading, to leave room for the rail) and 8 pt vertical; row spacing 3 pt; 6 pt gap between cards.
- **Approval block**: 6 pt between its sub-blocks; option rows 26 pt tall with 4 pt between rows.
- **Hit targets**: icon buttons get a 24×24 pt hit area (glyph 12 pt); option rows span the full width at 26 pt (meets WCAG 2.2 target size).

**Radius**

| Element | Radius |
|---|---|
| Card | 8, `.continuous` |
| Command well | 5 |
| Option row | 5 |
| Keycap | 3 |
| Chip, badge | capsule |
| Window | system (titled window, ~10) |

**Borders**

| Element | Border |
|---|---|
| Card | 1 pt `line.hairline` |
| Card on hover | `line.strong` |
| Approval card | 1.5 pt `phase.approval` |
| View-only card | 1 pt `line.strong`, dash `[4, 3]` |

**Glow**
- **Approval card**: `.shadow(color: amber.opacity(g), radius: 12)` with `g` pulsing between 0.30 and 0.65.
- **Working rail**: `.shadow(color: cyan.opacity(0.6), radius: 4)`.
- **Header approval dot**: shadow radius 3.
- **Increase Contrast**: all glows off.

**Hazard band**: 18 pt tall across the top of the approval card, `phase.approval.band` fill with 45° stripes (`phase.approval.stripe`, 3 pt stripe, 6 pt pitch). The label sits on a solid `bg.card` capsule so the text never sits on stripes.

### 2.5 Iconography (SF Symbols, macOS 14)

| Element | Symbol | Size / weight |
|---|---|---|
| Header brand | `sparkle` | 12 / semibold, `brand` |
| Approval badge | `exclamationmark.triangle.fill` | 10 / bold |
| Hide panel | `minus` | 12 / medium |
| Quit | `power` | 12 / medium |
| Jump to terminal | `arrow.up.forward.app` | 12 / medium |
| Branch | `arrow.triangle.branch` | 10 / regular |
| Mode menu chevron | `chevron.down` | 8 / bold |
| View-only tag | `eye` | 10 / regular |
| View-only lock (on the mode tag) | `lock.fill` | 8 / bold |
| Command well prompt | `chevron.right` | 10 / bold, amber |
| Cancel | `escape` | 10 / medium |
| Error | `exclamationmark.octagon.fill` | 10 / bold |
| Empty state | `dot.radiowaves.left.and.right` | 22 / light (static fallback for the radar) |
| Phase and mode glyphs | see 2.2 | 11 / semibold |

Activity verbs can carry a leading glyph inside the activity line, at 10 pt in `text.secondary`:

| Activity | Symbol |
|---|---|
| Editing | `pencil` |
| Reading | `doc.text` |
| Running | `terminal` |
| Searching | `magnifyingglass` |
| Searching web, Fetching | `globe` |
| Agent | `person.2` |
| Thinking… | `sparkles` |

### 2.6 Motion

| What | Animation | Duration / curve | Reduce Motion |
|---|---|---|---|
| Approval glow | Opacity of the glow shadow 0.30 ↔ 0.65 | 1.6 s easeInOut, autoreverse, forever | Static 0.55 |
| Approval glyph | `.symbolEffect(.pulse)` | System | Off |
| Approval arrival | Border brightness flash and scale 0.98 → 1.0 | `.spring(response: 0.35, dampingFraction: 0.7)` | Opacity fade 150 ms |
| Working rail | Light gradient (cyan, 24 pt long) travelling top → bottom | 1.4 s linear, forever | Static solid rail |
| Working glyph | `waveform` with `.symbolEffect(.variableColor.iterative)` | System | Off (`isActive: false`) |
| Header approval dot | Scale 1 ↔ 1.35 and opacity | 1.2 s easeInOut, forever | Static |
| Spectrum bar | Segment widths animate on count change | 300 ms easeInOut | Instant |
| List reorder (phase change moves a card) | `.spring(response: 0.35, dampingFraction: 0.85)`; insert `.move(edge: .top) + .opacity` | — | Opacity only, 150 ms |
| Phase colour change | Crossfade of rail, glyph and border colours | 250 ms easeInOut | 150 ms |
| Approval block expand/collapse | `.opacity + .move(edge: .top)` | 220 ms easeOut | Opacity only |
| Hover (card, option) | Border and background change | 120 ms easeOut | Same (not motion) |
| Option press | Scale 0.97 | 80 ms | Off |
| Empty-state radar | Angular sweep rotating 360° | 4 s linear, forever | Static |

Repeating animations only run while their view is on screen: they start in `onAppear`, and lazy cells drop them when scrolled off. Nothing repeats in the idle and view-only states, so 8 idle sessions cost nothing.

### 2.7 Window chrome

Use a titled window with a transparent, hidden title bar. You keep native resize, rounded corners and shadow without the fragility of a borderless window.

- `styleMask: [.titled, .fullSizeContentView, .resizable, .nonactivatingPanel]`. Drop `.utilityWindow` because its title-bar height differs. Drop `.closable` because the header has its own hide button.
- `titlebarAppearsTransparent = true`, `titleVisibility = .hidden`, all three `standardWindowButton`s hidden.
- `isMovableByWindowBackground = true`. The header (the top 32 pt) is the intended drag area and has no controls apart from its two trailing buttons.
- `backgroundColor = .clear`, `isOpaque = false`, `hasShadow = true`, `appearance = .darkAqua`.
- Content root is an `NSVisualEffectView` (`material: .hudWindow`, `blendingMode: .behindWindow`, `state: .active`) with SwiftUI on top: a `bg.window` overlay at 82% and the static dot grid.
- Size: min 340×120, ideal 380×320. Keep the existing frame autosave name.
- `minus` button calls `panel.orderOut(nil)`, same as clicking the menu-bar item. `power` quits.

### 2.8 Components

#### Header (32 pt plus spectrum bar)
```
[sparkle] SESSIONS 04   [▲ 1 AWAITING]                [—] [⏻]
▀▀▀▀▀▀▀▀▀▀▀▀▀ ▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀ ▀▀▀▀▀▀▀▀▀▀▀▀ ▀▀▀▀▀▀▀▀▀▀▀▀▀▀
```
- **Count**: `type.header.label` followed by `type.header.count`. Zero-pad to 2 digits; the zero renders in `text.tertiary` and the real digits in `text.primary`.
- **Approval badge**: shown only when the approval count is above 0. Capsule filled with amber @ 16%, 1 pt amber border, pulsing amber dot, label `1 AWAITING` in `type.tag` amber. Clicking it scrolls to the first approval card (`ScrollViewReader`).
- **Spectrum bar**: 3 pt tall, full width, one capsule per session ordered by phase, 2 pt gaps, each in its phase colour. View-only segments are drawn dotted. The working segment carries the same travelling light as the rail. It is decorative for VoiceOver because the header label already carries the counts.

#### Session card

Rows, all within a 14 pt leading inset:
1. **Name row**: phase glyph (11 pt, phase colour) · name (`type.name`, single line, truncate tail) · spacer · mode chip · jump button.
2. **Activity row**: optional activity glyph · activity text (`type.activity`, `text.primary`, single line, truncate middle) · spacer · elapsed (`type.elapsed`, `text.secondary`).
3. **Meta row**: `arrow.triangle.branch` + branch · `·` · short path (`type.meta`, `text.secondary`, truncate head) · spacer · optional `VIEW ONLY` tag · version (`type.version`, `text.tertiary`).

Behaviour by phase:

| Phase | Rows | Rail | Border | Extras |
|---|---|---|---|---|
| needsApproval, controllable | Band + name + approval block + meta | Amber 3 pt | 1.5 pt amber + glow | Elapsed moves into the band. It is `text.primary` for the first 60 s, then amber bold after that. |
| needsApproval, view-only | Band + name + "Answer in the terminal" + meta | Amber 3 pt, dotted | 1.5 pt amber, dashed + glow | Primary action is an amber-outlined `JUMP TO TERMINAL ↗` button (26 pt) |
| working | 3 rows | Cyan with travelling light | Hairline | — |
| waitingInput | 3 rows. Activity reads "Waiting for your input" or the `waitingFor` text. | Violet 3 pt | Hairline | — |
| idle | **2 rows**: name, then meta with `IDLE · 1h12` (or `DONE · 3m` in mint) replacing the version | Slate 1 pt | Hairline | Name in `text.secondary` |

Measured heights: idle ≈ 46 pt, working ≈ 64 pt, controllable approval with 4 options ≈ 230 pt. Eight sessions with one approval come to roughly 600 pt, so the list scrolls. The approval card is always first (existing phase sort) and is never clipped at the top.

**Rename**: double-click the name to swap it for a `TextField` with `.textFieldStyle(.plain)`, `type.name`, `bg.well` fill and a 1 pt cyan border at radius 4. Return commits, Esc cancels. This keeps the existing behaviour.

**Hover**: `bg.cardHover` and `line.strong`. The jump button goes from 50% to 100% opacity, so at rest the card shows less chrome.

#### Approval block (inside the card, below the name row)
```
Do you want to proceed?                          ← type.approval.title, text.primary
┌ BASH COMMAND ─────────────────────────────┐    ← context[0] as type.tag, text.tertiary
│ › python3 manage.py migrate               │    ← context[1…], type.command, bg.well,
└───────────────────────────────────────────┘      1 pt amber @ 25%, radius 5, max 3 lines
▐ 1  Yes                                     ▌   ← primary option
│ 2  Yes, and don't ask again for: python3 * │   ← ghost option
│ 4  No                                      │   ← text in danger colour
                                    esc  Cancel  ← borderless, text.secondary
```

**Context lines.** Show up to 3. A line that is a short label (ends with "command", "edit", "file" or similar, or is under 24 characters with no spaces in the path) renders as the well's caption. The remaining lines go inside the well. If there is no caption, draw the well without one.

**Option row** (26 pt, full width, radius 5):
- keycap: 16×16, `bg.well`, 1 pt `line.strong`, number in `type.keycap`;
- 8 pt gap;
- label in `type.option`, single line, truncate tail, full text in `.help`.

**Option states**

| State | Style |
|---|---|
| Option 1 (primary) | Fill `phase.approval`, text and keycap number `text.onAccent`, keycap fill black @ 15% |
| Other options | Transparent fill, 1 pt `line.strong` border, text `text.primary` |
| Hover (non-primary) | Fill white @ 6%, border amber @ 40% |
| Option whose label starts with "No" | Text `danger`; hover border is `danger` @ 40% |
| Selected (`menu.selected`, the terminal's highlighted row) | 2 pt amber leading tick and a `chevron.right` glyph in place of the 8 pt gap |
| Disabled while an answer is in flight | 50% opacity |

**Cancel**: `escape` glyph plus "Cancel", right-aligned, 22 pt tall.

**Optional, recommended**: keys `1`–`4` and `esc` trigger the **topmost** approval card's options when the panel is key, through `.keyboardShortcut(KeyEquivalent("1"), modifiers: [])` attached only to that card. Each keycap then doubles as the shortcut hint.

#### Mode chip and menu

- **Chip**: capsule 18 pt tall, horizontal padding 7, 1 pt `line.strong` border, transparent fill. Contents: mode glyph (10 pt) · label (`type.tag`) · `chevron.down` (8 pt). Text colour and glyph tint come from the table in 2.2. Hover fills it white @ 6%. Help text: "Change mode (same as Shift+Tab)".
- **Menu**: a `.popover(arrowEdge: .bottom)` anchored to the chip, 220 pt wide, `bg.card`, so it can be styled. Native `Menu` labels ignore most styling on macOS. Each row is 28 pt: glyph · label (`type.option`) · one-line description below it (`type.meta`, `text.tertiary`) · `checkmark` on the current mode.

| Mode | Description |
|---|---|
| Manual | Ask before each action |
| Accept edits | Auto-accept file edits |
| Plan | Read-only planning |
| Auto | Approve actions automatically |
| Bypass | Skip all permission checks (rose; listed only when it is in `seenModes`, as today) |

A footer in `text.tertiary` reads "⇧⇥ cycles modes in the terminal".
- **Fallback**: if the popover is unreliable in the non-activating panel, use native `Menu` with `.menuStyle(.borderlessButton)` and `.menuIndicator(.hidden)`, keep the custom chip label, and use `Label(title, systemImage:)` items.

#### View-only treatment (`!session.wrapped`)

Subtle but unambiguous, and never colour alone:
- dashed 1 pt `line.strong` border, `bg.cardViewOnly` fill;
- dotted phase rail (dash `[2, 3]`) in the phase colour, so the phase stays readable;
- mode chip becomes a static tag: `lock.fill` · mode label, `text.tertiary`, no border, no chevron;
- `VIEW ONLY` tag with `eye`, `type.tag`, `text.tertiary`, in the meta row;
- the jump button stays fully enabled (it works for every session);
- `.help` on the card, tag and lock reuses the existing `viewOnlyHelp` copy unchanged;
- view-only cards take part in hover so the tooltip is discoverable.

#### Empty state
```
            ·  ·  (  ◜ sweep )  ·  ·          ← 64 pt radar: 3 concentric circles, line.hairline,
                                                cyan AngularGradient sweep @ 35%
             NO ACTIVE SESSIONS                ← type.empty.title, text.secondary
   Start `claude` in a terminal to see it here ← type.empty.body, text.tertiary; `claude` in mono
```
Centred in the scroll area. The spectrum bar shows a single empty hairline. With Reduce Motion the sweep stays still at 45°.

#### Error text
A strip under the last row of the card: radius 4, `danger.bg`, padding 6/3. Contents: `exclamationmark.octagon.fill` (10 pt) and the message in `type.error` `danger`, up to 2 lines. It enters with an opacity fade. Suggested: clear it automatically after 6 s or on the next successful action. Today it persists until the next action.

### 2.9 Menu-bar item

The app's only presence by default: one status item, never more (several icons would clutter the
bar and get hidden by the notch). `MenuBarLook` (CSMCore) picks the look; needs-you wins over working.

| Look | Image (template unless tinted) | Title |
|---|---|---|
| All quiet (no session working or waiting on you) | `sparkle` | none |
| Working (working or waiting for input) | `waveform`, tinted cyan | ` 2` (count), cyan, semibold |
| Needs you | `exclamationmark.triangle.fill`, tinted amber | ` 1` (count), amber, semibold |

- **Title font**: `NSFont.monospacedDigitSystemFont(ofSize: 12, weight:)`, medium when quiet, semibold otherwise.
- **Tints adapt to the menu bar** (dynamic `NSColor(name:dynamicProvider:)` keyed on `appearance.bestMatch(from: [.darkAqua, .aqua])`): amber `#FFB020` dark / `#C77700` light, cyan `#22D3EE` dark / `#0E7490` light.
- **Blink only for needs-you**: `alphaValue` 1 ↔ 0.45 every 0.7 s; steady with Reduce Motion.
- **Left click → drop-down list** (2.10). **Right click** → open/hide the full window, keep it on top, open at login, quit.

### 2.10 Drop-down list (`CompactListView`)

An `NSPopover` under the icon, 380 pt wide, as tall as its content up to 560 pt then scrolls. Same tokens as the panel.

- **Header**: ✦ SESSIONS count + tally (⚠ amber, ≋ cyan, ☾ slate; zero counts hidden) + spectrum bar.
- **Needs you**: an amber-bordered block with glow: one line (glyph, name, "needs you", mode, `0:42` clock, jump) and the same `ApprovalBlock` as the card.
- **Lines** (28 pt): chevron, phase glyph, name (semibold, truncated, full name on hover), activity (mono 11, middle-truncated; violet when waiting for input), mode tag, elapsed (cyan when working, mint when done), jump.
- **Working, then a hairline, then idle/done**; past 5 idle lines the rest fold into "▸ N more idle".
- **Click a line** to open it under itself (one at a time): branch · folder, mode chip, Rename, view-only tag.
- **Restore banner** (only after a restart or a quit terminal app, also at the top of the full window): card fill, 1 pt cyan border at 50 %, radius 8. One 22 pt line: cyan ↺, "N sessions left open" (12 semibold), a filled cyan "Restore…" pill, ✕ (dismiss). "Restore…" opens a checklist: one 22 pt row per session (cyan checkbox, ticked by default; name; folder mono 10 tertiary, head-truncated; mode tag, amber "OPENS IN MANUAL" for bypass; last used), a spinner while it reopens, an `ErrorStrip` if it didn't. Footer: "Opens in new terminal tabs", "Not now" (outlined pill), "Restore N" (filled, follows the ticks).
- **Footer**: "Open the full window" · hairline · `power` quit button (same `HeaderButton` as the panel header; ⌘Q while the drop-down is open).
- Closes 0.6 s after an answer once nothing needs the user, on jump, and on click outside; focus returns to the previous app.

---

## 3. Implementation notes (SwiftUI, macOS 14, no packages)

**Tokens**
- Add a `Theme.swift` with `extension Color { init(hex: UInt32, opacity: Double = 1) }`, built with `Color(.sRGB, red:green:blue:opacity:)`, and an `enum Theme` holding static tokens.
- Add `struct PhaseStyle { color, glyph, rail: RailKind, borderWidth }`, built from `(SessionPhase, isDone: Bool, wrapped: Bool)`. Use `enum RailKind { case scan, solid, hairline }` and apply the view-only dotting as a separate modifier. One switch, used by the card, the spectrum bar and the menu-bar logic.
- Fonts: `Font.system(size: 11, weight: .semibold, design: .monospaced)` plus `.tracking(1.2)` and `.textCase(.uppercase)`. For timers use `.monospacedDigit()`.

**Window and background**
- Wrap `NSVisualEffectView` in an `NSViewRepresentable`. SwiftUI's `.background(.ultraThinMaterial)` only blurs content inside the window, not what is behind it.
- Draw the dot grid with `Canvas { ctx, size in … }` behind the `ScrollView`. It is static, so it renders once.
- Apply `.preferredColorScheme(.dark)` on the root and set `panel.appearance` in `App.swift`.

**Card**
- Shape: `RoundedRectangle(cornerRadius: 8, style: .continuous)` for `.fill`, then `.strokeBorder(…, style: StrokeStyle(lineWidth: 1, dash: wrapped ? [4, 3] : []))`.
- Rail: in `.overlay(alignment: .leading)`, a 3 pt wide `Rectangle`, clipped by `.clipShape(cardShape)` so it follows the corner radius.
- Scanning light on the rail: the overlay is a `LinearGradient([.clear, cyan, .clear])`, 24 pt tall, offset by `y = phase * height`. Drive `phase` from `@State` with `withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false))` in `onAppear`, guarded by `@Environment(\.accessibilityReduceMotion)`. Mask it with the rail rectangle.
- Hazard band: `Canvas` that fills rotated parallelograms (3 pt stripe, 6 pt pitch) clipped to the band rectangle, then `.drawingGroup()`.
- Approval glow: `.shadow(color: Theme.amber.opacity(glow), radius: 12)`. Drive `glow` with `.phaseAnimator([0.30, 0.65]) { view, g in … } animation: { _ in .easeInOut(duration: 1.6) }`. When reduce motion is on, apply a static `.shadow(… 0.55 …)` instead (branch at the call site; do not run the animator).
- Symbol effects: `.symbolEffect(.variableColor.iterative, isActive: !reduceMotion)` on `waveform`, and `.symbolEffect(.pulse, isActive: !reduceMotion)` on the approval triangle.

**List and option rows**
- List animation: `.animation(.spring(response: 0.35, dampingFraction: 0.85), value: store.sessions.map(\.id))` on the `LazyVStack`. Each card gets `.transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))`.
- Option rows: a custom `ButtonStyle` (`OptionButtonStyle(kind: .primary | .ghost | .destructive, isSelected:)`) that reads `configuration.isPressed` for the 0.97 scale. Hover comes from `.onHover` state on the row. This replaces `.bordered` and `.controlSize(.small)`.
- Mode popover: `@State var showModes = false`; `Button { showModes.toggle() } label: { ModeChip(...) }.buttonStyle(.plain).popover(isPresented: $showModes, arrowEdge: .bottom) { ModeList(...) }`. Verify that the popover takes clicks while the panel is non-activating. `FloatingPanel.canBecomeKey` already returns true, so it should. If it does not, fall back to `Menu`.

**Accessibility**
- Each card: `.accessibilityElement(children: .contain)` and `.accessibilityLabel("\(name), \(phaseWord), \(elapsed)")`, where the phase word is spelled out ("needs approval", "working", and so on). Glyphs get `.accessibilityHidden(true)` because the label already says it.
- Options: `.accessibilityLabel("Option \(n): \(label)")`.
- View-only: add `.accessibilityHint(viewOnlyHelp)`.
- When a new approval arrives: `NSAccessibility.post(element: NSApp.mainWindow as Any, notification: .announcementRequested, userInfo: [.announcement: "\(name) needs approval", .priority: NSAccessibilityPriorityLevel.high.rawValue])`.
- Read `@Environment(\.colorSchemeContrast)` and `@Environment(\.accessibilityReduceTransparency)` once at the root. Pass a resolved `Theme` through `.environment` so components never branch on their own.

**Performance**
- Keep `ElapsedText`'s `TimelineView(.periodic(by: 1))` as is.
- Do not add per-card `TimelineView(.animation)`. The repeating animations above are implicit animations or `phaseAnimator`, which SwiftUI interpolates without rebuilding the card body.

**Suggested file split** (inside `Sources/CSMApp`, so `build.sh` picks it up unchanged):
- `Theme.swift`: tokens and `PhaseStyle`;
- `Views.swift`: panel, header, card;
- `ApprovalViews.swift`: band, well, option rows;
- `ModeViews.swift`: chip and popover;
- `Chrome.swift`: visual effect view, grid, radar.
