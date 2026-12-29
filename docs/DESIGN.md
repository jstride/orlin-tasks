# orlin design system

> v1 · dark-first · Material 3 · seed `#3D5A47`

orlin is a privacy-first, open-standards task app built on CalDAV and ICS. The
design system uses **Material 3** as its foundation: one seed colour, the full
scheme generated from it, and deliberate restraint throughout. Everything should
feel considered, not cluttered.

**Source of truth.** This document is canonical. It is implemented by
[`lib/app/theme/app_theme.dart`](../lib/app/theme/app_theme.dart) and rendered
visually in [`design_system/design-system.html`](./design_system/design-system.html).
If code and doc disagree, fix the code to match the doc.

> **Material 3 first.** Where this doc is silent, follow M3 defaults — do not
> invent. The dark colour roles below intentionally match what
> `ColorScheme.fromSeed(seed, Brightness.dark)` generates (primary at tone 80,
> primaryContainer at tone 30, etc.); we pin them only so the values are
> reviewable, not to override M3's logic.

---

## principles

- **Minimal** — no unnecessary decoration, copy, or chrome.
- **Fast** — UI responds immediately. Never make the user wait without feedback.
- **Clean** — clear visual hierarchy. One thing at a time.
- **Calm** — low stimulation. Nothing flashes, pulses, or demands attention.
- **Trustworthy** — the app does what it says. Your data stays on your server.
- **Functional** — usability over aesthetics. If it looks good but is hard to
  use, change it.

Version 1 prioritises consistency over platform-specific UI. iOS/macOS
refinements may come later. Avoid decorative choices and unnecessary animation.

---

## colour

### seed & generation

| name | hex | use |
|------|-----|-----|
| Mirkwood | `#3D5A47` | M3 seed — never used raw in UI |

```dart
// Both brightnesses derive from the one seed.
final dark  = ColorScheme.fromSeed(seedColor: Color(0xFF3D5A47), brightness: Brightness.dark);
final light = ColorScheme.fromSeed(seedColor: Color(0xFF3D5A47), brightness: Brightness.light);
```

In M3 dark schemes the tonal mapping is fixed: `primary` = tone **80** (a light,
desaturated tint), `onPrimary` = tone 20, `primaryContainer` = tone 30,
`onPrimaryContainer` = tone 90. The curated values below follow that mapping — a
dark-mode `primary` is **light**, never the mid-saturated `#7eb894` used in the
v0 draft.

### dark scheme — semantic roles

| role | hex | use |
|------|-----|-----|
| `primary` | `#9FD3AD` | FAB, filled buttons, active accents, focus |
| `onPrimary` | `#07391E` | label/icon on primary |
| `primaryContainer` | `#245132` | brand mark, "Work" list tile |
| `onPrimaryContainer` | `#BBF0C8` | icon/text on primaryContainer |
| `secondary` | `#B8CCBC` | low-emphasis accents |
| `onSecondary` | `#243528` | text on secondary |
| `secondaryContainer` | `#38493D` | **selected** chip / nav indicator, neutral list tile |
| `onSecondaryContainer` | `#D4E8D8` | text/icon on selected |
| `tertiary` | `#A6CFD6` | account / "Personal" accent (teal) |
| `onTertiary` | `#073640` | text on tertiary |
| `tertiaryContainer` | `#1E4D54` | account icon tile (teal) |
| `onTertiaryContainer` | `#BCEBF2` | icon/text on teal |
| `error` | `#FFB4AB` | overdue tasks, destructive actions, high priority |
| `onError` | `#690005` | text on error |
| `errorContainer` | `#93000A` | error surface, **high-priority icon tile** |
| `onErrorContainer` | `#FFDAD6` | text on error surface |
| `surface` | `#0F1512` | screen background |
| `onSurface` | `#EDEFEA` | primary text |
| `onSurfaceVariant` | `#9DA59C` | metadata, captions, secondary text |
| `outline` | `#8A938A` | chip/button borders, switch off-track border |
| `outlineVariant` | `#404942` | dividers, hairlines |

> The v7.4-and-earlier values (`outline` `#404942`, `outlineVariant` `#2A322C`)
> were one tone step too dark: M3 dark maps `outline` to neutral-variant tone
> **60** and `outlineVariant` to tone **30**, which for this seed resolve to
> `#8A938A` / `#404942`. Corrected in v7.5 to match true `fromSeed` output.

`inversePrimary` `#3A6B4C` · `surfaceTint` `#9FD3AD` · `shadow`/`scrim` `#000000`.

> **Note:** Flutter ≥ 3.22 (per the M3 2024 update) no longer applies elevation
> tinting — `surfaceTint` is pinned only for scheme completeness. Elevation is
> expressed solely via the surface-container tiers below.

> **Semantic colours map to standard M3 roles** — overdue → `error`, account →
> `tertiary`, selected state → `secondaryContainer`, completed → `primary`. The
> **one** exception is **`warning`** (amber). A single-seed green
> scheme generates no amber, so it lives in a small `ThemeExtension` (below). It
> is the only sanctioned colour outside `ColorScheme` — do not add others.

### warning — semantic extension (amber)

`warning` is orlin’s role for non-blocking caution. Use it for **medium task
priority**, queued changes, offline status and saved conflicts awaiting review.
It is defined once in an
`OrlinColors extends ThemeExtension<OrlinColors>` and follows the same tonal
mapping as `error` (accent tone 80, container tone 30), so it reads as a sibling
of the error role, not a decorative accent.

| role | hex (dark) | use |
|------|------------|-----|
| `warning` | `#E7C77B` | medium-priority flag/accent, non-blocking caution |
| `onWarning` | `#3E2E00` | text/icon on warning |
| `warningContainer` | `#4A3F22` | medium-priority icon tile |
| `onWarningContainer` | `#F6DFA4` | text/icon on warningContainer |

Light-mode values are **not** hand-pinned — generate them with
`ColorScheme.fromSeed(seedColor: <the dark `warning`>, brightness: light)` and take
`primary` / `onPrimary` / `primaryContainer` / `onPrimaryContainer` (that is what
the `ThemeExtension` does; the `on*Container` role lands at tone 30, not 10), and
verify WCAG AA the same way as the seed scheme. Never use `warning`
for success, branding, or purely decorative emphasis.

### surface containers (elevation tiers)

In M3 dark mode, elevation is expressed through colour tint — **not** drop
shadows.

| token | hex | use |
|-------|-----|-----|
| `surfaceDim` | `#0A0F0C` | desktop window chrome |
| `surface` | `#0F1512` | screen background |
| `surfaceContainerLowest` | `#080C09` | reserved — recessed fills (rarely used) |
| `surfaceContainerLow` | `#171D19` | bottom sheets, grouped rows |
| `surfaceContainer` | `#1B211D` | compact nav bar, cards, list tiles (at rest), menus |
| `surfaceContainerHigh` | `#262C27` | dialogs, item hover/press |
| `surfaceContainerHighest` | `#313731` | filled text fields, highest-emphasis fills |

Use these in order. Never invent a new surface level.

### light mode

Light mode is a v1 requirement, equal to dark. It is generated from the same
seed via `fromSeed(light)` — **do not hand-pin light values**. Primary resolves
to roughly green tone 40; surface becomes near-white. Verify `onSurface` /
`onSurfaceVariant`, the `error` red, and the `warning` amber pass WCAG AA before
shipping.

### system theme

Respect the system setting by default (`ThemeMode.system`); allow manual
override in Settings via a 3-way control (System / Light / Dark).

---

## typography

M3 gives every role one of two typeface references: **brand** (display, headline,
titleLarge — weight 400) and **plain** (titleMedium, titleSmall, body, label —
weight 500 / 400 / 500). Both default to Roboto in stock M3; orlin sets brand =
**Roboto Flex** and keeps plain = **Roboto**. Roboto Flex is therefore only needed at
weight 400 (the bundled static Regular covers it) and the 500-weight roles use the
bundled Roboto Medium, so the app never asks for a Flex weight it doesn't ship.
Roboto and Roboto Flex are licensed under SIL OFL 1.1, which permits bundling.
Their copyright notices and licence texts are retained under
`assets/fonts/licenses/` and registered with Flutter's licence registry.
**Bundle the .ttf files as app assets** and register them under `fonts:` in `pubspec.yaml` — do **not** rely on
the `google_fonts` package's default runtime fetch, which causes a first-frame
fallback flash (if `google_fonts` is used at all, configure it to load from the
bundled assets).

Use the standard M3 type scale and role **names**; do not rename or resize.

| role | size / weight | typical use |
|------|---------------|-------------|
| `displaySmall` | 36 · 400 | screen hero |
| `headlineMedium` | 28 · 400 | page titles ("Today", "Your lists"), **task-detail title** |
| `headlineSmall` | 24 · 400 | section headers ("Overdue") |
| `titleLarge` | 22 · 400 | list name, sheet title |
| `titleMedium` | 16 · 500 | group headers |
| `titleSmall` | 14 · 500 | dense labels |
| `bodyLarge` | 16 · 400 | task title (primary view), task detail notes |
| `bodyMedium` | 14 · 400 | task title (list view) |
| `bodySmall` | 12 · 400 | metadata, timestamps |
| `labelLarge` | 14 · 500 | button & chip text |
| `labelMedium` | 12 · 500 | counts |
| `labelSmall` | 11 · 500 · +0.5, uppercase | eyebrows, section tags |

**Every role uses even leading** (`TextLeadingDistribution.even`): a role's spare
line height is split equally above and below the glyphs, as the M3 type scale and
CSS assume. Flutter's default (proportional) puts ~80% of it above, so text sits
low in its line box — a 16sp task title drew ~1.5dp below the checkbox and list dot
centred on its 24dp line. Set it once on the theme's type roles, never per widget.

Sentence case in UI copy — no Title Case.

---

## spacing

4px base unit.

| token | value | typical use |
|-------|-------|-------------|
| xs | 4 | icon internal padding, icon-to-label |
| sm | 8 | chip gap, label gap |
| md | 12 | task item vertical padding, card/button gaps |
| lg | 16 | card padding, list padding, tile padding |
| xl | 20 | section header gap |
| 2xl | 24 | screen horizontal padding, section gaps |
| 3xl | 32 | between major sections |
| 4xl | 48 | screen top padding |

**Density.** Desktop (Windows, macOS) uses Flutter's default
`VisualDensity.compact` — buttons, segmented buttons and text fields drop 8dp
(40 → 32, 56 → 48); mobile is standard. This is M3's density scale, not a
deviation, and needs no explicit setting.

---

## shape

Use the M3 shape-scale tokens. Standardise via `cardTheme`, `chipTheme`,
`fabTheme` etc. — never per-widget radii.

| token | radius | use |
|-------|--------|-----|
| extra-small | 4 | text-field top corners |
| small | 8 | chips |
| medium | 12 | cards, list-tile groups, icon tiles |
| large | 16 | FAB, large containers |
| extra-large | 28 | bottom sheets, dialogs |
| full | stadium | buttons, pills |

---

## elevation

M3 surface-container tokens in order. **No custom box shadows** — elevation is
tone first. Where M3 specifies a shadow for a component, use M3's level as-is and
don't override it: FAB (level 3), menus and popovers (level 2), snackbar
(level 3). Dialogs, bottom sheets and the side sheet carry no visible shadow in
Flutter's M3 defaults and stay that way.

```dart
color: Theme.of(context).colorScheme.surfaceContainer   // correct
// not: boxShadow: [BoxShadow(blurRadius: 8, color: Colors.black45)]
```

---

## interaction & state layers

orlin uses Material 3 defaults for **all** interaction feedback — do not invent
your own hover colours, and never ship a tappable element with no visible
response (principle: *Fast*). Every interactive surface carries an M3
**state layer**: a translucent overlay of the component's "on" colour, matched to
the component's shape, painted on hover / focus / press / drag.

| state | overlay opacity |
|-------|-----------------|
| hover | 8% |
| focus | 10% |
| pressed | 10% |
| dragged | 16% |

- **Nested controls keep their own layer, and the parent keeps its.** Pointing at
  a task row's checkbox paints **both** the row's rounded-12 layer and the
  checkbox's 40dp circular one — correct and expected, the same rule the account
  card already follows for its Switch and chevron (§settings). They stack (8% on
  8%), so the inner control reads slightly brighter, which is exactly the signal
  wanted: *the row is live, and this control inside it is what you're on*. Don't
  suppress the row layer to "disambiguate" — M3 doesn't, and the row losing its
  fill as the pointer crosses a checkbox reads as a flicker.
- **Overlay colour** = the role sitting on the surface: `onSurface` for neutral
  items (list rows, cards, icon buttons), `primary` for primary/selected
  controls (checkbox, FAB, filled buttons), `onSecondaryContainer` on a selected
  nav destination or chip.
- **Shape-matched.** A checkbox's layer is its 40dp circular target; a card's
  fills the card's rounded rect; a button's follows its stadium. **A square-
  cornered band is never correct** — a row-height rectangle with hard corners is
  the default a framework gives you when nothing sets the shape, and it reads as a
  selection highlight from a different app. This holds for **dialog option rows**
  (a radio or checkbox row whose whole width is tappable) exactly as it does for
  list rows: radius 12, matching the task row. The layer sits
  on the interaction target, which is often larger than the drawn control (see
  the 48dp / 18dp checkbox).
- **A row's layer must contain its leading control's.** The row shape is the outer
  bound: a checkbox's or radio's 40dp circular target sits **fully inside** it,
  never crossing or overhanging the rounded edge. Inset the control so there is
  ≥12dp between the row's leading edge and the control's **state-layer** edge (not
  its drawn glyph) — with a radius-12 corner a control tucked up to the edge reads
  as cramped even when the arithmetic is only a few px out, because the corner
  curve eats the visual gap. Option rows also keep the standard **48dp minimum
  height**; a 40dp band is a target-size failure, not merely a tight one.
- **A fill never deletes a divider — in any state.** The hairline belongs to the
  **list**, not the row, so the list's rhythm must not change as the pointer moves
  or as rows are selected. Hover, press and selected all follow the one rule in
  §bulk selection: a hairline wherever at least one side of the boundary is
  unfilled, the fills' own edges where both sides are filled, and **never a
  boundary with no marker at all**. A divider that disappears under a hover but
  survives under a selection is the same bug twice — the geometry that makes it
  work is the same in both cases: the fill occupies the row's **content box**
  (pitch minus the divider), so the hairline is never inside it.
- **Standard M3 widgets give this for free — keep it.** When you build a custom
  tappable (e.g. the metadata summary tiles in task detail), wrap it in an
  `InkWell` / `Material` so it gets the same ripple + state layer. A custom
  hover fill that isn't a state layer is a bug.
- **Wide rows fade; they don't ripple.** A ripple expanding from the touch point
  is right at button scale and wrong at row scale: on a settings or task row
  ~1200px wide it becomes a bar sweeping horizontally across the row, which reads
  as a **progress fill** — the user sees the app loading something, not
  acknowledging a tap — and it is still animating after the dialog it triggered
  has opened. For any row wider than **~400px**, the press state is a **flat 10%
  layer covering the whole row, cross-faded in over ~100ms** (`splashFactory:
  NoSplash.splashFactory`, or a highlight-only `InkResponse`); the origin-based
  ripple stays on buttons, chips, checkboxes and icon buttons, where the travel
  distance is short enough to read as touch feedback.
- **The press layer is released when the gesture opens a dialog.** A row that
  launches a picker clears its press state as the route pushes, settling to hover
  (pointer still over it) or rest. A row left lit under a scrim looks stuck, and
  the user can't tell whether it's press feedback or a selection they now have to
  undo.
- **One press target per row.** A row is *either* tappable as a whole *or* a
  static container for its own controls — never both. When a row carries a value
  and exactly one action (Quick-set times, Hidden lists), the **whole row is the
  target**: full width, ≥48dp, one tooltip, and the trailing glyph (pencil, eye)
  is a **static affordance with no ink of its own**. A tappable row wrapped
  around a tappable icon gives one gesture two owners: the child's press fires
  the parent's layer too, so the user sees a second, larger animation they didn't
  ask for. (This is narrower than the nested-layer rule above, which covers a row
  whose child control does something *different* from the row — a checkbox
  completes while the row opens. Two targets that do the **same** thing is
  redundancy, not nesting.)
- **Selected + interactive** stack: the resting `secondaryContainer` selection
  fill stays, and the state layer paints on top of it.
- **Reduce-motion:** the state layer still appears on hover/focus/press; only its
  ripple animation is suppressed.

Use the standard M3 focus indicator (2px `primary` ring / indicator) for keyboard
and assistive focus — do not remove focus outlines.

---

## components

All components are the standard M3 widgets, themed to the tokens above.

### task item

The primary UI unit. Everything else supports it.

```
[ checkbox ] [ title                    ] [ trailing (flag / list dot) ]
             [ due or reminder · list   ]
```

- **at rest: flat / transparent** on the list surface — no fill, every row
  including overdue. Group rows with 2px spacing, not per-card gaps — this is an
  M3 **list**, not a stack of cards. The only resting fill is the **selected**
  row (`secondaryContainer`); `surfaceContainerHigh` appears only as the state
  layer on hover/press.
- **overdue** rows stay flat too — never a container fill (one filled card per
  overdue row stacks into a heavy "slab"). Urgency is carried by exactly **two**
  `error` cues: the **OVERDUE** section header (group rank) and the **late
  timestamp** in the metadata line (item rank). Everything else on the row is
  standard — `onSurfaceVariant` checkbox border, `onSurface` title, neutral list
  name. Red on header + checkbox + date + time over-encodes the same state and
  devalues `error` (M3: error sparingly, on the smallest element that carries
  the state). Inside the Overdue group, drop the redundant "Today ·" prefix —
  show only the part that is actually late ("06:05", "Yesterday").
- **The `error` due-time tint is derived, never decided per screen.** One shared
  `isOverdue(task, now)` predicate decides whether a row's due time paints `error`
  or `onSurfaceVariant`, on **every** screen — Today, a user list, a smart list,
  search, **and task detail's own Due card**. A row whose date reads `error` beside
  a detail card showing the same date in `onSurface` is the same divergence in a
  smaller place: one task, one overdue state, one tint.
- **A reminder that has already fired is not an error.** `error` marks something
  that still needs action — an overdue **Due** date does, a **Reminder** whose time
  has passed does not (it did its job and there is nothing to act on). Tinting both
  puts two red values in one small surface and devalues the one that matters. Keep
  the Reminder card `onSurface`, or drop it to `onSurfaceVariant` once its time has
  passed if you want to signal "already fired". A list view that reds every dated row (including tasks due later today)
  contradicts Today's own rendering of the same task and devalues `error`: inside a
  user list, `Today · 20:00` stays `onSurfaceVariant` until it is genuinely late.
- **A reminder without a deadline** uses an outlined `notifications` bell
  immediately before the time on the metadata line, after any sync or repeat
  indicator. Match the repeat glyph (16dp, weight 400, optical size 24,
  `onSurfaceVariant`, 5dp gap). Use the existing time format. Announce
  “Reminder, 12:30” once and show “Reminder” on hover. The bell has no
  separate action or focus stop. With a deadline, keep the existing due
  display. With neither value, omit both the bell and its gap.
- **The leading checkbox and the trailing marks are centred on the row** (M3 list
  item: leading and trailing elements are vertically centred on one- and
  two-line items). Task titles never wrap in a row, so a row is at most two
  lines. See the alignment rule below.
- shape (for the selected row / hover state layer): medium (12)
- padding: 12 vertical, 14 horizontal
- **Keyline — on a single-pane page (compact and medium) the checkbox's drawn
  box sits on the page title's left edge.** M3 lines a list's leading element
  up with the page keyline; with the row's 14dp padding plus the 15dp of empty
  target around the 18dp box, the box sat 29dp inside the title and section
  headers 14dp inside it, wasting width that titles needed. So on these pages
  rows **reach 16dp past the page margin** on both sides (8dp from the screen
  edge, M3's 16dp list padding), the target's slack becomes the leading padding
  (the 48dp target is kept whole), and the trailing padding grows by the same
  16dp so the flag / list dot stay centred under the header's `more_vert`. The
  **drawn divider line spans the title's keyline to the trailing margin** — the
  same width as the title-to-⋮ header and the chip row — and section headers,
  Completed and empty notes start on the keyline. Everything that is not a row
  (date line, chips, page header) keeps the plain margin. Two-pane columns keep
  the 14dp row inset inside their own boxes (§list-detail columns).
- **Row height is content-driven, never fixed at the two-line height.** A row
  with no metadata subline is exactly checkbox + title + the 12px vertical padding
  — shorter and denser than a dated row. Reserving the two-line height for a
  single-line row leaves the content floating in a tall band (the Shopping-vs-
  Personal bug); mixed lists (some items dated, some not) must let each row size
  to its own content.
- **The leading checkbox, flag, link and list dot centre on their own row** —
  not on a shared row height. A single-line row centres them on its one line; a
  dated two-line row centres them between title and metadata. In a mixed list
  every box still shares one left column (one x position); only its height
  follows its own row. No branching on "has metadata." (Supersedes v4.9's
  first-line alignment, which on a phone left the box and dot visibly high
  against the two-line rows that make up most of Today.)
- checkbox: 48dp tap target (M3 minimum touch target), **18dp** drawn box,
  radius 2 (M3 default); border is
  **always `onSurfaceVariant` at rest — including overdue rows** (the red cue
  lives in the section header and late timestamp, never the control);
  `primary` fill + `onPrimary` check when completed. Priority
  (incl. medium/`warning`) is shown by the trailing flag, **never** the
  checkbox. Carries the M3 state layer — a **40dp circle centred in the 48dp
  target** (not a 48dp disc: it reads as too large against an 18dp box). The
  detail-title checkbox is the same component.
- title `bodyLarge`/`bodyMedium` `onSurface`; metadata `bodySmall` `onSurfaceVariant`
- **Accounts never appear in task views.** The metadata line is due or reminder · list
  only — never the CalDAV account name, even with several accounts. The same
  holds for every surface outside Settings: Today, Lists, list cards, task
  detail and the task editor. Accounts are set up and managed in **Settings →
  Accounts** only; elsewhere a task is identified by its list (name + colour
  dot), and the list is what the person filters by.
- completed: title strikethrough, `onSurfaceVariant`, item opacity 0.6

### today grouping

Today groups tasks by **status first, then time of day**:

**Overdue → Morning → Later (or Afternoon → Evening) → Anytime → Completed**

- **Overdue always sits first, as its own group** — Today's job is triage, so
  late tasks are never scattered into the time buckets by their original slot.
- Time buckets by due time: **Morning** < 12:00 · **Afternoon** 12:00–17:59 ·
  **Evening** ≥ 18:00. **Anytime** holds untimed tasks, after the timed
  buckets. **Completed** (Show completed on) stays last, per *completed tasks*.
- **Until the morning cut-off, the rest of the day is one "Later" group.** Before
  **12:00** the Afternoon and Evening buckets are merged into **Later**, so the
  screen needs at most four columns (Overdue · Morning · Later · Anytime) rather
  than five; from 12:00 the morning is over (anything left in it is overdue),
  Later disappears and **Afternoon** and **Evening** appear in its place. The
  split is by the clock, so the groups re-form as time passes; rows in Later
  still show their own time, and sort by it. Later is a fold of two times, so a
  drop into it from another column **asks which** (see below) rather than picking
  one.
- **Empty groups are hidden entirely, header included.** A subheader exists to
  group rows; with nothing under it it is noise ("Morning · 0" reads like a
  reproach). If every Morning task slips overdue, Morning disappears; groups
  (re)appear as tasks move. No placeholder rows, no zero counts.
- Headers use the standard section-header label treatment in `onSurfaceVariant`;
  **only OVERDUE is `error`-tinted** — it marks a state, the others mark time.
- **The `· N` count is part of the header, at every size class.** "OVERDUE" alone
  is a truncation bug, not a compact variant — the count is the group's whole
  point at a glance and costs ~20px.

### today layout (expanded+)

Today is the **one exception** to the standard two-pane list-detail rule
(§layout — breakpoints & content width). At **Expanded and wider (≥840dp)**
Today does not reserve a permanent detail pane — most sessions on Today are
scan-and-check, not read-a-task-in-detail, so a pane that mostly shows "Nothing
selected" is wasted width. Instead:

- The **status/time-of-day groups from §today grouping become side-by-side
  columns**: Overdue · Morning · Later — or, from 12:00, Afternoon · Evening
  (Anytime and Completed join as trailing columns when they have content). Each column is equal width
  (`flex: 1`, hairline `outlineVariant` rule between columns) — width is never
  tied to the `NavigationRail`'s fixed 80dp.
- **Columns have a minimum width, and they are all-or-nothing.** A column is only
  legible at **≥ 320dp** of content width (title + time + list name + trailing
  markers). Compute `(available − dividers) ÷ visibleGroupCount` — the width of a
  column's *cell*, the 12dp gutters included: if every cell would clear 320,
  render the columns; if not, fall back to the **single stacked list** — the
  Compact presentation, groups as sections in order. Never render a partial
  arrangement (some groups in columns, others stacked) and never squeeze below the
  minimum. Squeezing is the worse failure of the two: at ~310dp per column two
  different tasks both truncate to "Organise an exhibit ab…" and the list stops
  being scannable, while a stacked list at the same width shows every title in
  full. Losing the columns costs less than losing the words.
- **Empty-group hiding still applies, per column**: a group with zero tasks
  collapses its column entirely (no "Morning · 0" ghost column) rather than
  showing an empty placeholder — the remaining columns redistribute the space.
- **Tapping a row opens task detail in a standard (coplanar) side sheet**
  (partial-width, right-anchored, no scrim — see §task detail presentation, which
  governs this for every destination) beside the column area; it is not a
  permanently reserved pane.
  **The columns re-fit to the width left beside the drawer** — the column count is
  a function of the **effective** available width, not the window width, so the
  same thresholds that collapse three columns to one on a narrower window apply
  when the drawer takes its width of them (≈46% of the window, clamped 420–640). Closing the drawer returns the columns to
  full width. This keeps Today's own FAB/rail-add as the only add affordance; do
  not duplicate an inline "Add a task" control per column.
- **One leading edge — and one trailing edge — for the whole screen.** The page
  title, the chip row, the section headers and the first column's rows all start on
  the **pane's leading content margin**; the **last column's rows end on the
  trailing content margin**, in line with the header's `more_vert` glyph (§completed
  tasks: rows' right edge aligns with `more_vert`). The shared column padding is
  the **gutter around the `outlineVariant` dividers** — it applies **only between
  columns**, never as an extra inset at the pane's leading *or* trailing edge. An
  inset on the leading column pushes every row right of the title above it; an
  inset on the trailing column leaves the last column's rows short of `more_vert`
  while every single-pane list reaches it — the same bug mirrored. Within a column
  the section header and its rows share one inset (the row's 14px inner padding,
  §task item) — a label positioned off the pane margin while its rows are
  positioned off the column box is how the two drift apart.
- **A dragged row's feedback carries no hairline** — the divider belongs to the
  list, so it stays put (under the faded source row) rather than travelling with
  the card. The drop is **local first**: the due time and order are written in one
  step and the lists redraw at once; the server push happens in the background
  and never holds the interface (§bulk selection applies the same rule).
- **Drag-and-drop across columns reschedules the task to that group's quick-set
  time.** Dropping a row into Afternoon sets its due time to the **Afternoon
  quick-set value** from §Tasks settings (13:00 by default) — Morning and Evening
  likewise. One user-owned value answers "what time is Afternoon?" for both the
  Schedule dialog and the drop, so the same gesture can't mean two different
  times in two places.
  - **Dropping into Later asks which time.** Later (before 12:00) is Afternoon and
    Evening folded together, so the drop does not know which one is meant. It opens
    a small **menu** — a `Set time` section with **Afternoon** and **Evening**, each
    with its quick-set time as trailing text — and applies the choice. It **hangs from
    the Later column's header**, top-left under the section label and growing
    **right** (left only when there is no room), so it is always in the same,
    predictable place — the menu-anchoring rule (below its anchor, edge-aligned) —
    rather than wherever the pointer let go, which read as random. M3
    uses a menu for a short, immediate choice that comes out of a gesture; a dialog
    would interrupt the drag-and-drop for a two-way pick. It is a popup, so a click
    anywhere else or Escape **cancels** and the task stays where it was. Reordering
    **inside** Later (the row is already there) changes no time and never asks.
  - **While a drag is over a column, the column is the target — not a row.** The
    drop surface (a `primary` tint, or the `error` outline for an invalid column)
    is the only thing that reacts: the rows underneath ignore the pointer, so none
    shows its hover highlight and the eye isn't split between "this task" and "this
    column".
  - **Never a "first free slot" ladder.** Do **not** assign 12:00, then 12:05,
    12:10… to successive drops to keep them ordered. Distinct minutes invented
    for sort stability are **written to CalDAV as real due times**: they sync to
    the user's phone, fire reminders at 12:05, and show up in every other client
    as times the user never chose. A view-ordering problem must never be solved
    by mutating user data.
  - **Order comes from the drop position**, held as the list's manual order —
    that is what dragging a row to a position already means. Tasks sharing one
    time are ordered by that manual order, then by title; a group of eight tasks
    all reading 13:00 is **correct** and is what the user asked for.
  - **A multi-row drag assigns one time to every row in it** — the whole
    selection lands on the group's quick-set value.
  - Dropping into **Overdue is not a valid target** (overdue is a derived status,
    not settable) — nor are **Anytime** and **Completed**. Reject the drop with
    the **invalid-drop feedback**: the column's 2px `error` outline, a **not-allowed
    cursor**, and a short **reason** over the top of the list (no layout shift),
    drawn as the **snackbar recipe** — `inverseSurface` (a light pill in dark),
    `inverseOnSurface` `bodyMedium`, extra-small radius, level-3 elevation, no
    icon, never a tinted error banner — "Overdue is set by the due time. Drop on a time
    column instead." · "Anytime holds tasks with no time. Use Schedule to clear
    one." · "Tick a task's checkbox to complete it." The row returns to where it
    was; nothing is saved.
    Dragging out of Overdue into a time column clears the overdue state by
    definition (its new due time is today, in the future).
  - **A task that already sits inside the target band keeps its own time.** Only
    a task crossing *into* the group is retimed; re-ordering within a column
    changes order, never the clock.
- At **Compact and Medium** (<840dp) Today keeps its existing **single
  stacked-list** presentation (§today grouping groups render as sections in
  one column, in order) — the column layout is Expanded+ only.
- Lists and Settings are unaffected: they keep the standard two-pane
  list-detail rule at Expanded+ (§layout — breakpoints & content width).

### priority

Priority is shown by a `flag` icon in a rounded icon tile (shape medium, 12) —
in the priority picker, in task detail, and as the trailing flag on a task item.
Four levels, each mapped to a role; **None shows no flag** on the task item.

| level | icon tile | flag / accent | picker sub-label |
|-------|-----------|---------------|------------------|
| None | `surfaceContainerHigh` | `onSurfaceVariant` | no priority |
| Low | `primaryContainer` | `onPrimaryContainer` | nice to finish |
| Medium | `warningContainer` | `warning` | should do soon |
| High | `errorContainer` | `error` | do this first |

The scale is deliberately red = urgent, amber = soon, green = low — a familiar
traffic-light order — expressed entirely through `error` / `warning` /
`primaryContainer`. Do not introduce a fourth hue.

**The picker never recolours the *row* by priority.** The severity hue lives only
in the leading icon tile + flag; the option row itself is a neutral
`surfaceContainer`. The **selected** option follows the shared picker rule —
`primary` fill + 2px `primary` border + `primary` radio — regardless of which
level is chosen (selecting High is still a green selection, not a red row). A
red-tinted selected row would conflate "this option is selected" with "this is the
error/high state" and misread as a warning.

### trailing indicators (flag · recurrence · list dot)

A task row's trailing group carries up to three markers. They are **not** one
size — they form a small hierarchy by rank, left → right, top-aligned to the
title with an ~8–10px gap:

| marker | size | weight / fill | colour | meaning |
|--------|------|---------------|--------|---------|
| priority `flag` | **18px** | filled (`msf`) | priority role (`error`/`warning`/`onPrimaryContainer`) | severity / state — loudest |
| recurrence `loop` | **14–16px** | 400 | `onSurfaceVariant` | attribute — repeats |
| list-colour dot | **9px** | — | list colour | category tag — quietest |

- **Use `loop` (`Symbols.loop`) for recurrence** — the actual closed-loop
  glyph. **Not `repeat`**: despite the name it renders as a
  **two-arrow** mark at row size (14–18px) and reads as a swap/shuffle, not
  "repeats". Never `swap_horiz` / `sync_alt` / `sync` either. `loop` must be used
  consistently across the **task-row marker, the task-detail Repeat card, the
  recurrence picker header, and the add/edit recurrence chip**.
- Keep the guard that **Upcoming's smart-list glyph is `event_upcoming`**, never
  an arrow/swap shape (it would collide with the recurrence read).
- Recurrence ranks with the **metadata**, not the flag: size it like the
  `schedule` time glyph. When shown inline it sits **before the time**
  (`↻ 07:30 · Personal`) — never after it — or in the trailing group; never size
  it up to flag weight.
- **None-priority shows no flag** (see above); an absent marker simply collapses
  the group — the remaining markers keep their sizes and order.

### buttons

| variant | background | text | use |
|---------|------------|------|-----|
| Filled | `primary` | `onPrimary` | primary CTA — add task, save |
| Tonal | `secondaryContainer` | `onSecondaryContainer` | secondary actions |
| Outlined | transparent + `outline` | `primary` | neutral — cancel |
| Text | transparent | `primary` | low-emphasis |

Shape: full (stadium). Height: 40 (M3 default). The **leading icon shares the
label colour** (Outlined/Text = `primary`, Filled = `onPrimary`, Tonal =
`onSecondaryContainer`) — never a neutral `onSurface` label on an outlined
button. A **destructive** outlined/text action swaps its **label + icon to
`error`** (the outline stays `outline`); see *Remove account* (text) and *Clear
logs* (outlined).

**Dialog action buttons** — use a short, static verb (`Save` / `Cancel`);
`OK`/`Done` are acceptable alternatives. Never embed the selected value in the
label (no "Set · Jul 3, 9:00 AM") — the label must not reflow as the selection
changes, and the value is already shown by the picker. If the result needs
restating, use a small summary line near the footer, not the button. Order:
dismiss left, confirm right.

### FAB

- 56×56, shape large (16)
- background `primary`, icon `onPrimary` (the brand's vivid accent — a deliberate
  expressive choice over the calmer `primaryContainer` default)
- icon `add` (Material Symbols Outlined)
- compact: bottom-right, 16 from edge, on **Today and Lists only** — Settings
  has nothing to add, and a FAB there only covered its last row. Medium/expanded:
  promoted to the top of the `NavigationRail`, where it stays on every
  destination (it is part of the rail; removing it would move the destinations).
- **A pushed list page brings its own FAB.** On compact and medium a list or
  smart list opens as a full page that covers the home FAB, so the page has its
  own; from a list it opens New task with **that list selected**. This is how a
  phone adds to a list — there is no quick-add row below Expanded (§quick add).
- **compact scroll bodies clear it.** The FAB floats over the content, so every
  scrolling page body under it (Today, Lists, Settings) ends with **88dp** of
  bottom padding — the 56dp FAB, its 16dp offset and a 16dp gap — so the last
  row's trailing flag and list dot can scroll out from under it (M3). Wider
  windows have no floating FAB and keep the plain 32dp end padding.

### task creation flow

The New task editor is a focused modal layered over the current destination. A
successful Save dismisses that one modal and returns directly to the originating
context; it must not introduce a second navigation into the new task's detail.

- From a user-list view, keep/select the list chosen in the editor and show the
  new task in that list at its normal sort position. Leave task selection empty;
  opening detail still requires an explicit tap on the row.
- From Today, remain on Today. The task appears there only when its schedule and
  active filters make it part of Today.
- The modal's standard M3 dismissal is the transition. Do not add a page slide,
  detail-pane flash, automatic selection, or success screen after it.
- In the focused single-line title field, **Enter submits Save** after validation.
  Enter remains a newline in the multiline Notes field; its visible Save button
  is still the unambiguous submit action.
- A failed save keeps the user's context and reports the error; it never navigates
  as if creation succeeded.
- **The List field shows the list's colour dot.** It leads with the selected
  list's filled 9px colour dot (the same dot and colour as the row's trailing
  marker and the chip), and each option in the dropdown carries its own dot. Never
  a generic glyph: an outlined `circle` in `primary` reads as an unchecked radio
  button and shows green for every list.

### quick add (list view)

At **Expanded and wider (≥ 840dp)** — the same breakpoint that turns on
two-pane list-detail — a task list's content pane gets a **quick-add row**,
pinned above the first section header. It exists for fast, keyboard-only entry
of several tasks in a row (e.g. building out a shopping list) without leaving
the list or opening the full Add-task sheet. Below Expanded there's no room
for a permanently-docked text field beside an on-screen keyboard, so
**Compact and Medium keep the FAB → full sheet flow only**.

- **Anatomy.** One line, the same padding/left-inset as a task row with no
  metadata (12 vertical, 14 horizontal): a leading `add` glyph (18px,
  `onSurfaceVariant`, → `primary` on focus) where the checkbox sits on a real
  row, `bodyLarge` `onSurface` input text, `bodyLarge` `onSurfaceVariant`
  placeholder — **“Add a task…”**, or **“Add to <list name>…”** inside a
  single-list detail view. **Flat at rest** (no field outline/fill — it reads
  as part of the list, not a form); on focus it takes `surfaceContainerHigh`
  as a state-layer-style fill, matching the row hover/press token. An
  `outlineVariant` hairline separates it from the first section header below.
  It is the same **M3 inset divider as the task rows** (indented 14dp each side)
  and sits **4dp below the fill**, so it never touches the fill's rounded corners
  (§bulk selection — the hairline is an inset divider).
- **Enter adds and keeps going.** Enter creates the task from the typed title
  and, when one was read from the end of it, a due date and time (§dates in the
  title below). Priority, recurrence and reminders stay full-sheet-only. The
  task is inserted at its normal sort position; the field **clears and keeps
  focus** so the next title can be typed immediately — this is the point of
  the control. Esc clears the field without adding.
- **Dates in the title.** A date and/or time that **ends** the text is read as
  the due date and removed from the title: `Call Ada tomorrow 9am` saves *Call
  Ada*, due tomorrow 09:00. English only, parsed on-device (no service, no
  package). Only a trailing phrase is read, so `Call the 5pm club` keeps its
  title; a lead-in `at` / `on` / `by` / `due` is removed with it.
  - **Reads:** a time (`9am`, `9:30pm`, `9.30am`, `9 am`, `21:00`, `11.15`,
    `noon`), a day (`today`, `tomorrow`, `tmrw`, a weekday or `next <weekday>` —
    always the next one **after** today; `in 3 days`, `in 2 weeks`; a month and day —
    `20 nov`, `nov 20`, `20th November`, the next time it comes round, today
    counting), or both in either order, optionally joined by `at` / `on`
    (`tomorrow at 9am`, `9am friday`, `nov 20 at 9am`, `in 3 days 9am`).
  - **Quick-set words.** `tonight`, `this morning`, `this afternoon` and `this
    evening` are today at that **quick-set time** (§Tasks settings — even if it
    has passed, as typed); `morning` / `afternoon` / `evening` beside a day
    (`tomorrow morning`, `friday afternoon`) are that day at the quick-set time.
    On its own, `morning` is just a word (`Say good morning`).
  - **Relative to now.** `in 2 hours`, `in 90 minutes`, `in an hour` are a timed
    due that long from now, to the minute. They combine with nothing else.
    Landing exactly on midnight moves to 00:01 (see *never read* below).
  - **A time alone** is the next time that clock reading occurs: today if still
    ahead, otherwise **tomorrow**. An explicit day never rolls (`today 9am` at
    14:00 is overdue, as typed).
  - **Date alone** saves a date-only due; with a time it saves a timed one — the
    same two shapes the Schedule picker saves. A parsed due **never creates a
    reminder** (§pickers — new tasks never get an automatic reminder).
  - **Never read:** a bare number (`9`), an invalid time (`25:00`, `13pm`), an
    impossible date (`30 feb`, `31 apr`), a count of 0 or over 999, exactly
    **midnight** (`12am`, `00:00`, or a quick-set time set to 00:00 — kept out
    on purpose: it is rarely what is meant, and it was once unstorable; a timed
    00:00 is storable now that a due's date-only state is stored, so this could
    be lifted), a phrase
    that is the whole text (`tomorrow` is a title, not an empty task), or a
    phrase anywhere but the end. A number before a month name is a date
    (`Chapter 3 may` is 3 May) — the chip's × is the way out.
  - **The preview chip.** While a date is read, an input chip at the row's
    trailing edge shows how (e.g. *Tomorrow, 9:00 AM*, formatted by the app's
    date/time settings) in the `secondaryContainer` / `onSecondaryContainer`
    selected-chip tokens, so the interpretation is visible **before** Enter. It
    is a polite live region (announced as “Due …”). **Pressing the chip or its ×
    keeps the words as part of the title** and saves no due date — the way out of
    `Plan for tomorrow` or `Check the sun`. Both do the same thing so it is
    reachable by keyboard (Tab, Enter/Space) with the tooltip *Keep as text,
    don’t set a due date*. The choice lasts until the field is emptied (Enter
    or Esc), then dates are read again.
  - **Today view:** with no date typed, a quick-added task is still due today
    (date-only), as before; a typed date or time replaces that.
  - **New task dialog and sheet:** the title uses the same parser and shows a
    dismissible preview beside Due. Saving with the preview applies the due
    and removes the phrase from the title. Dismissing the preview or confirming
    a choice in Schedule keeps the typed words. The preview also supplies the
    due to the Repeat and Remind pickers.
- **List targeting mirrors the FAB's default-list rule** (§Tasks settings —
  default list for new tasks): inside a **single user list's** detail pane the
  new task always goes to **that list** (unambiguous); on **Today** or a smart
  list (no single list in view) it goes to the configured **default list**, or
  the last-used list if no default is set.
- **Not a replacement for the FAB.** The FAB still opens the full Add-task
  sheet at every breakpoint (due date, priority, recurrence, notes) — quick-add
  is the fast path alongside it: a title, plus a due date only when it is typed
  into the title.

### chips

- shape small (8); padding 6 vertical, 14 horizontal; `labelLarge`
- at rest: transparent, `outline` border, `onSurfaceVariant` text
- selected: `secondaryContainer`, no border, `onSecondaryContainer` text

**The chip row scrolls; it never hard-clips.** When the set is wider than the
pane, the row scrolls horizontally and the trailing edge gets a short fade to the
background so the overflow is legible as “more, keep going”. A chip sliced
vertically at the pane edge — half a pill, full-strength border, no fade — reads
as a rendering fault rather than a scroll affordance, and is the failure mode at
Compact/Medium where the set almost always overflows. Never wrap the row to a
second line: it changes the header's height as the filter set changes.

**Filter chips are context-derived.** The chip set is the **union** of:

1. lists that have tasks in the current view (the today/list *context*), and
2. any currently-**selected** list (the user's *intent*),

plus **All**, always pinned first as the reset. There is **no account filter** —
the list chips are the only filter, whatever the number of accounts (§task item:
accounts never appear in task views). Derive (1) from a stable snapshot
(the whole view incl. completed, recomputed on view entry — not live on every
checkbox tick, so chips don't flicker as tasks complete), and order them stably:
selected lists that have tasks first, then the rest in list order, with a
selected-but-empty chip last.

**A selected list always keeps its chip — even when it's empty in this view.**
Selection is context too: a persisted default filter (e.g. the user always
filters Today to Personal + Work) must not silently vanish on a day one of those
lists happens to be empty, because dropping the chip would also drop the filter
and quietly show everything. Instead:

- keep the selected-but-empty chip **checked**, at **reduced emphasis** — dim the
  colour dot and use `onSurfaceVariant` text (optionally a trailing `0`) — so it
  reads "filtered, nothing here today," not a bug;
- show a list empty state in the body ("No Personal tasks today.") with a way to
  clear the filter;
- **never** auto-strand: don't reset the selection just because its list emptied.
  Falling back to **All** happens only when the user *clears* the filter, not
  automatically.

**The chip set is a snapshot of the context, not a list of every list.** A list
gets a chip when it has a task that belongs on Today (overdue, due today or with a
reminder today — completed included), or when it is selected. An empty list is
reached from Lists, and the selected-but-empty state below keeps a persisted
filter visible. (This restores the v1.5/1.8 rule that changelog 9.10 had reversed;
see 9.20.) With only one list present (All + one) the chip row may be hidden
entirely.

**Chip counts are all-or-none.** A trailing count on one chip and none on the
others reads as a defect (same rule as count badges, §lists screen). The one
sanctioned exception is the **selected-but-empty** chip: reduced-emphasis
dashed/dimmed treatment with a trailing `0`, so the user can see the filter is on
and matching nothing. That treatment is **only** for the selected chip — an
unselected empty list renders as an ordinary chip with no count.

**Chip selection & persistence (All vs. a list filter).** Two pieces of state:

- **`savedFilter`** — persisted across sessions; the user's default for Today. A
  **new account starts empty** (= all lists shown).
- **`activeFilter`** — the current view; initialised from `savedFilter` on
  entering Today, mutable during the session.

Rules:

- **All ≡ empty filter, and it is mutually exclusive with any list selection.**
  Selecting a list clears All; tapping All clears every list. The two are never
  lit at once — there is no “all five chips green *and* All green” state.
- **Selecting every list individually collapses to All.** “Everything” is only
  ever represented as the empty/All state, never as N green chips. Collapse **at
  the moment the set becomes complete** — tick the last list → immediately store
  `savedFilter = {}` (empty) and light All — never store all list-ids and
  normalise later, or adding a new list to the account would silently un-filter a
  user who'd selected all the existing ones.
- **Exactly one thing reads as “on.”** The mutual-exclusivity rule has a strict
  *rendering* consequence, not just a state one: whenever any list filter is
  active, **All drops to the rest token** — transparent fill, `outline` border,
  `onSurfaceVariant` text — and only the selected list chip(s) carry the
  `secondaryContainer` fill (or the dashed selected-empty treatment). All lit
  (filled + ✓) *and* a list chip lit at the same time is a bug, not a state. The
  common failure is leaving All in `secondaryContainer` while a list is filtered;
  All is filled **only** in the empty/All state.
- **Chips stay visible when All is active** (none highlighted) so the user can
  tap into a filter; never hide the row just because All is on.
- **Changing to a list persists; tapping All is a transient peek.** Ticking a
  chip / menu checkbox writes through to `savedFilter` (a deliberate choice).
  Tapping **All** sets `activeFilter` empty for the session **without** touching
  `savedFilter` — so “show me everything right now” never erases a saved default.
  Re-entering Today re-initialises `activeFilter` from `savedFilter`, restoring
  it. Within the session the saved chips stay visible (unlit); tapping one — or
  All again — returns to the saved filter.
- **Signal the peek.** While `activeFilter` is empty *but* `savedFilter` is not,
  the header reads **“Viewing all lists”** (vs. the normal filtered summary) so the
  temporarily-set-aside default is legible, not invisible.
- **All is always clickable.** With no saved filter it is simply the selected
  state (tapping is a no-op); with a saved filter it toggles the peek.

**The Filter-by-list menu mirrors the *included* set, not the *individually
filtered* set.** A menu checkbox answers “is this list showing?” — **not** “have I
singled this list out?” This is what keeps the menu and the All chip from
contradicting each other (All selected while every box sits unticked reads as a
bug). So:

- **All state (`activeFilter` empty) → every box is ticked.** Everything is
  included, so everything is checked — never All-lit-with-an-empty-menu.
- **Untick a box → filter to the remaining lists.** `activeFilter` becomes that
  subset, All drops to the rest token, and the subset's chips light.
- **Re-ticking the last unticked box — i.e. reaching the full set — normalises
  back to All** (store `savedFilter = {}`), all boxes ticked, All lit. **All
  ticked and none ticked both mean All**; only a *proper subset* is a real filter.
- A box is ticked ↔ that list is in the view. Combined with the rendering rule
  above, this gives one coherent picture: menu ticks, chip fills, header count and
  body state all derive from the single `activeFilter` set — they can never
  disagree.

**Chip row scroll & overflow.** **All** is pinned (non-scrolling) at the left;
the list chips sit in a single horizontally-scrolling strip beside it — they
never wrap to a second line. When the strip overflows:

- fade the scrolling edge: a ~48–56px `surface` → transparent gradient over the
  right edge (and the left once scrolled away from the start), `pointer-events:
  none`. The fade is the scroll cue — do **not** show a scrollbar on the strip.
  It is **one even gradient across its whole width**, ending on the content
  margin: no solid `surface` band inside it, and not stacked on a second fade (a
  shader mask under an overlay). Either one cuts the chips off well short of the
  margin — a 56px fade that is solid for its last two-thirds hides ~37px of chip.
- **all pointer inputs must scroll it horizontally:** trackpad swipe, **mouse
  wheel translated to horizontal** (vertical wheel delta → horizontal offset when
  hovering the strip), and **click-drag** (include `PointerDeviceKind.mouse` in
  the scroll behaviour's drag devices — Flutter excludes it by default, which is
  why a Windows mouse otherwise can't reach clipped chips).
- **keyboard:** left/right arrows move focus across chips and auto-scroll the
  focused chip into view.
- a chip should never rest half-clipped — snap or bias so a partially-hidden chip
  either shows fully or sits behind the fade.

### view options (show completed, sort, group)

View-level options that change *how the whole list is presented* — **Show
completed**, **Sort by**, later **Group by** — do **not** sit as loose switches in
the list header (a standalone labelled `Switch` there reads as a stray settings
row and competes with the filter chips). They live in a single **overflow menu**
(`more_vert`, top-right of the list pane), as an M3 menu:

- **Show completed** is a **checkable** menu item (M3 `check_box` leading icon),
  not a switch.
- **Sort by** is a group of radio items (Due time / Priority / Title /
  Date created) in Today, lists and smart lists. Due time is the default.
  Title sorts tasks A–Z ignoring case. Date created puts the oldest
  tasks first. Keep the existing groups and sort within each group. Today
  remembers its setting across restarts. Other lists keep their own choice
  for the current session.
- menu surface `surfaceContainer`, shape extra-small (4 — the M3 menu default),
  standard M3 menu item rows with the
  state layer; section labels in `labelSmall` `onSurfaceVariant`.
- **Checked state uses the primary token, not a neutral grey.** A checked
  `Checkbox` (Show completed, and each ticked Filter-by-list row) is
  **`primary`-filled with an `onPrimary` check glyph** — the same token as the
  completed-task checkbox below. Flutter's default painter often renders the
  checked box in a neutral/`onSurface` grey when `colorScheme.primary` isn't
  wired through; that reads as disabled. Set the checkbox `fillColor` to
  `primary` (checked) so “on” is unambiguous. Radios follow M3 defaults
  (`primary` selected ring + dot).

**Compact: the same menu as a bottom sheet — on the sheet's metrics, not the
menu's.** Below 600dp the menu opens as a modal bottom sheet (`surfaceContainerLow`,
extra-large top corners, drag handle). The rows and section labels are the same
widgets, but in the sheet:

- they sit on the app's **24dp content margin** on both edges — section labels,
  leading dots/checkboxes and trailing checkboxes, and the **Clear** label all share
  it. The floating menu's 12dp item padding is a menu metric; reused inside a
  full-width sheet it puts every edge half the margin in from the screen edge;
- the menu draws **no surface of its own** — the sheet is the surface. A rounded
  `surfaceContainer` panel inside the sheet is a card-in-a-sheet bug;
- the content **scrolls**. A modal sheet is capped below the full screen height,
  so with many lists (or large text) Sort by would otherwise be clipped out of
  reach.

This keeps the header to title + count + filter chips, and scales as view options
grow. Filter chips (which *subset the data*) and view options (which *reshape the
presentation*) are deliberately different idioms — don't merge them.

**One overflow menu, not two.** When there are more lists than the chip row can
show, the chip row keeps a pinned **All** + a horizontally scrolling set of the
context-derived lists; the *same* `more_vert` menu then grows a **Filter by
list** section (checkable list rows with colour dots + a **Clear**) **above**
View and Sort. Do **not** add a second “tune” chip or a separate filter popover —
one `more_vert` is the single home for everything that doesn't fit in the chip
row. The chips stay the primary at-a-glance filter; the menu's Filter-by-list
section is the overflow/precise-multi-select path.

### completing a task — detail page

The task-detail screen (the same component whether presented as a **full-screen
route** on compact/medium or a **side-pane** on expanded+) has **exactly one**
completion control: the **title checkbox** — the identical 48dp-target/18dp-box
component used on a task row (see *task item*). It is not duplicated by a
second "Mark complete"/"Mark incomplete" pill button in the app bar. Two
controls for one piece of state is what produced the desync bug below, and
it's also redundant against the *Minimal* principle — the row-style checkbox is
already the app's single, consistent completion affordance everywhere else.
Remove the pill; if a bigger, more discoverable completion action is wanted, it
belongs in the `more_vert` overflow menu as a `MenuActionItem` (leading `check`),
not as a second persistent control competing with the checkbox.

- **Ticking the checkbox is the only completion action on this screen.** Its
  visual state (border → `primary` fill + `onPrimary` check) and the title's
  strikethrough/`onSurfaceVariant`/0.6-opacity treatment are driven by the same
  underlying task-completion state as the list row — never a locally-buffered
  copy that can fall out of sync with it.
- **Transition:** on tap, the checkbox fills and the title strikes through over
  **150ms**, `Easing.standard` — the same acknowledgement timing as the list row
  (§task creation flow / changelog 8.4). The screen does not navigate away, and
  on a side-pane the pane does not collapse or reset to "Nothing selected";
  it stays open on this task and simply reflects the new state (changelog 8.5).
- **This must repaint immediately regardless of breakpoint.** The full-screen
  route and the side-pane render the same task-detail component at different
  hosts; both must subscribe to the same completion state and repaint the
  instant it changes. A checkbox or header control that still reads "incomplete"
  after the task was already completed elsewhere (e.g. the screen was pushed
  before completion, or the toggle didn't propagate on the current breakpoint)
  is a state-sync bug, not a display quirk — the two presentations of one
  component must never disagree about the same task's state.

### completed tasks

With **Show completed** on, done tasks appear in a **Completed** section at the
bottom of the list (`labelSmall` “COMPLETED · N” header), after all active
sections. A completed row:

- checkbox **filled** `primary` with an `onPrimary` check glyph (18dp / radius 2)
- title **strikethrough**, `onSurfaceVariant`
- whole row at **0.6 opacity**
- keeps its trailing list-colour dot; no flag/recurrence emphasis

With Show completed **off** (the default), completed tasks are collapsed and the
list count reads active-only — but they are **not hidden without a trace**. When
a list has ≥ 1 completed task, render a **collapsed, tappable “COMPLETED · N”
header row** at the bottom, after all active sections, with a trailing
**`expand_more`** chevron. Tapping it expands the completed rows inline (chevron
rotates to `expand_less`); tapping again re-collapses. When **N = 0** the header
is omitted entirely (nothing to reveal).

**One state, two entry points.** The inline chevron and the overflow **Show
completed** item are the *same* persisted per-list value — toggling either updates
the other, so they can never disagree. The menu item is the discoverable/global
entry point; the header chevron is the in-context one. The `more_vert` `primary`
dot lights whenever completed is expanded (a non-default view).

**Detail-pane layout on expanded widths.** No content-width cap — the cap caused
more non-standard fixes than it solved. Instead:

- **Rows span the full pane width.** The header and every task row share the
  **same left margin**, and their **right edge aligns with `more_vert`** (the
  pane's trailing margin). One clean grid, edge to edge; nothing floats.
- **Long titles truncate, they don't reflow the layout.** A task title is a
  **single line, ellipsis-truncated** (`text-overflow: ellipsis`) when it exceeds
  the available width; the full text is available in the task's own detail view /
  on hover. This keeps rows uniform without a width cap.
- **Full-width row state layer** (hover/press) is fine and M3-standard — it spans
  the whole row to the trailing margin.
- The collapsed **“COMPLETED · N” disclosure** still groups label + chevron on
  the **left** (compact subheader) — rows carry no trailing content, so a
  trailing-right chevron would still strand.

**Trailing list-colour dot — only in multi-list views.** The dot disambiguates
*which list* a task belongs to, so it is shown only where rows come from
**different lists**: Today, Upcoming, Flagged, All, and search. In a
**single-list detail view** every row is the same list, so the dot is redundant
noise — **omit it entirely** there (flag/recurrence still show inline as usual).
**Omitting the dot frees its slot** — the remaining trailing indicator (flag,
recurrence) moves out to the row's trailing padding rather than staying in place
and leaving a phantom dot column. Whatever the trailing-most marker is, it sits
the same distance from the row's trailing edge in every view.

**A single-list *filter* is a single-list view.** When the active filter resolves
to exactly one list (e.g. Today filtered to Personal), every visible row belongs
to that list, so **both** the metadata list name **and** the trailing dot are
dropped — the chip row already states which list is in view, and repeating
"· Personal" on all 16 rows plus an identical dot is noise. Restore both the
moment the filter widens to two or more lists (or All).

### bulk task selection

Today, smart lists and user lists support selecting several tasks to
reschedule, move, set priority, change completion or delete. Edit titles and
notes in the individual task.

- **Entering selection.** Long-press a row, right-click it or choose
  **Select** from the task's overflow. Finish any inline edit and close
  the single-task panel or page. Keep the current list and filter.
  Only the initiating row is selected. Leaving selection keeps the panel
  closed. A save completing later must respect the current selection.
- **Row treatment while selecting.** Each row's **leading completion
  checkbox is temporarily replaced by a selection checkbox** in the same 48dp
  target — no layout shift, no risk of an accidental complete/incomplete
  toggle while selecting. Tapping anywhere on a row body toggles its
  selection; a selected row takes the standard **selected-row** treatment
  (`secondaryContainer` fill) already defined for filter/selection state
  elsewhere in the list.
- **Contextual top app bar** (M3's standard selection variant of the top app
  bar) replaces the normal header for the duration: leading `close` icon
  (`onSurface`) exits selection and clears it; title becomes **“N selected”**
  (`titleLarge`); trailing holds up to three icon actions — `event` (due
  date/time), `drive_file_move` (move to list), `flag` (priority) — each
  opening the existing single-task picker for that field, applied to every
  selected task on Save. The `more_vert` overflow holds **Select all**,
  **Mark complete/incomplete**, a divider and **Delete**. Surface, elevation and icon-
  button state layers match the rest of the app's top bar — only its content
  swaps.
- **Select all** includes all rows in the current filtered view, including
  rows below the fold. Collapsed completed tasks are excluded. Collapsing
  the section clears its selections. The count and actions use the same rows.
- **Delete** uses the task menu's outlined `delete` icon and `error` label.
  Use one [destructive confirmation](#destructive-confirm-dialog) for the
  selection. For one task, name it in the body. For several, show the count
  in the question and confirm button (“Delete 3 tasks?” / “Delete 3 tasks”).
  Explain deletion on device and server, that it cannot be undone and,
  for repeats, that the entire series is included. Cancel, Esc and scrim
  dismissal retain the selection. If the selection has changed during
  confirmation, ask the person to review it before trying again.
- **The contextual bar is the header, not a card on top of it.** It occupies the
  **same box** as the §page header it replaces — same top offset, same height, same
  leading and trailing margins, **same flat `surface`**. It gets **no container
  fill, no corner radius, no elevation and no inset of its own**: a rounded raised
  bar floating inside the content area reads as a dialog, doubles the header's
  visual weight, and pushes `close`/`more_vert` off the shared margins that §0e
  asserts. Entering selection mode should swap the header's *contents* without the
  page appearing to gain a new surface.
- **Row dividers are unaffected by selection.** The hairline belongs to the
  **list**, not the row, and every row boundary stays marked while selection mode
  is active — a selected row's fill must not silently delete the list's rhythm.
  In practice that means: **the hairline is always drawn** at every row boundary,
  selected or not (M3's divider is a list-level `outlineVariant` 1dp element and
  selection never removes it; the fill sits on the row's content box, so the
  hairline is never inside it). A boundary with **no** marker, or a hairline
  dropped under one filled row while its neighbour keeps one, leaves a ragged,
  gap-toothed list whose rhythm changes as the user selects, which reads as a
  rendering fault.
- **The hairline is an M3 *inset* divider.** M3 reserves full-width dividers for
  separating larger, unrelated sections and uses **inset** dividers for related
  items within a section — which is what task rows are. So the line is indented
  by the row's own **14dp padding on both sides** (the edge the section label and
  the row text start on); its box is still the row's full width. Indented, it
  never meets the **rounded corners** of a hover / selected fill, so a fill and
  its hairline no longer read as one clipped shape. It is drawn in every state —
  the rhythm rule above is unchanged; only the line's extent is.
- **Mark complete stays in the overflow — settled, don't revisit.** It looks like
  the primary bulk action, but reaching selection mode already costs one tap per
  row, which is the same work as ticking each row: bulk-completing an arbitrary
  handful saves nothing. The case that *does* pay — "complete everything here" — is
  **Select all → Mark complete**, two items in the same menu. The surfaced slots go
  to the actions with no worthwhile per-row equivalent: reschedule, move list, flag.
- **After a bulk action applies**, selection clears and the bar reverts to
  normal; each affected row then follows its **own** existing
  transition/regrouping rule (§today grouping, §completed tasks, §task
  creation flow's row-collapse) exactly as if it had been edited one at a
  time — bulk apply is a batch of ordinary single-task edits, not a special
  animation case.
- **FAB is hidden while selecting** (nothing to add mid-bulk-edit); it
  returns when selection clears.
- Bulk **move to list** behaves exactly like the existing single-task “Move
  to…” action, repeated per task — no partial-failure UI for v1.

### lists screen

The **Lists** screen has two content groups: **smart lists** (derived, never
user-created) and the user's **task lists**.

**Smart-list criteria.** A smart list earns permanent space only if it is (1)
**derived & cross-list** (auto-populated across every list), (2)
**attention/action-oriented** — answers “what needs me now/soon?”, not “let me
browse a category”, (3) **returned to often**, and (4) **not already a top-level
destination** (no duplication). The set is **Overdue · Upcoming · Flagged** —
each covers a distinct axis (past-due / future / priority):

- **Overdue** — `error` glyph; pure triage (“what did I miss?”).

**Smart lists show active tasks only — no COMPLETED section.** A completed task
is, by definition, no longer overdue / upcoming / flagged, so the smart-list
detail pane has **no COMPLETED · N disclosure** and its meta line is the active
count alone (“6 active”, never “6 active · 459 completed”). Completed history
is reached from the *user list* views (§completed tasks) — an attention view
never accumulates it.
- **Upcoming** — `onSurfaceVariant`; glyph `event_upcoming` (calendar-forward,
  **never** an arrow/swap shape — that reads as the banned recurrence icon).
- **Flagged** — `onSurfaceVariant` glyph; priority. **Not `error`**: Flagged
  aggregates all three priority levels, so borrowing the high-priority red
  would make two smart-list glyphs lie the same colour — `error` stays
  reserved for **Overdue**, the one loud entry. Inside the Flagged view each
  row's own flag carries its true priority colour.

**Today is *not* a smart list** — it's a top-level nav destination, so repeating
it here is duplication (this is also why it no longer gets a highlighted count).
**Recurring is *not* a smart list** — it's a browse/management view, not an
attention view, so it lives as a **filter**, not a standing entry. There is **no
permanent “Completed” smart list** (completed is reached via **Show completed**; a
“451 completed” tile is data slop).

- **Smart lists** are compact **rows** (leading glyph + label + plain count) in
  their own labelled section. Smart-list and user-list rows are both **navigation
  list rows** — see §navigation list rows for type, inset grid and selected-state
  treatment.
- **Task lists — rows by default, not cards.** A **card grid** (icon tile + name +
  “N tasks · N today”, wrapping **4-up** desktop / **2-up** compact) is only for a
  **small set (≲ 6)**; past that it becomes a wall of tiles and buries the smart
  lists, so the default is a **dense row list** (colour-tinted list tile + name +
  **active count**) that scrolls and scales to dozens. Cards may still front a
  small **pinned/favourites** strip above the rows.
- **Count badges are active/incomplete counts, shown consistently** — every list
  or none, never some-with / some-without, and never list *totals* (incl.
  completed). This is why the loose 197 / 234 / 451 counts read as noise. All
  counts are **plain numbers right-aligned to one shared trailing edge** (the M3
  drawer convention) — **no filled count pill** on any row, including Today
  (dropped: emphasis by colour/weight beats a container, and it never earned it).
  On the **selected row** (`secondaryContainer` fill) the badge must **lift its
  contrast** — `onSecondaryContainer` text (≈`#D4E8D8`), still a **plain number,
  never a chip/circle**, which would break the shared right-edge alignment.
- **“New list” always has an explicit entry point** on this screen — the last cell
  of the card grid (dashed `add` card) or the last row of the row list. The rail
  **FAB adds a task, not a list.**
- **Two-pane (≥840):** selecting a list shows its tasks in the detail pane with
  **ACTIVE** and **COMPLETED · N** sections (completed-tasks styling applies; the
  recurrence marker is the **`loop`** glyph, never swap-arrows/`repeat`). Entry follows
  the **no-auto-select** rule — empty detail until a list is tapped; the trailing
  list-colour dot must match the list's own colour. The detail **meta line is
  count-only** — “1 active · 1 completed” — never the CalDAV account / provider
  name (that string leaking in is a bug). Tapping a **task** in that pane opens
  task detail in the **side sheet** (§task detail presentation) — it
  never replaces the list pane, which must keep showing the list the rows in view
  belong to.

**Menus — one shared component, no per-menu metrics.** Every overflow/dropdown
(list overflow, Today/smart-list filter, any future menu) renders through **one
`AppMenu` shell + a fixed set of row primitives** — never a bespoke re-layout, so
menus cannot drift apart. The shell owns *all* invariants:

- surface `surfaceContainer`, shape **extra-small (4)** — the M3 menu default;
  **8dp top+bottom list padding** (M3 standard, and what keeps a full-width row's
  state layer off the corners — the corner-band bug), divider style, row height +
  inline padding, and the **`labelLarge` (14 · 500) row label** — the M3 menu-item
  type, not `bodyLarge`. The **sync popover is this same shell** (status header
  row, then action rows), not a separate surface. Its status header is a
  readout in **`bodyMedium` (14 · 400)** — the action labels' size, regular weight —
  wrapping to **three lines** with its glyph on the first, never an 11sp label cut
  to "Sync completed with warnin…";
- **anchoring** — menu top-right corner → the trigger's state-layer circle (see
  above), opens **below** the trigger, never over it;
- a fixed-width **leading slot** and fixed-width **trailing slot**, both
  centre-aligned and pinned to the same inline padding, so **every row's label
  starts on one x-axis** and **every trailing mark lands on one axis** regardless
  of the control's own width (align by slot, not content — same rule as count
  badges).

Row primitives (each consumes those slots): `MenuSection(label, trailingAction?)`
— the optional action is the "Clear" text button; `MenuCheckItem` (leading
checkbox toggle); `MenuRadioItem` (leading radio, single-select); `MenuActionItem`
(leading glyph, optional trailing indicator); `MenuFilterItem` (leading **colour
dot** identity + trailing **checkbox** state).

- **Trailing supporting text** is M3's menu trailing text (a shortcut, a time):
  `labelLarge` at weight 400 in `onSurfaceVariant`, **one line, never wrapped**.
  The trailing slot widens to fit it; a menu that uses it uses it on **every** row,
  so the texts still share one right edge. (The fixed 24dp slot is for marks —
  a check, a checkbox, a dot — not for text; text in it wrapped "13:00" onto two
  lines.)
- **Section labels are all-caps `labelSmall`** `onSurfaceVariant`, letter-spaced —
  one casing everywhere (`VIEW` / `SORT BY` / `FILTER BY LIST`); title-case
  ("Sort by") is a bug.
- **Two trailing-state treatments, never mixed within a row type:** a *checkable
  action* whose row is the affordance uses a **bare trailing `check`** (Hide
  list); a *multi-select set* whose rows toggle independently uses a **trailing
  checkbox** (Filter by list) so the empty box shows the affordance when off. Both
  use the **same primary-green** on-state and the **same trailing slot**.
- **Leading-control patterns** (from the VIEW/management split, above) still hold
  and are enforced by picking the right primitive per row.

**List overflow menu (`more_vert`, detail header).** A user list's header carries
one `more_vert` that mixes the **view options** (§view options — Show completed,
Sort by) with a small set of **list-management** actions. M3 menu, surface
`surfaceContainer`, shape extra-small (4), section labels `labelSmall`
`onSurfaceVariant`, dividers between groups.

**Menu anchoring (all icon-button menus).** The menu **drops directly below its
trigger, edge-aligned to the button** — not covering it, no hardcoded offset:

- **Near-edge alignment (horizontal):** align the menu to the button edge on the
  side with less room. **Right-side trigger** (detail `more_vert`, the Today `...`
  at the right of its title): menu **right edge = button right edge**, grows
  down-**left**. **Left-side trigger** (the task `...`): menu **left edge = button
  left edge**, grows down-**right**. The menu must never overshoot *past* the
  button on its aligned side (the "too far right" bug).
- **Vertical:** top edge just below the button; **flip above** only if there's no
  room below.

In Flutter use **`MenuAnchor`** (or `showMenu` fed a `RelativeRect` built from the
button's global rect): right trigger → `alignment: topRight` / menu
`bottomRight`; left trigger → mirror. It auto-positions in the safe area. A
hardcoded corner/offset is the bug. (Dropping *below* rather than *over* the
trigger also means there's no state-layer sliver to clip — the earlier concern
disappears.)

For a **user list**, top to bottom:

- **View** — Show completed (checkable, `primary` when on) · Sort by (radio).
- — divider —
- **Edit list** (`edit`) — opens the **Edit list dialog** (below): name **and**
  colour in one sheet. A trailing colour dot previews the list's current colour.
  (Rename and List colour were previously two rows; they are merged — name and
  colour are both edits to the same list's identity, and one sheet lets the tile
  preview update live. This keeps the Management group to two rows.)
- **Hide list** — a **checkable** item (`visibility_off`), **local-only**: hiding
  is a *device* preference stored locally, **never synced** to CalDAV. Keep the
  menu row a **single line** (no “on this device only” subline — it unbalances the
  menu); the local-only nature is explained in **Settings → account → Hidden
  lists**, where it can be **unhidden**. A hidden list is removed from **everywhere in the app** (Lists, filter chips/menu, smart
  lists, task counts) **except Settings → account**, which shows a *Hidden lists*
  group where it can be **unhidden**. This is the *only* place a hidden list
  appears. Because it's local, hiding on one device does not hide it on another.
- **Hidden-list row anatomy: colour dot + name + `Unhide`.** The leading slot
  carries the **list's colour dot**, the same identity token the list wears
  everywhere else in the app — **not** a `visibility_off` glyph. A leading
  `visibility_off` in a group already titled *Hidden lists* states what the group
  header just said, and because `visibility_off` **is** the Hide action's icon it
  reads as a second, dead control sitting one row-width from the live **Unhide**
  one. Say the state once, in the header; leave the row to identify the list and
  offer the single action that changes it.

**Leading-control patterns (both groups).** The two groups use *different but
internally consistent* leading controls, and mixing them within a group is the
bug to avoid:

- **VIEW group** — rows are **live toggles**, so they **lead with a checkbox**
  (Show completed) or a radio (Sort by). State is the leading control itself.
- **Management group** — rows are **actions**, so they **all lead with a glyph**
  (`edit` · `visibility_off`) sharing one icon column. A *checkable*
  action (Hide list) keeps its **leading glyph** and shows its on-state as a
  **trailing `check`** — **never** a leading checkbox, which would break the glyph
  column and strand its semantic icon on the right.
- **Trailing indicators align by a shared fixed-width slot**, centre-aligned,
  right-edge pinned to the menu's inline padding — so a small **colour dot** and a
  full-size **`check`/glyph** land on the *same axis* regardless of their differing
  widths (align by slot, not by content width — same rule as the count badges).

**Deliberately excluded from v1:** no email-forwarding address, no share/export,
**no Delete list** in this menu. (Deletion, if ever added, is a destructive
`error` item behind a confirm dialog — out of scope now.) **Smart lists**
(Today/Upcoming/Flagged) get **only the View group** — they can't be renamed,
recoloured, or hidden.

### edit list dialog

One sheet edits a user list's **name and colour** together (opened from **Edit
list** in the overflow menu). It follows the shared **picker** anatomy — surface
`surfaceContainerHigh` (the M3 dialog container), shape extra-large (28), leading role-tinted `edit` glyph +
`titleLarge` “Edit list”, footer text `Cancel` left / filled `Save` right; a
`Dialog` on medium/expanded, a bottom sheet on compact.

- **Live preview tile.** Left of the name field sits the list's **icon tile**
  (medium/12, `list_alt`, container tint + accent glyph — the exact sidebar tile).
  It repaints **immediately** as the user types the name or taps a colour, so the
  result is visible before Save.
- **Name** — one M3 filled text field (fill `surfaceContainerHighest`, top corners 4,
  `primary` active indicator on focus), seeded with the current name, selected.
  Enter submits.
- **Colour** — a `COLOUR` `labelSmall` header over a grid of **swatches shown as
  the true tile preview** (container tint + accent `list_alt`), **not** bright
  dots. The set is a **curated ~10 M3 container hues** (each a container/accent
  pair from a tonal palette, following the same tone-30 / tone-80 mapping as the
  seed scheme, so every option is theme-consistent). The **selected** swatch
  carries the shared picker selection treatment — a 2px `primary` ring. Icons here
  use **`list_alt`**, matching the list tiles everywhere else (never a different
  list glyph — one icon per concept).
- **Custom colour.** The grid's **last cell** is a **custom** entry — a `colorize`
  glyph over a thin conic-gradient ring. Selecting it reveals an **inline hue
  slider running the full spectrum** — the user is free to pick **any colour they
  like**; that raw choice is what we store and sync (see **storage** below). What
  the user *sees in-app* is the **locally muted** result: the raw colour is mapped
  to the scheme's tones (container ≈ tone 30, accent ≈ tone 80) so it sits quietly
  beside the seed-derived lists rather than as a saturated block. The muting is a
  **display transform, not stored data**, and is governed by a **“Mute list
  colours to theme” setting** (default **on**; *not yet implemented*) — with it
  **off**, the raw chosen colour renders as-is. Light mode maps to its own tones.
  A short line under the slider states the muting (“Toned to match your theme”) so
  the softened result doesn't read as a bug, and the **live preview tile + thumb**
  repaint to the muted result as the user drags.
- **Save** writes the name and the **raw chosen colour**; the tile + trailing dot
  render the muted (or, with the setting off, raw) result wherever the list
  appears.

#### custom-colour tonal mapping

**Standards first — store raw, mute on render.** The user may pick **any colour**
on the full hue spectrum. The **raw chosen colour is the source of truth**: it is
written to **CalDAV** as the list's colour (RFC 7986 `COLOR` / the Apple
calendar-colour hex) so it round-trips correctly with every other CalDAV client.
We **never** persist a muted/derived value, and **never** overwrite the user's
colour with our tone-mapped one.

The **muting is a purely local render transform**, applied when we paint the tile
and dot — gated by the **“Mute list colours to theme” setting** (default on, *to
be implemented*). With it **off**, we render the stored colour directly (still
placed on the correct tonal *tone* for legibility, but at its own chroma). With
it **on**, we map the stored colour's **hue** through the scheme's fixed tones
via **HCT** (not HSL/hex lerp), per mode:

| role | dark tone | light tone |
|------|-----------|------------|
| container (tile fill) | **30** | **90** |
| accent (glyph · dot) | **80** | **40** |
| on-container (text, if any) | **90** | **10** |

**Chroma clamp (the muting).** `C_container = min(sourceChroma, 16)` — the
reduced container chroma the seed scheme already uses; `C_accent =
min(sourceChroma, 36)`. HCT auto-reduces chroma when a (hue, tone) can't hold it
— **accept the returned value**, never force it, so nothing clips out of gamut.
The yellow–green band clamps hardest; that's expected.

**Storage & re-derivation.** Persist the **raw colour** (curated swatches persist
the raw hex of their source hue too, *not* a palette key — so the list is
self-describing over CalDAV and readable by other clients). At **render** time a
single `tileColorsFor(list, brightness, muteToTheme)` reads that stored colour
and returns the container/accent pair — muted or raw per the setting, re-derived
on every light/dark switch. Curated and custom therefore share one code path;
the only difference is whether the raw value came from a swatch or the slider.

**Contrast.** With muting **on**, accent-on-container clears **≥ 3:1** in both
modes across all hues by construction (tone-80-on-30 / 40-on-90). With muting
**off** the raw colour may not — so even in raw mode we keep the *glyph/dot* on a
legible tone and only let the raw **hue+chroma** through, rather than painting an
arbitrary hex on an arbitrary hex. The 9px trailing dot must stay legible on
`surface` in both modes.

### first run

Three steps, one thing at a time: **welcome → connect a server → reminders**.

- **Welcome.** Wordmark, a `titleLarge` `onSurfaceVariant` tagline (theme line
  height — no override), three `bodyLarge` feature rows, the filled CTA and one
  `bodyMedium` footnote. Feature icons anchor to their label's **first line**.
  The wordmark is drawn **start-aligned** (`alignContentStart`): its box has
  ~15dp of empty space left of the ring, so the ring would otherwise sit inboard
  of the text column it heads.
- **Connect.** Only the server card. Settings such as Periodic refresh keep
  their defaults (30 min) and are changed in **Settings → Accounts** — asking
  about sync cadence before an account exists is a second thing at once. The
  credentials sit in an `AutofillGroup` so the platform password manager offers
  to save them; helper text wraps (never ellipsised).
- **Connected.** The page title becomes **Account connected**. The account is
  drawn as its **Settings row** — `surfaceContainer` card, teal
  `tertiaryContainer` + `account_circle` identity tile, `titleLarge` name, host,
  and one `cloud_done` status line ("Connected · 8 task lists"). No status pill:
  a `primary` stadium is a filled button's shape and reads as tappable, and no
  `primaryContainer` slab (a success banner is louder than *calm*, and
  `onSurfaceVariant` on it is 3.6:1). The **Task reminders** card is the
  Settings card (same title, icon anchor and copy). **Continue** is the page's
  action, below the cards — not inside the reminders card. The back arrow is
  removed once the account is saved; Continue is the only way on.
- **The OS shows the product name** in the permission prompt and under the
  home-screen icon: **orlin tasks** on iOS (`CFBundleDisplayName`,
  `CFBundleName`) and Android (`android:label`), as on macOS and Windows (the
  Store `DisplayName`, which must equal the Partner Center reservation — also
  lowercase — plus the binary's `ProductName` / `FileDescription` and the winget
  `PackageName`).

### settings

Settings follows the same adaptive list-detail rule as Today and Lists. On
**compact and medium** it is **single-pane**: the Settings index fills the
content area, and selecting a section pushes that section as its own full-width
sub-page with a back-arrow app bar. On **expanded and larger** it is
**two-pane**: a left **sub-nav list** (width ~300) and a right **content pane** of
grouped cards.

- **Sections & order (pinned):** **Accounts** (`account_circle`) · **Appearance**
  (`palette`) · **Tasks** (`checklist`) · **Notifications** (`notifications`) ·
  **About** (`info`). One
  glyph per section. Sub-nav rows are **navigation list rows** (§navigation list
  rows — `labelLarge` 14·500, sharing one type + inset grid with the Lists
  screen's rows, so neither screen reads smaller than the other); the selected
  sub-nav row uses the `secondaryContainer`
  active fill + `onSecondaryContainer`, others `onSurfaceVariant`. The selected
  row's **icon is the filled (`FILL 1`) glyph**, unselected rows outlined
  (`FILL 0`) — same FILL-axis rule as the primary rail, icon name unchanged
  between states. Sync is **not**
  its own row — it lives inside Accounts (its canonical home).
- **Pane anatomy.** Each pane opens with a `headlineSmall`/`headlineMedium` title
  + one `bodyMedium` `onSurfaceVariant` supporting line, then **group cards**:
  `surfaceContainer`-family fill, shape **medium (12)** — same card token as the
  rest of the app — padding **24**, header =
  role-tinted **leading icon + `titleLarge` + supporting `bodySmall`**. A
  page-level primary action (e.g. **Add account**) is a filled button top-right of
  the title row on windows with a detail pane. On compact and medium windows the
  pinned top app bar holds icon actions only, so it is a button in the page
  after the account cards (tonal; filled when there is no account yet). **Cards span the full content-pane width** (title, cards and
  page-action all share the pane's left/right margins) up to **Large**; at
  **Extra-large (≥ 1600)** the content's trailing edge **freezes** and the surplus
  becomes right margin (see *layout — breakpoints & content width*). **No narrow
  content cap below Extra-large** — don't re-introduce an 820/720 cap that makes
  Settings read narrower than the rest of the app. **Supporting paragraphs still
  get a readable measure (~72–80ch)**: the no-cap rule governs the layout grid
  (controls, cards, rows), not sentences — a 110-character line running the full
  width of a wide window is a typography bug, not compliance. **The measure covers
  every run of prose, not just standalone info cards** — a card header's supporting
  line, a section's explanatory sentence and a field's helper text are all
  sentences and all wrap at the same measure. A 170-character supporting line under
  a card title is the same bug as a 110-character paragraph.
- **One content column per card — the header block indents, nothing else does.**
  A card has exactly **two** left edges, and they are not negotiable per element:
  the **header block** (leading icon + `titleLarge` + its supporting `bodySmall`)
  indents **together** under the icon, and **everything below it** — segmented
  buttons, switches, fields, rows, section sub-labels **and any trailing helper
  or footnote prose** — sits on the **card's padding edge (24)**. Three left
  edges in one card (icon indent for the description, padding edge for the
  controls, a third for the footnote) is the most common settings-layout bug and
  it is what reads as "mis-aligned" even when every element is individually
  correct. Helper text that explains a *control* is not part of the header block
  and never inherits the icon indent.
- **Prose never sits below the action it qualifies.** A card's explanatory
  footnote goes **directly under the content it explains and above the button**;
  the primary action (Save, Reconnect) is the **last element in the card**. A
  right-aligned button stranded between two left-aligned paragraphs breaks the
  reading order and leaves the button looking mis-set against both.
- **Card-header icon treatment.** A **settings-group** header (Periodic refresh,
  Theme, Date & time, Task reminders, Mute…) leads with a **bare role-tinted
  icon — no filled tile.** A **filled icon tile** is reserved for rows that
  represent an **entity/identity** — the **account** rows (teal `tertiaryContainer`
  + `account_circle`) and the **About** app row. Don't put a filled tile behind a
  settings-group glyph; it makes a utility card look like an account.
- **One title size and one icon anchor per page.** Every settings-group header on
  a page is the **same `titleLarge`** — an "info" card (Permission & platform
  behaviour) is still a group header, not a demoted variant, and its supporting
  line is the same `bodySmall` as its neighbours'. The header icon is **anchored
  to the title's line box** in every card — never centred against the
  title+supporting block in some cards and aligned to the title cap in others.
  Mixed title sizes and drifting icon baselines down one scroll read as three
  different components doing the same job.
- **Controls are standard M3, matched to the choice type.** A **binary** setting
  is a `Switch` (M3 defaults: track `primary` on / `surfaceContainerHighest` +
  `outline` border off). A small
  **exclusive** choice (2–5 options) is a **segmented button** — selected segment
  `secondaryContainer` + leading `check`, `outline` (`#8A938A`) border. Larger/longer option
  sets use a `Select`/menu. Never hand-roll a custom pill for these.
  **Segmented buttons are content-sized**: the group sizes to its segments (equal
  width *within* the group) and is **never stretched to the card's full width** —
  a full-width segmented button in one card beside a content-sized one in the next
  is the bug. **A label is never scaled down to fit.** Where the segments'
  natural width (widest label, measured at the current text scale, plus each
  segment's padding and check) exceeds the space, the choice becomes a filled
  **menu** field instead — Periodic refresh's five intervals and Default
  reminder time's four do this at phone width. A `FittedBox` around a segment
  label shrinks only the selected one (the check takes its room), so one label
  reads smaller than its neighbours, and it ignores the system text size. A
  label is never wrapped either: "At due time" wrapped beside its check became a
  three-line column taller than its neighbours. Menu fields take the full
  width and ellipsize a long value rather than overflowing.
- **One save model: settings apply as soon as they change.** A switch, segment,
  menu or picked time takes effect immediately, with no Save button and no
  "Saved." snackbar — the control showing its new value is the confirmation
  (M3; *Calm*). Mixing models on one page (a menu that saves itself above
  rows that wait for a Save button) leaves the user unsure what has been kept.
  A value that fails validation stays on screen, marked with the `error` role
  and unsaved, until it is fixed. The exception is a typed edit with an
  explicit button (account **Save name**, **Reconnect**): the button is the
  commit, and its "Saved." snackbar confirms a change the user can't otherwise
  see happen.
- **Dependent controls dim & disable under their master.** When a master toggle is
  **off** (e.g. Notifications → *Task reminders*), the cards it governs (Default
  reminder time, platform behaviour) drop to a **disabled** state (reduced opacity,
  non-interactive) rather than vanishing — the structure stays legible.
- **Destructive actions** (Remove account, Clear logs) are `error`-coloured and, for
  data loss, sit **behind a confirm dialog** — never a bare one-tap.

#### destructive confirm dialog

Use the standard M3 **alert dialog** (surface `surfaceContainerHigh`, shape
XL/28, scrim behind) for Remove account, Clear logs and deleting one or more
tasks. Allow the question and body to scroll when space is limited.

- **Optional hero icon** — a centered role-tinted `delete` (`error`) above the
  title strengthens the destructive signal; use it for the heaviest actions.
- **Title** (`headlineSmall`) poses the question plainly — “Remove this account?”
- **Body** (`bodyMedium`, `onSurfaceVariant`) describes what happens on the
  device and on the server. For account removal, reassure people that
  server tasks remain. For task deletion, explain that the deletion syncs
  to the server and cannot be undone.
- **Actions.** With the **centered hero composition** (icon + title + body all
  centered), the buttons are **centered too**, 12dp apart — **Cancel** (text,
  `primary`) then the **filled `error`** confirm (`onError` label; solid, not the
  soft `errorContainer` tonal). Keep the whole dialog center-composed — don't mix
  centered content with right-aligned buttons (reads unbalanced at the narrow
  confirm width). The confirm label restates the verb (“Remove account”), never a
  bare “OK”.
- **Dismiss** on scrim tap / Esc = Cancel (the safe default); the confirm is never
  the default/auto-focused action.

**Accounts.** Canonical home for CalDAV accounts + live sync status.

- **One account = expanded; many = collapsed.** Accounts is a page you visit
  rarely, and most users have **one** account — so a single account renders
  **expanded by default** (header + reconnect/remove detail inline, no collapse
  affordance). With **2+ accounts**, each becomes an **M3 expandable card**
  (`ExpansionTile` pattern): a compact header with the reconnect/remove detail
  **collapsed by default**, so the list stays a scannable stack of rows. Expanding
  one may collapse the others (accordion) — only one open at a time.
- **Card header (collapsed row):** teal icon tile, name (`titleLarge`) + server
  host (`bodySmall`) + a **sync-status line** (`cloud_done` · relative time · N
  lists · N tasks, reusing the *sync & offline* glyph set), then the **enable
  `Switch`** and a rotating **`expand_more`/`expand_less`** chevron. The header is
  the tap target for expand; the **Switch stays on the collapsed header** and
  toggles enable **without** expanding (it owns its own hit area — M3-compliant, a
  trailing control on an expandable tile). A disabled account keeps its row (Switch
  off) — **sync paused, data retained**, not removed.
- **Header state layer: full-header, clipped, controls layered on top.** The
  expandable header is **one tap target spanning the whole header row** (leading
  tile + text + trailing area), with its hover/press state layer **clipped to the
  card's 12dp corners** (`Material(clipBehavior: Clip.antiAlias)` /
  `InkWell(customBorder: RoundedRectangleBorder(12))`). Make it **full-width and
  full-height of the padded row** — a sub-rectangle that hugs only the tile+text
  reads as a cramped band tight against the icon and meta line. Header padding is
  **≈ h24 / v18** so there's even space above the name and below the sync line.
  The **Switch and chevron sit on top** of the header ink as their own controls
  (own `onTap`/`onChanged`, own circular state layers) — do **not** try to carve
  them out of the header ink; their individual M3 halos are expected and correct
  (same as any Switch/IconButton). The chevron is an `IconButton` (contained
  circular state layer), not the full-width rectangle.
- **The expanded header has no resting background tint.** Header and detail share
  the **one card surface** (`surfaceContainer`); separate them with a **1px
  divider**, not a lighter header fill. A permanently lighter header band reads as
  a **stuck hover** — the header's only non-resting background is the transient
  hover/press state layer.
- **Expanded detail = one light section, not a second titled card.** Inside an
  expanded account the reconnect region is **not** re-introduced as a heavy
  `link` + `titleLarge` “Reconnect CalDAV account” header with its own supporting
  line — the account identity is already in the header directly above. Use a
  light **“Connection” section label** (`labelLarge`/`titleSmall`) + one
  `bodySmall` supporting line (“Update the account name or reconnect with a new
  password. All data stays stored locally and securely.”), then: **Name** (filled,
  editable — **Save name** appears only when the name changes), read-only **Server
  URL** (flat + `lock` + caption), **Password** (filled, with the **app-specific
  password hint** matching the add dialog), **Reconnect** (disabled until a
  password is entered), and the `error` **Remove account**. Field treatment is a
  deliberate convention: **editable = filled, read-only = flat + `lock`.**

- **Account role = tertiary (teal).** The account icon tile is `tertiaryContainer`
  (`#1E4D54`) with an `onTertiaryContainer` **`account_circle`** glyph — **not** the
  green `primary` used for lists/FAB. This is the one place the tertiary role
  surfaces in chrome. **Use `account_circle` for the account tile, never `cloud`**
  — `cloud`/`cloud_done`/`cloud_off` are reserved for the **sync-status** line, so
  the tile and the status glyph must not both be clouds (one icon per concept).
- **Account card:** teal icon tile, name (`titleLarge`) + server host
  (`bodySmall`), a **sync-status line** (`cloud_done` · relative time · N lists · N
  tasks) reusing the *sync & offline* glyph set, and an enable `Switch`.
- **The card states each sync fact once.** The header's sync-status line is the
  **only** place the last-sync time appears; do **not** repeat it further down as
  an absolute "Last sync: Today, 01:54" beside Reconnect. One fact in two formats
  in one card makes the reader check whether they disagree. The relative form
  ("Synced · 26 min ago") is canonical; the absolute timestamp belongs in that
  line's **tooltip**.
- **Flat and filled fields share one text column.** The read-only Server URL is
  flat by design (above), but "flat" changes only the **container** — its label,
  value and caption stay on the **same left text column** as the filled Name and
  Password fields above and below it. A read-only field whose text sits a few px
  left of its neighbours' reads as a rendering fault rather than a deliberate
  treatment, and it is the flat field — the one already carrying less structure —
  that can least afford to look misplaced.
- **Order: accounts first.** The account cards lead the page, then Add account
  (on a phone), then **Periodic refresh** — a setting about the accounts, not
  the page's subject.
- **Periodic refresh:** a segmented interval (Off · 5 · 15 · 30 · 60 min).
- **Reconnect card:** editable **Name** (filled field + Save), a **read-only
  Username** (same flat treatment and trailing `lock` as Server URL — the sign-in
  is part of the account's identity, so the user can always see which login an
  account uses), a **read-only Server
  URL** (no fill, trailing `lock`, caption "remove and re-add to move servers" —
  changing servers is a new account, not an edit; read-only values and captions
  wrap rather than ellipsize), a **Password** field with a
  `visibility` reveal toggle, a **Reconnect** button, and the `error` **Remove
  account** text button (confirm dialog).
- **Add-account dialog** (from the header button): standard M3 dialog — surface
  `surfaceContainerHigh`, shape XL (28), leading `add_link` + `titleLarge`, footer
  Cancel / filled **Connect**. Fields: **Server URL** (editable here — this is a
  new account), **Email/username**, **Password** (reveal toggle + an
  app-password hint), and an optional **Display name**. **Connect runs a live
  check** with three states: *idle* → *verifying* (button spinner, inputs locked)
  → *error* (inline, **field-scoped** message + `error` indicator on the offending
  field; button becomes **Try again**). **Nothing is persisted until the check
  passes**; on success the dialog closes and the new account card appears.

**Tasks.** Defaults for how new tasks are created — the one settings home for
task-creation behaviour, kept separate from Appearance (visual) and
Notifications (alerts).

- **Default list for new tasks** — a single-select row (current value as the
  supporting line, e.g. “Personal”) opening an M3 menu of the user's lists
  (colour dot + name, `MenuRadioItem`) topped by **“Last used (no default)”**,
  which restores the pre-existing behaviour of seeding the Add-task sheet with
  whichever list was used last. Setting a specific list makes the **FAB** (from
  Today, a smart list, or any context with no single list already in view) and
  the **quick-add row** (§quick add — same ambiguous-context case) seed that
  list instead; opening the sheet or quick-add from inside a specific list's
  own detail view always uses that list regardless of this setting — the open
  context wins. This is a **local, per-device preference**, not synced to
  CalDAV (same storage model as *Hide list*).
- **Quick-set times** — the three shortcut rows shown in the Schedule dialog's
  **Quick set** (Morning/Afternoon/Evening) get their own editable rows here:
  leading glyph matching the picker (`wb_twilight`/`wb_sunny`/`bedtime`),
  label, trailing current time (`bodyLarge` `onSurfaceVariant`, e.g. “09:00”).
  **The whole row is the target** (§interaction & state layers — one press target
  per row): tapping anywhere opens the same M3 time picker used for a task's own
  due time, and the trailing `edit` glyph is a static affordance, not a second
  button with its own ink.
  A picked time **applies immediately** (one save model, above).
  **Morning < Afternoon < Evening is enforced as each time is picked** (inline
  `error`-role validation text and an `error` outline on the row; the invalid
  set is not saved, and out-of-range stored times are flagged on open) so the
  three stay a meaningful, ordered set —
  and **each value must fall inside its own band** (Morning < 12:00 · Afternoon
  12:00–17:59 · Evening ≥ 18:00), because these are the times a **drag-and-drop
  onto a Today column assigns** (§today layout): a quick-set that sits outside
  its band would eject the task from the very group it was dropped into. This
  is purely about the picker's shortcut *values*; it is independent of,
  and never changes, **Today's fixed grouping thresholds** (Morning < 12:00 ·
  Afternoon 12:00–17:59 · Evening ≥ 18:00, §today grouping), which stay pinned
  regardless of what a user sets these shortcuts to. The card says so in plain
  words — “Today still splits the day at 12:00 and 18:00, whatever you choose
  here.” (times in the user's format) — never “grouping thresholds”.
- **Copy names the behaviour, not the component.** Default list's supporting
  line is “Where new tasks go when you're not viewing a single list.” — not
  “the FAB or quick-add”.

**Notifications.** Local reminders. **Task reminders** is the master `Switch`
(requests OS permission when enabled); **Default reminder time** is a segmented
control (At due time · 15 min · 1 hour · 1 day before), a **Remind me** menu
where it doesn't fit; **About notifications** is an info card + outlined **Send
test notification**. Its copy uses the full product name and says what to
expect: “orlin tasks may not appear in your system's notification settings
until its first notification arrives. Send a test to check that reminders reach
you.” — not “Permission and platform behaviour” (jargon that wraps on a phone). The lower two
cards **dim when Task reminders is off** (dependent-control rule above). The
master switch's supporting text explains that the user must allow notifications
in the system prompt. Wait for accept/deny without a countdown or app timeout;
the system owns that dialog, so do not add a competing confirmation dialog.
Copy describes user-visible behaviour without leaking internals, and stays
**OS-neutral** — say "your system" rather than naming one platform (or branch the
string per-platform at runtime); never hard-code "Windows" in shipped copy when
the app also runs on macOS/Linux.

**About.** App identity (`titleLarge` name, author, version) + **local diagnostic
logs** for bug reports: **View logs** (filled-tonal `secondaryContainer`), **Copy
logs** / **Clear logs** (outlined; Clear is destructive).

- **The name is the product name, in full — "orlin tasks".** About is where the
  app states its own identity, so it must match the window title, the installer
  and the store listing **exactly**; a shortened "orlin" here makes the user
  wonder which of the two names is the real one. If the word mark is ever
  shortened, it is shortened **everywhere or nowhere**.
- **The identity row leads with a filled tile** (the entity/identity exception to
  the bare-icon rule above) carrying the **orlin ring mark** — the app's own
  logo, not a generic `info` glyph. `info` is the *sub-nav* icon for the section;
  reusing it as the app's avatar leaves the product with no mark of its own on
  the one screen that is about the product.
- **The version is read from the installed build, never typed into the UI.**
  About shows `name+build` as the platform reports it (Info.plist, the Android
  package, the Windows exe's version resource), so a release built with a CI
  `--build-number` shows that number. A version that can't be read shows
  “Version unavailable”, never a stale constant. The licence page is Flutter's
  own (`showLicensePage`), regenerated at build time from every package compiled
  in plus the bundled fonts, so it cannot fall out of date; spell it “licences”
  to match its title in the app's English.
- **Identity metadata and the logs disclaimer are separate lines.** "Version
  0.1.0+1" belongs under the name with the author; "Logs stay on this device
  unless you copy them" is a property of the **logs**, so it sits with the log
  buttons. Joining them with a `·` makes one sentence out of two unrelated facts.
- **Clear logs is separated from Copy logs.** It is the destructive action in a
  row of benign ones — give it a gap (or push it to the row's trailing end) so a
  mis-aimed click on *Copy* can't land on *Clear*.
- **View logs** and **Copy logs** use the same redacted session entries.
  Keep request methods, response codes and timings useful for support.
  Omit account, list and task details, paths and raw server messages.

A **Legal** group card
lists **Privacy policy** (`open_in_new`) and **Open-source licences**
(`chevron_right`) — table-stakes for a privacy-first app. All copy stays plain (no
"cached", "queue", "CalDAV" jargon in body text).

#### appearance settings — the mute toggle

The muting is governed from **Settings → Appearance**, in a **List colours**
group card (`surfaceContainer` family, shape medium/12; header = role-tinted
`format_paint` + `titleLarge` + supporting `bodySmall`). The control is a single
M3 **`Switch`** (M3 defaults: track `primary` on / `surfaceContainerHighest` +
`outline` border off, `onPrimary` thumb, default state layers kept), **default
on**, stored as a **local device
preference** — same class as theme mode, **never synced** to CalDAV.

- **Name it for the transform, not the storage.** Title **"Mute list colours to
  theme"**; supporting text "Soften each list's colour to match your theme. Turn
  off to show the exact colour saved on your server. Your saved colours never
  change either way." (No "CalDAV" or "Material 3" in UI copy.) Avoid copy like "Use
  CalDAV list colours" — it implies **off** stops using them, when off simply
  shows them **raw**. Switch polarity: **on = muted**, never inverted.
- **Preview.** The card carries a small **raw → muted** example: the two
  swatches sit **butted edge-to-edge** (a 2px seam of the card fill between them)
  as one before/after chip — **left = the raw colour**, **right = the softened
  result** — with a single "Garden Club" name + one plain caption ("Your saved
  colour, softened to match your theme"). Butting them together makes the
  transformation directly comparable; do **not** spread them apart with an arrow
  and gap, and do **not** reverse the order (raw is always left → muted right,
  the direction the app transforms). Keep the caption plain — no "(off)/(on)" or
  "CalDAV" jargon.
- **Which sample to show.** Use a **fixed, built-in demo list**, *not* one of the
  user's real lists: a made-up name on a **deliberately saturated
  raw hue** (a bright red `≈#E8102E`) that visibly softens. This guarantees the
  before/after reads even when **no real list has a colour set**, when every list
  is already a muted curated swatch (raw ≈ muted, so a real sample would look
  broken), or when the user has no lists yet. It's illustrative, never
  data-bound — the demo hue is a constant, run through the same
  `tileColorsFor(demo, brightness, true)` for the muted side so the example stays
  truthful to the live algorithm and theme. **Pick a demo name that can't be
  mistaken for one of the user's own lists** — a plausible everyday name
  ("Garden Club", "Work", "Personal") collides sooner or later, and the moment it
  matches a real list the illustrative sample reads as data-bound: a user whose
  real *Garden Club* is **hidden** sees it apparently surfacing in Appearance,
  contradicting §hide list. Use an unmistakably generic sample ("Sample list") or
  mark it as an example in the caption.

### text fields

M3 filled style.

- fill `surfaceContainerHighest` (M3 filled-field container); shape: top corners
  4, square bottom
- bottom active indicator: `onSurfaceVariant` at rest (M3), `primary` on focus
- label `bodySmall` `onSurfaceVariant`; input `bodyLarge` `onSurface`

### pickers (date/time · recurrence · priority · list)

**Repeat and Due.** A task can stay undated until the person sets a repeat.
When there is no deadline, show an outlined calendar button **Due Today**
in the expanded frequency options. Let the person choose a different day.
For a weekly rule, show the first selected weekday on or after that day.
When editing a start-only series with a future all-day start, propose that
day instead of bringing the series forward. Use **Today**, **Tomorrow** and
**Yesterday** in the selected display zone, then the preferred numeric date
format. A calendar day stays on its own date. Version comparison still
labels an imported start as **Starts**.

- **Save** applies the repeat and proposed date together. **Cancel** leaves
  both alone. An existing deadline stays in **Due**, including its time.
  A date recognised in the title becomes an explicit Due selection when
  Repeat is saved. **Does not repeat** keeps the deadline.
- Show **Custom repeat** when the editor cannot represent an imported rule.
  Use the usual selected option with supporting text that explains the
  limitation. **Save** keeps the schedule and any missing deadline intact.
  Choosing a different option and saving opens the standard confirmation
  dialog with **Cancel** and **Replace** or **Remove**. Cancelling returns
  to the picker. Selecting **Custom repeat** again keeps the original rule.
  The detail field and chip use the same label. The row tooltip reads
  **Repeats on a custom schedule**.
- **Clear date** on a repeating task opens the standard destructive confirm
  dialog. Ask **Remove due date and repeat?** and explain the effect on
  other devices after sync. Offer **Cancel** and **Remove both**. For a
  selection, count only tasks with dates and leave undated tasks alone.
- The checkbox completes the displayed occurrence. Keep the usual completion
  animation. In the list, show the finished task under **Completed** and
  the next task unchecked with its new due date. A filtered view only
  shows the next date if it still belongs there. The last occurrence
  stays in **Completed**. Reopening a separate history item leaves the
  active repeat alone. If the repeat cannot be advanced safely, restore
  the checkbox and explain the problem in the standard snackbar.
- At larger text sizes, give **Ends** its own line and let the menu items
  grow to fit their labels. Keep **Cancel** and **Save** visible while
  scrolling the options.

Full-screen `Dialog` on medium/expanded widths, `showModalBottomSheet` on
compact. Shared anatomy:

- surface `surfaceContainerHigh` (M3 dialog container); shape extra-large (28); title `titleLarge` with a
  leading role-tinted icon, task name beneath in `bodyMedium` `onSurfaceVariant`
- **No close `X`; the footer divider only while content scrolls under it.**
  Cancel is the dismiss (M3 uses one or the other). **The actions are pinned**:
  the header and body scroll inside the surface when they do not fit (a phone
  sheet, a phone on its side, a large text size) and Cancel / Save stay on
  screen, with a 1dp `outlineVariant` divider above them only while more content
  waits below. Padding is **24 on every side**; header → body 16, body → actions
  24, Cancel and Save 8 apart. Where the buttons cannot share one line they
  stack at the end (`OverflowBar`).
- **A picker lays out by its own width, not the window's**, and the surface
  (dialog or sheet) is chosen when it opens — so a picker opened before the
  phone rotates still fits after it. The Schedule picker puts the time column
  beside the calendar only when its content is ≥560dp wide. **New task / Edit task**
  follow the same header (leading `add_task` / `edit` glyph) and keep **Save
  disabled until there is a title**.
- **Option rows lead with the selection control** — a 40dp target sitting ≥12dp
  inside the row — then the tile, then the label. List rows are **plain** (no box
  or border; the tile keeps its list colour when selected); priority rows are the
  one **boxed** variant (§priority).
- selected calendar day / time field / chosen option uses `primary` (fill or
  2px border); radios use M3 defaults
- list options use the same **32dp coloured icon tile** as the Lists sidebar:
  the shared list-colour mapping supplies the container and `list_alt` accent,
  respecting light/dark mode and **Mute list colours to theme**. The tile keeps
  its list colour when selected; the row and radio retain the shared picker
  selection treatment. Lists without a saved colour keep their sidebar fallback
  colour, including when the picker is limited to the task's account.
- the calendar grid follows the **system locale's regional first day of the
  week** through Flutter's `MaterialLocalizations` (for example, Monday for
  `en_AU`, Sunday for `en_US`); rotate both the weekday headings and day-cell
  offset together — never hardcode Sunday-first
- footer follows the **dialog action button** rule above: text `Cancel` left,
  filled `Save` right; a destructive/utility action (e.g. "Clear date") sits far
  left as a text button
- **The Time switch row** (date picker, `allowDateOnly`): the switch drops M3's
  4dp side padding so its track ends on the content edge with the Quick set rows,
  keeps its 48dp target height, and is merged with the "Time" label into one
  semantic control; label → time boxes is 4dp below that 48dp row.
- **Seed the time field at the next 5-minute increment**, not the exact current
  minute. When opening the time picker on an empty task, the initial value rounds
  **up** to the next :05 (07:52 → **07:55**) — round *up*, never nearest, so a
  due-time never seeds in the past. This is only the *initial suggestion*; the
  picker still allows any minute (M3 governs the picker UI, not the seed value, so
  this is compliant). If a time is already set, seed with the existing value —
  don't re-round.
- **Quick-set means "that part of today".** In the date picker, Morning /
  Afternoon / Evening set the time and, when the selected date is **already in the
  past** (an overdue task), move the date to **today** too — an overdue time is
  never what a quick-set is asking for, and it is what the Today columns already do
  when a task is dropped into one. A future date is left alone.
- **The reminder picker says "N before", not a clock time — in one dropdown.** A
  reminder is almost always "some time before it's due", so the picker is a single
  `Remind me` dropdown (an M3 exposed dropdown, like Repeat → Ends): `No
  reminder`, `At due time`, `5 minutes`, `15 minutes`, `30 minutes`, `1 hour`,
  `2 hours`, `12 hours`, `1 day`, `2 days`, `1 week before` and `Custom date and
  time`. A line beneath states the moment the choice works out to ("Reminds you 16
  Oct, 12:45"). Twelve choices are too many for radio rows (M3 keeps a radio dialog
  to a handful), and a second dialog must never open on top of the first — so
  **Custom** reveals a date button and the hour / minute boxes **inline**, seeded
  from the time the previous choice gave. The Morning / Afternoon / Evening
  quick-set stays on the due-date picker only.
  The presets need a due *time*: with no due date, or a date-only one, the dropdown
  offers only `No reminder` and `Custom date and time` and says why in one line.
  **The last "before" choice is remembered** (a Tasks preference) and is what the
  dropdown starts on the next time a reminder is set on a task that has none; a
  task that already has a reminder starts on its own. The task detail's Reminder
  tile reads the same words ("15 minutes before", "At due time") and falls back to
  the actual date and time when the gap is not one a person would say.
- **A reminder follows its due date.** When the due date changes — in the detail
  pane, in a bulk Schedule, by dragging between Today columns or in the editor — a
  reminder that was at or before the old due time keeps its lead and moves by the
  same amount; a reminder *after* the due time was chosen on its own and stays put.
  With a date-only due, the reminder follows the due **day** and keeps its own time
  of day. The moved reminder is announced in the existing `Due …` snackbar
  ("Reminder moved with it") whose **Undo** restores the due date and the reminder
  together; a drag between columns stays silent, like every other drop. A **new**
  task is unchanged: setting a due date never adds a reminder.
  Clearing a one-off deadline keeps the reminder at its original date and
  time. If sync changes the reminder while Schedule is open or before Undo,
  keep the newer value and show the existing schedule change message.

### page header & top app bar

One shared component renders the header of **every** destination and pane — Today,
Lists (both panes), task detail (drawer and full-screen route), and Settings (both
panes). It is a component, not a per-screen layout: page titles that don't share a
baseline, and a `more_vert` that changes position between screens, are the
symptoms of forking it.

**Anatomy** (leading → trailing): **leading slot** (optional `arrow_back` /
`close`) · **title block** (`headlineMedium` + at most one `bodyMedium`
`onSurfaceVariant` supporting line) · **trailing action group**.

- **Fixed top offset and one shared title baseline, app-wide.** Every page title
  sits on the **same baseline** regardless of destination, pane, or whether the
  header has a leading icon — a pane whose header sits a few px lower than its
  neighbour's is a bug, not a nuance. The supporting line never shifts the title;
  it occupies reserved space below it. The title *block* may grow downward when a
  task-detail title wraps (§task detail presentation) — the baseline of its first
  line does not move.
- **The header is persistent — it is never scrolled out of view.** On windows
  with a detail pane (expanded and wider) only the content below it scrolls; on
  compact and medium windows the large title scrolls away under a pinned top app
  bar row (next rule), which keeps back, the actions and the page name on
  screen. Programmatic scrolling (scroll-anchoring to a selection,
  jumping to a group) moves the **list's** scroll position, never the page's: a
  screen that arrives with its title, supporting line, chip row and `more_vert`
  scrolled off the top has lost its identity and its overflow menu, and the first
  section label ends up jammed against the window edge with none of the header's
  top offset above it.
- **Collapsing header — every page on compact and medium windows.** On a
  phone a fixed header costs a large share of the screen (Today's title, date
  line and chips take ~170dp before the first task). Today, a list or smart
  list, and a Settings section are the **M3 large top app bar** instead: the
  row holding the back arrow (where there is one), sync and the page's
  trailing actions is **pinned**; the large title, supporting line and
  anything under them — Today's list chips included — scroll with the content.
  Changing the list filter after scrolling means returning to the top, as in
  any large-top-app-bar page; pinning the chips as well would save little
  space. **A top-level tab with no back arrow (Today) keeps its title in the
  pinned row**, beside sync and its actions, at exactly the place every other
  tab's title sits (Settings, Lists), with 8dp under the row; only the date
  line and chips scroll away. A separate action row above the title would cost
  ~36dp and make the title jump between tabs. Pages with a back arrow use the
  large title below the row; once the title has passed under the pinned row
  it reappears there in `titleLarge`, beside the back arrow, and the row takes
  `surfaceContainer` (M3's scrolled-under colour). **Only real scrolling
  collapses the bar:** content that fits on screen never collapses it, and
  neither does iOS's pull past the end of a list (bounce). The pinned row is M3's
  **64dp small top app bar** — 8dp above and below the 48dp row — so the
  collapsed title is centred in the band, not sat on its bottom edge, and the
  bar's colour continues up behind the status bar (one band to the top of the
  screen, never a lighter strip floating below a dark status bar). Every
  phone-width page with a back arrow uses the same 64dp row, scrolling or not,
  so the back arrow sits in one place app-wide. Back is therefore always
  reachable and the page always named — the intent of *the header is
  persistent*. The collapsed title is hidden from screen readers (the large one
  is still in the tree). A **bulk selection** replaces the pinned row with the
  contextual bar — close, “N selected”, then the selection actions; sync steps
  aside so the count has room. Expanded and wider windows keep the whole header
  fixed above their own scrolling list, which is what scroll-anchoring to a
  selection relies on. Scrolling inside the page (a chip row bringing its
  selected chip into view) moves only that inner scroll, never the page.
- **The supporting line is one short sentence.** It fits on one line at phone
  width at the default text size (“Task reminders on this device.”, not a
  sentence that ellipsizes mid-word); a larger text size wraps it to a second
  line rather than cutting it off.
- **All header controls align to the title's first line.** The leading icon
  (`close`/`arrow_back`), the title checkbox and the trailing action group share
  **one optical centre** — the first line of the title — so a wrapping title grows
  downward beneath a row of controls that does not move. Three controls on three
  centres a few px apart is the tell that each is being aligned to a different box
  (the title block's top, the checkbox's own line box, the header's padding).
  That centre is **optical, not the line box**: a `headlineMedium` line box centres
  on the cap height, but page titles are mostly lowercase ("Today", "Your lists"),
  so controls sharing the title's row drop **2dp** onto the x-height band.
  Task detail aligns its own controls to its wrapping title and takes no drop.
- **The supporting line sits 4dp below the title row** — inside its reserved 24dp
  row (the line is 20 tall), so the gap opens without moving anything below. A
  date line touching the title's descenders reads as one cramped block.
- **Reserved rows are minimums, never fixed heights.** The 40dp title row and the
  24dp supporting row are what the header occupies at the default text size; a
  larger system text size grows them. A fixed-height box clips the text inside
  it at the bottom, so "Today" draws as "Todav" and "Friday" as "Fridav" as soon
  as the user's text size is above default — the 24dp supporting row has no
  spare height at all.
- **The trailing group ends at the shared trailing margin** — the same margin the
  pane's rows and cards end at (§layout — content-width rule; the row hairline is
  inset 14dp inside it, §bulk selection).
  **The icon button's 40dp circle ends on that margin and the glyph is centred in
  it** (M3 standard). The state layer — hover, press, focus, the tint while its
  menu is open — must be **concentric with its glyph**: nudging the glyph toward
  the margin inside a fixed circle leaves the highlight lopsided around it (the
  glyph against one rim), which reads as misaligned however neatly the glyph meets
  the grid. The cost is accepted: the 24dp glyph box ends 8dp inside the margin
  (a `more_vert`'s dots ~17dp). A circle that overhangs the margin to put the
  glyph on it is not an option while the overhang lies outside the header's
  bounds — that strip would not react to hover or press. The 48dp target applies
  on **touch platforms** (Android, iOS) and extends invisibly beyond the circle;
  on desktop pointer platforms it shrink-wraps to the 40dp container — Flutter's
  own M3 default. Never shrink the 48dp target to make the arithmetic work.
- **“Shared” means one app-wide constant measured from the window's trailing edge —
  not each pane's own padding.** This is the failure mode: every pane can be
  correctly aligned to *its own* margin and the overflow button still moves,
  because Today's column area and a detail pane resolve different numbers. There
  is **one** horizontal content margin constant (`24`, §spacing) consumed by the
  header, the chip row, the rows/hairlines and the column boxes on **every**
  screen **and every size class** — the Compact/Medium stacked layouts included,
  where a row's trailing marker running closer to the window edge than the header
  does is the same bug in a narrower window.
- **`more_vert` is always the last item in the trailing group** — the single
  rightmost action, in every context. Its **screen position is fixed; only its
  contents vary.** A page-level primary action (e.g. **Add account**) sits to its
  left. This is what stops the overflow button jumping as the user moves between
  Today, a list and a task.
- **Dismiss and back are leading, never trailing.** An overlay drawer's `close`
  and a pushed route's `arrow_back` both take the **leading** slot (M3's
  navigation-icon position). Putting `close` in the trailing group displaces
  `more_vert` inboard and makes it move — the bug this rule exists to prevent.
- **Compact / Medium: the leading icon and the trailing actions share the top
  row**, with the title block below them (M3's medium top app bar). Never stack
  the leading icon on one row, the trailing actions on a second and the title on a
  third — two rows of chrome before any content strands both icons.
- **Expanded+:** the leading slot is usually empty (navigation is the rail plus the
  list pane), so the header is title block + trailing group on one row.
- **Header controls share one state-layer language.** Icon buttons and the title
  checkbox take the standard **circular 40dp** state layer; the **editable title**
  takes a **shape-small (8) rounded** layer with the text field's own padding
  (8dp on both sides and 4dp above and below). Even a short title fills its
  available slot. Hover, focus and click share that area, including the blank
  space after the text. Keep the checkbox and overflow menu independent.
  On touch platforms the title target is at least 48dp tall. All three use the
  same **8% hover** opacity, so no one control's affordance is heavier than the
  others': the title is the largest element on the surface, so an over-bright
  layer on it dominates the header. A state layer must not be clipped by the
  surface's own edge — give the leading control enough inset that its 40dp circle
  stays whole. Menus anchor per §menu anchoring.

### task detail presentation

One component, one host per size class, for **every** destination — Today, a smart
list, a user list, search.

| size class | host |
|------------|------|
| Compact · Medium (<840) | full-screen pushed route, `arrow_back` leading |
| Expanded and wider (≥840) | **right-anchored standard (coplanar) side sheet** |

- **The drawer is the only expanded-width host.** A detail pane is never
  *replaced* by task detail to render a third navigation level — that leaves the
  list pane describing something that is no longer on screen, with no way back.
  The list stays visible and truthful beneath the drawer.
- **The drawer is a standard side sheet, not a modal one.** M3 gives side sheets
  two forms — *modal* (scrim, outside click dismisses, for small windows) and
  *standard* (sits beside the content, which stays interactive; the *coplanar*
  variant resizes that content). At Expanded+ the app uses the standard/coplanar
  form: **no scrim over the list or the rail, no focus trap**, and everything
  beside the sheet stays live — row checkboxes complete tasks, another row swaps
  the sheet's task, the rail navigates (which clears the selection). Dismiss is
  the explicit `close` control or **Esc** (opening the sheet moves keyboard focus
  into it; Tab still travels the whole window). A click on blank list space does
  **not** dismiss it. The modal form belongs to Compact/Medium, which here is the
  full-screen route.
- **One rhythm inside the sheet.** The content inset is the app's **24dp margin on
  the leading, trailing and bottom edges** (the leading `close` button's 48dp
  target is pulled out by 12 so its glyph lands on that edge — a bigger leading
  inset than trailing reads as lopsided). The header reserves **no supporting-line
  row** (task detail never has one). Below it: **12dp between the metadata
  tiles** and **16dp before Notes**. The Notes label and text share the tiles'
  **18dp inset** so they line up with the glyphs.
- **Read, select and edit Notes in place.** Use one filled multiline field.
  Keep **Notes** above the text and show **Add notes** when empty. The field
  grows to fit the full note and the detail pane handles scrolling. Focus
  highlights the field while the label, type size, line breaks and height stay
  in place. A click places the caret at the pointer. A drag selects just that
  range, even on the first interaction. Keep native selection and copy commands.
  Enter inserts a newline. Save changed text on focus loss. Selecting or
  copying text alone leaves the task unchanged.
- **Imported starts and durations.** Show **Starts** below the metadata
  tiles using the notes inset and the app's date and time preferences.
  A start alone leaves **Due** empty. With a duration, label the calculated
  end **Due (from duration)** and explain that changing the deadline
  replaces the duration. Open Schedule on the calculated end, hide
  **Clear date** for that end and preserve an unchanged value. In
  **Compare versions** show both schedules and explain which one survives
  when they differ.
- **Attachments appear only when present.** After Priority, use the same
  metadata tile with `attach_file`, the label **Attachments** and a file count.
  Open the shared dialog or compact sheet with the task title, a scrolling
  file list and a pinned **Close**. Show the file name or a numbered fallback.
  For linked files show only the host. Keep text previews collapsed until
  **Preview text** is activated. **Hide preview** collapses the text again.
  Use `titleMedium` for file names and `bodySmall` in `onSurfaceVariant`
  for metadata. Warn about unencrypted HTTP before the action.
  Group the text buttons on the trailing edge, aligned with **Close**.
  Keep **Save** for embedded files and **Download** for links in the last
  position. **Preview text**, **Hide preview** or **Cancel** precedes it.
  Leave 8dp between actions and wrap them when space is limited.
  Open the system save dialog only on request. Disable transfer buttons
  while busy and offer **Cancel** during the download. Keep button labels
  fixed. Show **Downloading…**, **Saving…** and **File saved.** as
  `bodyMedium` supporting text beside the controls, centred vertically
  when they share a line. Below 320dp of content width at default text
  size, put feedback on its own line aligned with the file name. Increase
  that threshold with the label text scale. Give errors a full line in
  `error`. Keep feedback above any expanded preview. Include the filename
  in each action's accessible label and in live announcements. Keep the
  viewer open on cancellation and never launch a saved file automatically.
  In **Compare versions**, let users inspect each copy's files and state
  which attachments **Keep my changes** will use.
- **The content behind re-fits; it is never occluded.** The drawer's width is
  subtracted from the pane's available width, and everything behind it re-lays out
  against that **effective width** using the **same rules it already applies to a
  window resize** — no drawer-specific layout. A row list narrows and its titles
  ellipsis at the new edge; Today recomputes its **column count** from the
  effective width exactly as it would if the window were dragged narrower, so a
  window with room for three columns beside the drawer keeps three, and one
  without collapses to the single stacked list — the Compact layout, reached by
  the existing rule rather than a special case. Closing the drawer restores the
  full width the same way.
- **Nothing is half-visible.** A trailing marker (flag, list dot) or a title that
  disappears under the drawer is a bug: the user can't read what they're working
  beside. Losing a whole column to a narrower effective width is fine — the
  remaining columns are complete; losing half of every row is not.
- **The selected row stays visible across the re-flow, by scroll position — never
  by hiding the rest.** Because the layout responds, the task being edited can
  move (a task tapped in a trailing column may land further down a stacked list).
  When the groups collapse into one stacked list, **scroll-anchor to the selected
  task's group** so that group's header sits at the top of the **list** — the page
  header stays exactly where it is (§page header: the header never scrolls away) —
  with the selected row beneath it, state layer intact. The user lands looking at the group
  they clicked from; the other groups are still there, one scroll away. **Clamp to
  the container's natural scroll extent** — never add over-scroll padding to force
  a late group to the very top; a trailing group simply scrolls as far as it can,
  the same as any list. Inventing empty space below the last row to satisfy the
  anchor trades one cosmetic problem for a larger one. On close,
  only the width changes back — the content never re-appears.
- **Do not filter the view down to the group that was clicked.** Showing only the
  tapped group would put the same task on screen, but at a cost the scroll
  approach avoids: opening a detail view would silently **remove** the rest of
  Today (a content change caused by opening a sheet that is meant to sit
  beside the content), content would appear and disappear twice per edit, it would apply only
  when the columns happen to collapse — a special case inside a special case — and
  it has no equivalent on Lists or in the already-stacked Compact layout, so the
  one behaviour we just unified would fork again.
- The drawer's own header follows §page header — leading `close`, trailing
  `more_vert` — so the overflow button sits at the **same x** it did on the host
  screen.
- **The detail title never truncates.** This is the one surface where the full
  text must be readable — §task item justifies ellipsis-truncating rows *because*
  "the full text is available in the task's own detail view", so a truncated
  detail title leaves it available nowhere. The title is **`headlineMedium` (28)**
  — the same role every other page title uses — and wraps to **up to three lines**,
  growing the header; only past that does it ellipsis. `displaySmall` (36) was
  pinned when task detail was full-screen only; in a ≈580dp drawer it fits ≈30
  characters a line, so ordinary task titles wrapped as a matter of course. The
  title block's height is the one part of §page header allowed to vary.
- **The title uses the full available width.** In a drawer reserve the trailing
  menu slot on **line 1 only**. The following lines use the full width inside
  the title padding. When the menu sits above the title, every line gets that
  full width.
- Content is identical in both hosts — **do not fork task detail.** Only the
  container changes.

### selection scope

**Selection is per-destination and cleared on navigation.** The selected task (and
the selected list) belong to the destination the selection was made in; leaving
that destination clears it.

- Arriving at a destination shows **no selection** — the **no-auto-select** rule
  (§lists screen) governs arrival, not just first run. A task edited on Lists must
  not reappear in Today's drawer, and especially not when that task isn't part of
  Today.
- A selection that is no longer valid in its own destination (its task completed
  out of the view, its list hidden) closes rather than persisting against nothing.

- **Pane content starts at the top offset at every size class.** A pane whose
  content is shorter than the viewport keeps its header at the shared top offset
  and leaves the space **below** it — it is never vertically centred. Centring a
  short settings pane at Compact/Medium strands the back arrow and title in the
  middle of an otherwise empty screen, breaks the shared baseline the rest of the
  app is aligned to, and moves the title every time the content length changes.
  Vertical centring is for **empty states** only (§empty states), where there is
  no header content to align.

### tooltips

One treatment for every tooltip in the app. Two different-looking tooltips on two
adjacent icons in the same header is the defect this section exists to prevent.

- **Always the M3 plain tooltip:** container `inverseSurface` (a **light** pill in
  this dark theme), text `inverseOnSurface` `bodySmall` (12), min height 24,
  padding ~8 horizontal / 4 vertical, shape extra-small (4), single line, never
  wrapping. A **dark** `surfaceContainer` tooltip is not an M3 plain tooltip — it
  reads as a floating panel and, on a dark background, as a rendering artefact.
  There is no second tooltip style; rich tooltips are not used.
- **One anchor per surface.** Every tooltip on the **same** row of controls opens
  on the **same side**. App-bar actions (including the sync glance when it lives
  there) open **below**; the rail glance opens to the **right** (§sync glance),
  because the rail has no room below. Never mix — one icon's tooltip above and its
  neighbour's below makes a deliberate system look accidental.
- **A trailing control's tooltip is right-aligned to it.** For the `more_vert` /
  options button at the right end of a header, the tooltip's **right edge sits on
  the button's right edge** (it grows leftwards) and it opens below, flipping above
  only when there is no room. Flutter's default — centred under the target, then
  shoved in from the window edge — leaves it visibly off the button it labels.
- **A control that opens a menu has no tooltip while the menu is open.** The menu
  opens in exactly the place the tooltip does (below the button), so a tooltip left
  up sits on top of the menu's first rows. It comes back when the menu closes.
- Rendered through the `Overlay` so no ancestor `ClipRect` can crop them.
- **Copy names the control, not its state:** "View options", "Sync now",
  "Add task". The **sync glance is the one exception** — its tooltip *is* the
  status readout ("Synced · just now"), because reading status without opening the
  menu is the whole point of a glance. Everywhere else, a tooltip that reports
  state instead of naming the action is wrong.
- Every icon-only control has one. An icon button with no tooltip is unlabelled
  for both new users and screen readers.

### layout — breakpoints & content width

orlin uses the standard **Material 3 window size classes** (width, in dp):

| size class | width (dp) | primary layout |
|------------|-----------|----------------|
| **Compact** | 0–599 | `NavigationBar`, single pane |
| **Medium** | 600–839 | `NavigationRail`, single pane |
| **Expanded** | 840–1199 | `NavigationRail` + two-pane list-detail |
| **Large** | 1200–1599 | as Expanded, content fills |
| **Extra-large** | **1600+** | content width **frozen**, right margin grows |

**Content-width rule (app-wide — settings panes, task detail, any content
column).** Through **Compact → Large (< 1600)** content **fills the pane to the
trailing margin** — controls, cards and rows extend **all the way to the right**
(the no-cap behaviour). At **Extra-large (≥ 1600)** the content's **trailing edge
freezes** at the position it reached at the top of Large: content stays
**left-anchored** and the **extra window width becomes right margin** — it is
**not** re-centred, and cards do **not** keep growing. Practically, cap the
content column at its ~1599-dp usable width — the window width at which the
trailing edge freezes, so the content itself is 1600 − 2 × 24 = **1552** dp (a
**single shared app constant**, not a per-screen number) — and let the surplus
fall to the right. This keeps line length
and control widths readable on ultra-wide displays while everything below Large
still uses the full pane.

> **Exception:** Today at Expanded+ does not use two-pane list-detail — see
> §today layout (expanded+) for its time-of-day column layout instead.

### navigation

- compact (`<600`): `NavigationBar`; `600–839`: `NavigationRail`; `≥840`:
  `NavigationRail` + two-pane list-detail
- backgrounds follow M3 defaults: rail `surface` (blends with the screen — the
  FAB and active pill anchor it), compact bar `surfaceContainer`; active
  indicator `secondaryContainer`;
  active icon/label `onSecondaryContainer`; inactive `onSurfaceVariant`
- icon: Outlined; **filled** (FILL 1) for the active destination, FILL 0 otherwise
- **Active indicator & state-layer shape = the icon pill, not the whole item.**
  The `secondaryContainer` active indicator is a **pill around the icon only**
  (M3: **56×32** on the rail; the compact `NavigationBar` indicator is **64×32**
  — Flutter's built-in default, don't override it), with the **text label sitting BELOW
  it, outside the pill** — never a tall rounded rectangle enclosing icon *and*
  label. The **hover / focus / press state layer takes that same icon-only pill
  shape** (rail) or the same width-32 pill (bar) — a state layer that wraps the
  label, or a rounded rect around the whole destination, is the bug. On the
  **selected** destination the resting `secondaryContainer` fill stays and the
  state layer paints on top of it (per *interaction & state layers*).
- The **FAB has no rail active indicator and no destination state-layer pill** —
  it is a FAB with its own container + ripple, sat at the top of the rail, and it
  **carries no text label** (only the three destinations are labelled).
- The footer **sync glance is an icon button → circular 40dp state layer**,
  deliberately **not** the destinations' pill (see *sync & offline status*); the
  two shapes are meant to differ, so don't unify them.
- **v1 tabs: Today · Lists · Settings.** Calendar is out of scope for v1
  (see ARCHITECTURE.md); add it between Today and Lists when it ships. Notes
  later, between Lists and Settings.

**Primary-navigation icon set (pinned).** One glyph per destination, identical
across every breakpoint (`NavigationBar` / `NavigationRail`) and every screen —
do not let these drift:

| destination | glyph | notes |
|-------------|-------|-------|
| Today | `today` | — |
| Lists | `list_alt` | same glyph as list tiles / Edit-list |
| Settings | `settings` | — |
| add (FAB) | `add` | FAB, **not** a destination — no text label |

- **Active vs inactive is the `FILL` axis, not a different icon.** The active
  destination is the **filled** glyph (`FILL 1`) on the `secondaryContainer`
  pill with `onSecondaryContainer`; inactive is the **outlined** glyph (`FILL 0`)
  with `onSurfaceVariant`, no pill. **Never** swap to a different icon name
  between states.
- **Keep every other axis identical across states** — same **size** (24px rail),
  same **`wght`**, same **`opsz`**. *Only* `FILL` changes. A filled glyph carries
  more ink than its outline, so it **optically reads slightly larger/heavier** at
  the same metrics — that's expected, do **not** shrink the active icon's
  font-size to compensate (that desyncs it from its neighbours). If the extra
  weight needs taming, the correct lever is **`GRAD` — nudge the active glyph to
  `GRAD -25`**, which trims visual weight without touching size.
- **The `settings` cog legitimately looks different filled vs outlined** — the
  outlined form has a hollow hub and finer teeth, the filled form is a solid cog.
  This is Material Symbols' intended `FILL`-axis redraw, **not** two glyphs; keep
  it. (This is why the active gear can read as a "different" icon — it isn't.)
- The FAB carries **no destination label**; only the three destinations are
  labelled. (A hover **tooltip** on the FAB is fine — it's the *persistent* label
  under the icon that's banned.)
- **Rail layout order.** Below the FAB, the top group is **Today · Lists**.
  **Settings is bottom-aligned** — pinned to the foot of the rail — and the
  **sync glance sits directly above Settings** in the footer (glance, then
  Settings as the very bottom item). Never cluster Settings with Today/Lists at
  the top. In the compact `NavigationBar` there is no footer slot: all three sit
  inline (**Today · Lists · Settings**) and sync status moves to the top-app-bar.

**Implementation notes (Flutter).** Use the stock M3 widgets — most rail bugs come
from custom `Container`/`InkWell` wrappers that should be deleted in favour of the
built-ins, which give the icon-only pill + state layer for free.

- **Rail** (`≥600`) — one `NavigationRail`, `minWidth: 80` (the M3 rail
  container width):
  - `useIndicator: true` (draws the icon-only pill — never hand-build it),
    `indicatorColor: colorScheme.secondaryContainer`,
    `indicatorShape: const StadiumBorder()`,
  - `labelType: NavigationRailLabelType.all` (label sits **below/outside** the
    pill automatically), background left at its default (`surface`),
  - destinations **Today · Lists · Settings**, each with `icon:` (fill 0) +
    `selectedIcon:` (fill 1):
    `NavigationRailDestination(icon: Icon(Symbols.today, fill: 0), selectedIcon: Icon(Symbols.today, fill: 1), label: Text('Today'))`
    — then `Symbols.list_alt`, `Symbols.settings`.
  - `leading:` `FloatingActionButton(child: Icon(Symbols.add))` — **no label**,
    not a destination, no indicator pill.
  - `trailing:` the sync glance as an **`IconButton`** (`iconSize: 20`,
    `tooltip:` for hover, `onPressed:` opens the popover) — it gets the **circular
    40dp** state layer for free; do **not** wrap it in a destination or give it a
    `StadiumBorder`.
- **Bar** (`<600`) — one `NavigationBar`, **64dp tall** (M3 Expressive's
  navigation bar height, set as `NavigationBarThemeData.height`; Flutter's 80dp
  default is the superseded baseline bar). On iPhone the 34pt home-indicator
  inset sits below it, and 80 + 34 left the labels floating high above the edge;
  never add platform-specific bars to fix that. Background left at its default
  (`surfaceContainer`),
  `indicatorColor: secondaryContainer`, `indicatorShape: const StadiumBorder()`,
  `labelBehavior: NavigationDestinationLabelBehavior.alwaysShow`, same three
  `NavigationDestination`s with icon/selectedIcon. FAB is the
  `Scaffold.floatingActionButton`, not a bar destination.
- **Icons** — `material_symbols_icons` package; vary **only** `fill` (0→1) between
  states, keep `weight`/`opticalSize`/size equal. Optional `grade: -25` on the
  selected icon if the filled cog reads heavy — never shrink its size.
- **Theme once, globally** — set `NavigationRailThemeData` +
  `NavigationBarThemeData` on `ThemeData` so indicator colour/shape and label
  behaviour can't drift per screen. Delete any custom hover colours; the M3 state
  layer (hover 8 / focus 10 / press 10 %) comes from the destinations.
- **Bottom-pinning Settings + the glance.** Only items in `destinations:` get the
  automatic indicator, so the footer group goes in the rail's **`trailing:`**
  slot wrapped to push it down:
  `trailing: Expanded(child: Align(alignment: Alignment.bottomCenter, child: Column(children: [syncGlanceIconButton, settingsItem])))`.
  A `trailing` Settings won't get the built-in pill, so **render its selected
  state by hand** — a `Material(shape: StadiumBorder(), color: selected ? colorScheme.secondaryContainer : Colors.transparent)`
  (56×32) behind the icon, filled glyph + `onSecondaryContainer` when selected —
  matching the real destinations. (If you'd rather avoid the manual selected
  state, the only compliant alternative is to keep **Settings as the last normal
  top destination**; do **not** leave it half-way, clustered at the top *and*
  styled as a destination while the mockups show it bottom-pinned.)

**List-detail: empty detail state, no auto-select.** On the two-pane layout
(`≥840`), a **task view** (Today, or a list's task→detail pane) shows the list
pane populated and the **task-detail pane empty** — never auto-select the first
task. Auto-selecting implies intent the user didn't express (risky next to the
`...` overflow / destructive actions) and fights the list's scan-and-decide
purpose.

- **The Lists screen auto-selects; task views don't.** Distinguish the two
  two-pane screens. The **Lists screen** (left = lists, right = that list's tasks)
  **auto-selects on entry** so the detail pane is never dead space: **restore the
  last-selected list, falling back to `Overdue` on a cold start** (first item,
  most action-oriented). The **task views** above keep **no-auto-select**. So the
  "empty detail pane on entry" rule is about *task detail*, **not** the Lists
  screen; its "Select a list" placeholder is now only the rare **zero-lists**
  fallback.

- **Three distinct empty states — same treatment, different copy.** All are
  centered in the *pane* (full height/width, not the viewport): a low-emphasis
  outlined glyph (~32px) + one line of `bodyLarge` `onSurfaceVariant`, surface
  `surface` `#0F1512`. Don't reuse one copy for any other:
  1. **No selection** (nothing chosen yet — the empty detail pane): glyph
     `task_alt`, "Nothing selected · Choose a task from the list to see its
     details, or add a new one."
  2. **Empty selection** (a list/smart-view *is* selected but has **0 active
     tasks**): **contextual, reassuring copy — never "Nothing selected"**. Two
     sub-cases by whether *completed* tasks exist:
     - **0 active AND 0 completed** (truly empty view): the **centered hero** —
       glyph + line, e.g. an empty user list → "No tasks in this list yet."
     - **0 active, has completed** (all done): **not** a centered hero (the pane
       isn't empty). **Top-anchored natural flow:** `ACTIVE · 0` with a modest
       reassuring line where the list would be ("Nothing overdue — you're all
       caught up"), then the **COMPLETED · N** disclosure directly **below it in
       normal flow**. **Opening it reveals the completed rows inline below the
       header** (completed styling, scrolls if long) — never bottom-pin the
       disclosure (it would push content off / force a reflow on expand).
  3. **Filtered empty** (a filter is active and matches nothing — e.g. Today
     filtered to a list with no tasks due): the centred hero again, glyph
     `filter_alt_off`, **one** `bodyLarge` line naming the filter ("No Garden tasks
     due today."), plus a single **Clear filter** action. The chip row stays
     visible with the filter still selected, so the cause is already on screen —
     do **not** spend two extra lines explaining what a filter is or what will
     happen if it's left on. One line, one action, same as every other empty state.
- **Selection only on tap (task views).** May persist the last selection within a
  session, but a fresh open of a *task view* starts with the detail pane empty.
  (The **Lists** screen is the exception above — it restores last ?? Overdue.)
- **Compact (`<600`):** the list is the whole screen; tapping pushes the detail
  as its own screen (back returns to the list) — no placeholder needed.
- **Exception — deep links.** Opening a specific task (notification, "edit" from
  elsewhere) is real intent: open with that task selected.

**Task-detail header — action placement.** The detail pane's top row follows the
**top-app-bar** convention: **leading = navigation only** (a back/close affordance
where one exists — on desktop two-pane there's often none, so the leading corner
stays **empty**; never park the overflow there), **trailing = actions**, in order
**primary action then overflow, overflow rightmost**: `[ ✓ Mark complete ] [ ⋮ ]`,
both on one baseline pinned to the pane's trailing edge. This makes the overflow a
**right-side trigger**, so its menu drops down-left per the anchoring rule —
consistent with the list `more_vert`. An overflow floating at top-left is the bug.

**Task overflow menu (`⋮`).** Renders through the shared `AppMenu`. A short flat
action list, no section label: **Duplicate** (`content_copy`) · **Move to…**
(`drive_file_move`, opens a list picker) · **Select** (`select_check_box`,
when selection is available) · — divider — · **Delete** (`delete`,
`error` red, rightmost-destructive). The **divider isolates the destructive
action** so Delete isn't flush with routine ones. **Delete always opens a confirm
dialog** ("Delete task? This can't be undone."), never inline. **No Share** in v1
(same call as the list menu — no share/export). Glyphs outlined (`FILL 0`).

### navigation list rows

The **Settings sub-nav** rows and the **Lists screen's** smart-list and user-list
rows are the same control — an M3 **navigation-drawer item** — and share one
treatment. Two different row metrics for the same-looking thing is what makes one
screen read as smaller or denser than the other.

- leading glyph **24dp** (M3 navigation-drawer icon) in its 32dp slot, in Settings
  and Lists alike — a 20dp glyph beside the same 14sp label reads as a
  different, lesser control.
- label **`labelLarge` (14 · 500)** — not `bodyLarge`; leading glyph or colour
  tile; optional trailing count as a plain right-aligned number (§lists screen),
  never a pill.
- **One inset grid per pane.** The row's **state-layer/fill box** defines the
  pane's content edges; the **section label** (`labelSmall`, all-caps) sits on the
  **row's inner padding** — the same inset as the row's leading control (icon or
  checkbox **tap target**, not the drawn glyph), which is M3's drawer convention
  and what a task list's `ACTIVE · N` already does correctly; **dividers span the
  state-layer width**. A section label pushed out to the fill edge, or in to the
  drawn glyph, is the drift.
- selected row `secondaryContainer` + `onSecondaryContainer` with the **filled**
  (`FILL 1`) glyph, unselected `onSurfaceVariant` outlined (`FILL 0`) — the same
  FILL-axis rule as the primary rail, icon name unchanged between states.
- rows carry the standard M3 state layer, shape-matched to the fill box
  (§interaction & state layers).

### selection controls

- Checkbox: 48dp target / 18dp box / radius 2 (M3 defaults), with the M3 40dp
  circular state layer; border reflects due status only (see task item). Switch uses M3
  defaults (track `primary` on; `surfaceContainerHighest` + `outline` border
  off). All selection
  controls keep their default M3 hover/focus/press overlays — do not strip them.

### sync & offline status

orlin is **offline-first**. Edits apply locally at once and sync to CalDAV in
the background. Keep queued changes visible with a small amber glyph.
Reserve red for failed syncs.

| state | meaning | emphasis | role | glyph |
|-------|---------|----------|------|-------|
| Synced (idle) | everything up to date | none — silence | — | `cloud_done` (Settings only) |
| Syncing | sending or receiving changes | ambient | `onSurfaceVariant` | `sync` (rotating) |
| Offline / queued | changes waiting to upload | ambient | `warning` | `cloud_off` for sync, `cloud_upload` for each waiting task |
| Failed | sync couldn't complete; needs the user | prominent — the one loud state | `error` | `sync_problem` |

**One ambient home, two tiers.** Live sync state has a *single* home in the app
chrome — the **`NavigationRail` footer** on medium/expanded, the **top-app-bar**
region on compact — but it shows at two levels of detail, so the chrome stays
quiet and the full story is one gesture away:

- **Glance (always visible in the chrome).** Use an **18–20px glyph** (weight
  **400**) and **at most one short word or count** in the state colour above.
  Keep the glyph outlined. Examples include `sync`
  “Syncing…”, `cloud_off` “Offline · 3”, `sync_problem` “Sync failed”. The glyph
  is **deliberately smaller than the 22–24px nav-destination icons** (Today /
  Lists / Settings) — it is ambient status, a lower rank than a real destination,
  and must *not* match their size. **Idle is near-silent** — a static `cloud_done`
  (or nothing at all), never a live “just now” clock ticking in the rail. Even so,
  because it is tappable it carries a full **48×48 tap target** (the M3 minimum): centre
  the small glyph in an `IconButton`/`InkResponse` with a **circular 40dp state
  layer** (it is an **icon button, not a nav destination** — do **not** give it the
  rail's pill-shaped indicator, whose horizontal excess is what makes the hover
  padding look wrong) + focus ring, on the same horizontal centre / column width
  as the other rail items (don't let it sit visually inset).
- **Detail (on demand).** The full line — “Synced · just now”, “3 changes
  queued”, the failure reason + **Reconnect** — lives on the **Settings → account
  row** (the canonical home) and is also surfaced *from* the glance without a trip
  to Settings: **hover → tooltip**, **click → popover** (below).

Do **not** scatter the same state across a per-row chip, a detail-pane banner *and*
a snackbar simultaneously (the current mockups show all three at once — the glance
indicator is the one home).

**The glyph animates while syncing.** The `sync` glyph rotates slowly in flight
(~1.2s/turn, `Easing.standard`); under reduce-motion it does **not** spin — the glyph is
simply present. Nothing pulses.

**Never a progress snackbar.** "Syncing changes…" as a snackbar is wrong: a
snackbar is for a **discrete, past event** with one optional action, not for
continuous status — it would auto-dismiss mid-sync or camp on screen. In-flight
sync is shown *only* by the rotating glance glyph.

**Success is silent by default — confirm only user-initiated syncs.** An
*automatic* background sync completing shows **nothing** transient (principle:
*Calm* — background sync runs constantly; a toast each time is noise). The glyph
returns to idle and the account row quietly updates to “Synced · just now”. The
**one** exception is a **user-initiated** sync — tapping **Retry** or **Sync
now** — which earns a brief “Synced” snackbar, because the user took an action and
expects confirmation. Copy: "Synced." — never "Successfully synchronised!".

**Glance tooltip — placement & metrics.** The detail line reachable from the
glance is a standard **M3 plain tooltip**, not a custom popover: render it through
the `Overlay` (Flutter's `Tooltip` does this) so it is **never clipped by the
rail's `ClipRect`/`overflow`** — a tooltip cut off by the rail edge is the common
bug. Anchor it to the **right of the icon**, vertically centred (the natural side
for a left-edge rail, pointing into the content); use **above** only when the
glance sits too low for the right side. **Never below** — it collides with the
`Settings` destination label. Metrics: `bodySmall` (12) `inverseOnSurface` on
`inverseSurface`, min height 24, padding ~8 horizontal / 4 vertical, shape
extra-small (4), **single line** (never wraps).

**When the glance lives in the app bar** (Compact, where the rail's footer is
gone), the rail-specific anchoring above does not apply: it follows the ordinary
app-bar rule in §tooltips — **below** the icon, like every other app-bar action.
The "never below" clause exists only because the *rail* glance would collide with
the `Settings` destination label; there is no such collision in a header.

**Glance interaction — hover reads, click acts.** The two gestures are distinct,
not redundant:

- **Hover → tooltip** — a quick, read-only glance at the detail line. No actions.
- **Click / tap → popover** — a small M3 menu anchored to the glyph (surface
  `surfaceContainer`, shape extra-small (4 — the M3 menu default), elevation level 2, a
  caret/adjacency to the glance). It
  carries the status **and** the actions, so the user never context-switches to
  Settings just to read a status or retry. **Do not** overload the tap to silently
  force a sync (a mystery-icon tap that mutates data), and **do not** route a
  plain tap straight to Settings (a full context switch to read one line).
- **Placement is measured and edge-aligned, never a guessed offset.** The popover
  is laid out from its own height, not a constant. From a **rail** glyph it opens to
  the **right** of it with its **top** edge on the glyph's top edge; where that
  would run off the bottom it flips so its **bottom** edge sits on the glyph's
  bottom edge and it grows **upward** from the trigger. From a **header** glyph it
  opens **below** (flipping above only if there is no room), right edge on the
  trigger's. It always keeps **16dp** from the window edge — hard against the edge
  with no margin (what the old `centre − 72`, clamped, produced) is a bug.

**A list the server no longer has.** When a sync finds a list on the device that the
server no longer returns, the app **never removes it by itself** (a list can vanish
because it was deleted, or because the server answered oddly — only the person
knows which). It asks, in a picker-style dialog (icon + "List removed", **no
subtitle** — the paragraph names the list), saying plainly what is stored — "*"Garden Club" is no longer on your server and cannot sync. It still has 8
tasks on this device, 2 of them with unsynced changes. Nothing is deleted until you choose.*" —
and offering exactly two outcomes as radio rows:

- **Move the tasks to another list** (default, with a `Move to` dropdown of the
  account's lists that still exist). The tasks are re-created there as new tasks
  waiting to upload, keeping everything the person wrote, then the old list goes.
- **Delete the list and its tasks from this device** (in the `error` colour). It
  is not taken on the first click: the primary button reads `Delete…` and opens the
  standard destructive confirmation before anything goes. Its body says what is
  deleted **and that the list is already gone from the server** ("…they can't be
  recovered"); it does not use the "your server isn't affected" reassurance, which
  would be false here.

With no other list there is nothing to move to, so the dialog says so and only the
destructive choice remains (still behind its confirmation). **An empty list**
(no tasks) loses nothing, so it gets a calm one-step dialog instead — "…is no
longer on your server and has no tasks. Remove it from this device?" with
**Decide later** / **Remove list** (a normal filled button): no options, no
warning, no second confirmation. When **several** lists are asked about in a row,
each dialog's header carries a "1 of 2" subtitle and the next opens after a short
pause (`OrlinMotion.sheet`), so a second dialog is never mistaken for the first
one re-appearing; with one list there is no counter. **Decide later** — or
dismissing — changes nothing; the question is not repeated by later syncs in the
same session. Neither choice touches the server. Separately, a refused create
or update (for example a task created in a list that has just been deleted)
stays on the device and is marked as needing attention. Other lists keep
syncing. A manual sync retries the change. Timeouts and transient server
failures stop the sync and leave changes queued.

The popover is **state-adaptive** — same anatomy (status line on top, primary
action, then “Open sync settings”), contents by state:

| state | popover status line | primary action | notes |
|-------|--------------------|----------------|-------|
| never synced | “Not synced yet” | **Sync now** | |
| synced (idle) | “Synced · 2 min ago” | **Sync now** | |
| syncing | “Syncing…” | *Sync now* disabled (in flight) | |
| offline / queued | “Offline · N changes queued” | *Sync now* disabled | subline “Waiting for a connection.” |
| failed | “Sync failed. Check your server connection.” (`error`) | **Retry** | **Reconnect** for a persistent/auth failure |

“Open sync settings” is always the last row (the escape hatch to the canonical
account detail). A user-initiated **Sync now / Retry** from here is exactly the
case that earns the “Synced” success snackbar above.

**Never-synced copy.** The relative-time suffix is only appended in the *synced*
state. When `lastSyncedAt` is null (a fresh account that has never completed a
sync) the state is **not** `synced` — show **“Not synced yet”**, never “Synced ·
not yet” (concatenating the “Synced” word with an empty timestamp reads as a
contradiction). Prefix “Synced · …” *only* once `lastSyncedAt` is set — “Synced ·
just now”, “Synced · 2 min ago”.

| sync state | glance | detail line |
|------------|--------|-------------|
| never synced | `cloud_queue` “Not synced” | “Not synced yet” |
| synced (idle) | `cloud_done` (or silent) | “Synced · just now” / “Synced · 2 min ago” |
| syncing | `sync` (rotating) “Syncing…” | “Syncing…” |
| offline / queued | `cloud_off` “Offline · N” | “Offline · N changes queued” |
| failed | `sync_problem` “Sync failed” | “Sync failed. Check your server connection.” |

**Queued changes.** A task with a queued change may
carry a small `cloud_upload` outline glyph (14–16px, `warning`) ranked
with the **metadata**, like recurrence — **never** a filled "Pending update" pill.
A tinted chip competes with the priority flag and shouts a routine state; the
trailing hierarchy (flag 18 / recurrence 14–16 / dot 9) already owns that group.
In practice most rows show **no** pending marker — the ambient indicator suffices.

**Failure is the one prominent moment.** Match the action to the cause.

- **Transient failure** (an attempt failed, will retry) → an M3 **snackbar**:
  standard `inverseSurface` pill, `inverseOnSurface` text, a single
  `inversePrimary` **Retry** action. Copy: "Sync failed. Check your server
  connection." One line, one action, auto-dismiss.
- **Server refused a change.** Keep the error glyph and explain the reason
  in the row tooltip and task detail with **Retry sync**. The sync menu
  keeps **Retry** available for paused changes, including hidden deletes
  and list edits. A permission problem calls for checking access. Reserve
  sign-in advice for authentication failures and **Compare versions** for
  an actual version conflict. Never display raw server errors.
- **Server storage full** keeps the failed sync indicator and **Retry**
  action visible, including for a hidden delete or a list change. Explain
  that the user needs to free space on the server before retrying. Mark
  affected task rows with the error glyph. Automatic refreshes leave the
  operation paused without repeating the snackbar.
- **Deletion awaiting confirmation** keeps the task hidden. Show “A task
  deletion is still pending. Retry sync to confirm it.” in the sync menu
  with **Retry**. Keep the warning across restarts and successful syncs
  of unrelated changes. If the server copy changed, use **Needs review**
  and the existing version comparison before deleting it.
- **Persistent failure** (auth expired, server unreachable) → an inline `error`
  notice on the **Settings account row** (and a small `error` dot on the ambient
  indicator), because it needs a deliberate fix, not a fleeting toast.

**Snackbar metrics (success & transient failure).** Both sync snackbars are
standard **M3 snackbars, not full-width banners**: container `inverseSurface` (a
**light** pill in the dark theme), text `inverseOnSurface` `bodyMedium`, action
`inversePrimary`; shape extra-small (4); single-line height ~48. **Max width
~344–600 — never edge-to-edge**; inset **16–24 from the bottom-left** corner on
wide/desktop (bottom-centre, full-width-minus-margins only on compact). A
full-bleed dark `surfaceContainer` bar reads as a system banner, not a snackbar —
don't. On a split desktop layout, preserve at least the same **16px clearance
before the master/detail divider**; constrain the snackbar below its maximum
width rather than letting its right edge nearly touch the divider. Leading icon
is optional (M3 snackbars are usually text-only); if the success toast keeps a
`check`, use `inverseOnSurface`.

**Timeout.** Snackbars are transient and auto-dismiss after **4 seconds**,
including those with **Undo** or **Retry** actions. Keep the close affordance so
the user can dismiss immediately. Flutter 3.44 defaults any snackbar with an
action to persistent, so actionable snackbars must set `persist: false`
explicitly; setting `duration` alone is not sufficient.

Keep the list usable during background failures. When a fresh server copy
already contains the update, clear the review quietly. For example, completing
the same task in two apps can give it two different completion times.
A saved conflict gets a
**Needs review** label in the row and a warning-container notice in the task
detail pane. Place **Compare versions** in a filled button with contrasting
warning colours and clear space below the explanation. **Decide later** keeps
the draft and the count on the sync icon. **Review task** opens the comparison
directly. **Review tasks** offers a chooser when several need attention.
When both summaries match but a repeat still needs its start corrected,
explain the proposed start date and unchanged deadlines above the existing
actions. Use the app's date format and avoid calendar protocol terms.
When the server corrects a repeat, show the proposed result under
**Your changes**, including the corrected due date and any untouched
server details. Use **No notes** and **Priority None** to make clears
visible. Label the action **Keep my title** for a title-only edit and
**Keep my changes** for notes or priority edits. If the server changes
again and the edits cannot be applied safely, explain why the local
action is unavailable. Retain **Decide later** and **Keep server copy**.

**Sync icon set** (Material Symbols Outlined, FILL 0, weight **400**). Apply
the same state colour to the glance, popover status and active account row. Keep
**never-synced (`cloud_queue`)** distinct from **offline (`cloud_off`)** — they
mean different things (first sync still pending vs. no connection):

| use | icon | notes |
|-----|------|-------|
| synced / idle | `cloud_done` | glance, popover status, healthy account pill |
| syncing (in flight) | `sync` | rotates ~1.2s/turn; also the **Sync now** action |
| never synced | `cloud_queue` | first sync pending, connection fine |
| offline / queued | `cloud_off` | no connection — reserve strictly for this |
| failed | `sync_problem` | glance, popover status, account pill |
| Sync now (action) | `sync` | popover primary action, idle/synced |
| Retry (action) | `refresh` | popover primary action, failed |
| Reconnect account | `link` | popover, persistent/auth failure |
| Open sync settings | `settings` | popover last row (escape hatch) |
| pending task | `cloud_upload` | 14–16px `warning`, inline before the time |
| rejected task | `error` | Red row icon and an `errorContainer` retry notice in task detail |
| saved conflict | `warning` | Amber row label and review count on the sync icon |
| inline failure line | `error` | Settings account row failure notice |
| success snackbar (optional) | `check` | leading glyph on the user-initiated “Synced.” toast |

Transient-failure snackbars are text-only (no leading icon, M3 default).

---

## iconography

Use the [material_symbols_icons](https://pub.dev/packages/material_symbols_icons)
package — **Material Symbols Outlined**. M3 does not prescribe a style (Outlined,
Rounded and Sharp are all M3); it asks only that one is used consistently.
Outlined is what the app is built with, and it is the lightest — about 119 KB
tree-shaken for the glyphs in use against about 172 KB for Rounded — with one
family shipped instead of two.

- style: **Outlined** (FILL 0) by default; **filled** (FILL 1) for the active nav
  destination and the priority `flag` only
- due date = `event`; `schedule` is reserved for time-of-day (quick-set times,
  date and time)
- weight **400** (pinned — one weight everywhere), optical size 24, grade 0
- **One weight per list / group.** Pick a single `wght` and apply it to *every*
  icon in the same list — smart-list glyphs and colour-tile list icons alike. The
  default here is **`wght 400` (the `.ms` default the smart lists use)**; a tile
  icon dropped to `wght 300` reads visibly thinner beside it. Mixing weights in
  one column is the bug.
- **Don't shrink optical size to the rendered px.** `opsz` tracks the icon's
  *visual role*, not its literal size — Material Symbols deliberately **thins
  strokes at smaller `opsz`**, so setting `opsz 19` on a 19px tile icon thins it
  further. Keep **`opsz 24`** for these list/tile icons so stroke weight stays
  consistent regardless of the px size.
- do not mix icon families; never use emoji as icons in the UI

---

## motion

Limited animation. When in doubt, don't animate. Every transition needs a reason
— feedback, orientation, or state change. Curves are the **M3 motion tokens**
(Flutter's `Easing` class), never generic `Curves.easeInOut`:

| context | curve | duration |
|---------|-------|----------|
| Screen transitions | `Easing.emphasizedDecelerate` | 300ms (`Durations.medium2`) |
| State changes (checkbox, chip) | `Easing.standard` | 200ms (`Durations.short4`) |
| Bottom-sheet reveal | `Easing.emphasizedDecelerate` | 250ms |
| Task completion | `Easing.standard` | 150ms (`Durations.short3`) |
| Menu / popover appearing | `Easing.standard` | 150ms (`Durations.short3`) — fade + a slight expand from the top edge |

Every **menu** (the shared `AppMenu` shell — overflow menus, the sync popover, the
Later time menu) fades and expands in over 150ms rather than snapping on; it sits
in the shell so no menu can forget it. It is a state-appearing transition like
the others: under reduce-motion the menu simply appears. A menu that is also a
popup route turns the route's own animation off, so only this one plays.

The **task-detail drawer** is a screen transition (300ms
`emphasizedDecelerate`). Every **bottom sheet** (Today view
options, Edit list, Add account — all compact only) takes the sheet row and carries
the M3 **drag handle**: a 32 × 4 pill at 40% `onSurfaceVariant`, 16 below the
sheet's top edge. Durations and curves live in `OrlinMotion` — no inline
literals.

**Task completion** is the one expressive moment: checkbox fill + strikethrough
animate together at 150ms. No confetti, no sound. Calm acknowledgement.

When completion changes whether a task belongs in the current section, keep the
keyed row in place for that 150ms acknowledgement, then collapse it over a
further 150ms with `Easing.standard`. The next row occupies the released space;
the list viewport and scroll offset do not reset. With **Show completed** on, the
task then belongs in the Completed section; otherwise only the collapsed
Completed count changes. Stable task IDs, not list indices, identify animated
rows. Reduced-motion mode applies the final state immediately while still
preserving the viewport.

Completion does not clear explicit task selection. If the completed row was open
in the detail pane, keep that pane and update it to the completed state; never
replace it with “Nothing selected” merely because the row left its active group.
An unrelated row completion leaves an already-empty detail pane completely
static. Only a genuine selection change swaps empty/detail content, using a
restrained 200ms `Easing.standard` fade with no slide or resize.

Always respect reduce-motion:

```dart
if (!MediaQuery.of(context).disableAnimations) { /* animate */ }
```

---

## copy + voice

orlin speaks plainly. Direct, lowercase where natural, no filler, not cheerful,
not apologetic. On the user's side.

| context | avoid | use |
|---------|-------|-----|
| Empty state | "No tasks yet! Get started 🎉" | "No tasks. Add one when you're ready." |
| Empty list | "No cached tasks in this list." | "No tasks in this list yet." |
| Sync success | "Successfully synchronised!" | "Synced." |
| Sync error | "Oops! Something went wrong." | "Sync failed. Check your server connection." |
| Delete confirm | "Are you sure? Can't be undone!" | "Delete task? This can't be undone." |
| Onboarding CTA | "Get started with orlin today!" | "Add a CalDAV server to get started." |
| Privacy | "We never share your data." | "Your data stays on your server." |
| Task done | "Woohoo! 🎉" | "Done." |

**Rules:** sentence case throughout; active voice ("Add task", not "Task
added"); name actions by what they do ("Delete" if it destroys data); errors say
what happened and what to do next — never vague, never apologetic; empty states
are invitations to act. **Never leak implementation detail into UI copy** —
words like "cached", "sync queue", "CalDAV", "local DB" describe *how* it works,
not *what the user sees*; an empty list is "No tasks in this list yet.", never
"No cached tasks." The offline-first cache is invisible to the user by design.

---

## branding

The product name is **orlin** (full name **orlin tasks**), always lowercase.
The company is **Sindorin**, capitalised.
Attribution in UI: "by Sindorin" under the app name on About — smaller and
lighter than the name, never dominant.

**Brand art is geometry.** The mark and icon are two circles (r 328 / stroke 18
and r 224 / stroke 102 on a 1024 grid) plus an rx 238 tile; the app paints those
numbers with theme roles and a test reads the SVG to keep them equal. The
wordmark SVGs have the text outlined (Roboto Flex 800, opsz 78, tracking −2.5 at
78px), so no font is needed to draw them. The in-app mark, the About tile, the
onboarding wordmark and the startup splash are all painted from that geometry
(`lib/app/brand/`, ring colours from theme roles — the two-tone ring survives in
dark mode); there is no wordmark bitmap. Bitmaps are for OS icons and toast
images only.

**Platform icons are exported, not hand-drawn.** One master (rings on `#171D19`)
becomes: **iOS** — full-bleed, every size, saved **RGB with no alpha channel**
(App Store validation rejects an alpha channel, even an opaque one); **Google
Play / Android** — a 512 full-bleed store icon, an **adaptive icon** (rings in
the 66dp safe zone on a `#171D19` background layer, plus a monochrome layer for
themed icons) and legacy rounded PNGs; **macOS** — an 824 squircle on the
1024 grid with a soft shadow, because macOS does not mask icons. The export is
`tools/export-icons.mjs` in the design system; `assets/store/` holds the
listing set (App Store and Play icons, the 1024×500 feature graphic, the macOS
master, the wordmark on dark at 2×).

The Tolkien thread (Sindorin, orlin) is a background detail — never surfaced in
marketing or UI copy. It's craft, not a theme.

---

## future modules

The token system is already built to support these — no new colours or type
needed.

### calendar
- built on ICS VEVENT
- `primary` for events with due dates, `secondary` for all-day events
- surface containers for day/week grid cells
- nav bar: add Calendar tab between Today and Lists

### notes
- built on VJOURNAL in the CalDAV spec
- `bodyLarge` for note content, no special styling
- plain scratchpad feel — not a rich text editor

---

## changelog

| version | date | notes |
|---------|------|-------|
| 9.64 | 2026-12 | **Task detail notes.** Keep the full note in place when it gains focus so people can select and copy part of it directly. |
| 9.63 | 2026-12 | **Sort by.** Use Title so each option names the task field it sorts by. |
| 9.62 | 2026-12 | **Sort by.** Add Alphabetical and rename Manual to Date created to describe its actual order. |
| 9.61 | 2026-12 | **Attachment actions.** Align Save and Download with Close. Keep progress and results separate from the buttons and announce the filename. |
| 9.60 | 2026-12 | **Sync feedback and privacy.** Explain rejected changes on the affected task, keep Retry available and limit copied logs to redacted session diagnostics. |
| 9.59 | 2026-12 | **Pending deletions.** Keep refused and unconfirmed deletions hidden and offer Retry in the sync menu. |
| 9.58 | 2026-12 | **Task rows and selection.** Mark standalone reminder times with a bell. Close task detail on selection, exclude collapsed history and confirm Delete with a count and series warning. |
| 9.57 | 2026-12 | **Reminders.** Preserve a one-off reminder when clearing its deadline and protect newer reminder changes during Schedule and Undo. |
| 9.56 | 2026-12 | **Custom repeat.** Preserve imported schedules the picker cannot express and confirm replacement or removal. |
| 9.55 | 2026-12 | **Task detail title.** Extend hover and editing across the title slot with matching padding on both sides. |
| 9.54 | 2026-12 | **Completing repeats.** Keep one next occurrence active and the finished occurrence in Completed. |
| 9.53 | 2026-12 | **Repeat and Due.** Show the proposed due date before saving a repeat, retain existing deadlines and confirm when clearing a deadline would also remove a repeat. |
| 9.52 | 2026-12 | **§task item — rows line up with the title on phones.** On single-pane pages (Today, a list, a smart list) the checkbox box sat 29dp inside the title and section headers 14dp inside it. Rows now reach 16dp past the page margin so the **checkbox box, section headers and divider line start on the title's keyline**; the divider ends on the trailing margin and the list dot stays under the ⋮. Titles gain ~29dp before truncating. The 48dp checkbox target is unchanged; two-pane layouts are unchanged |
| 9.51 | 2026-12 | **§FAB — a pushed list page has its own add button.** On a phone a list opened from Lists covered the home FAB, leaving no way to add a task without going back; the page now has its own FAB, which opens New task with that list selected (smart lists open it with the usual default). Its scroll body ends with the same 88dp FAB clearance |
| 9.50 | 2026-12 | **§pickers / §settings / §navigation rail — iPhone rotation and the hidden Save.** On a phone the Schedule sheet is taller than the screen and its Save scrolled off the bottom, so it was not obvious a choice needed saving; every picker now **pins its actions** and scrolls only its content, with the footer divider shown while content waits below. On a phone on its side the picker dialog had no scrolling, so the calendar painted past the dialog; after rotating back it kept the landscape layout and Quick set spilled out. Pickers now scroll and lay out by their own width. The navigation rail scrolls instead of overflowing a ~390dp-tall landscape window. The account card's sync status runs **under** the switch and chevron (indented to the name), so at large text sizes it wraps in phrases, not a word per line |
| 9.49 | 2026-11 | **§settings — account card.** The sync-status icon centred on the whole wrapped status, floating between its two lines; it now centres on the **first line**, as every leading icon on a wrapping line does. The card shows the account's **Username** read-only (from secure storage), and the Server URL and field captions **wrap** instead of cutting off |
| 9.48 | 2026-11 | **§task item / §settings / §FAB — iPhone screenshot review.** Task-row checkbox and trailing flag / dot are **centred on the row** (M3 list item), replacing v4.9's first-line alignment. On a phone **Add account** leaves the pinned top app bar (icon actions only) for a button after the account cards. Accounts lists the **accounts before Periodic refresh**. The compact add-task **FAB is hidden on Settings** |
| 9.47 | 2026-11 | **§page header — collapsing header everywhere on a phone.** 9.45 collapsed only Settings sections; Today and the list pages kept a fixed or fully scrolling header, so on Gifts the back arrow scrolled away and on Today the title, date and chips held ~170dp. Compact and medium windows now use the M3 large top app bar on Today, lists, smart lists and Settings: pinned 64dp row (back, sync, actions), title, supporting line and Today's chips scroll away, title collapses into the row. Bulk selection takes over the pinned row. Today's chip row scrolls only itself when bringing a chip into view. Follow-up from device screenshots: a short list collapsed while bounced past its end on iOS (only real scroll extent counts now); Today pins its title inline with sync and ⋮ at the shared tab-title position instead of a separate row above it |
| 9.46 | 2026-11 | **§page header / §navigation list rows — collapsed-bar follow-up.** The pinned row kept the 28dp page top offset above it and nothing below, so the collapsed title sat on the bar's bottom edge; phone-width back rows are now M3's 64dp small top app bar (8 · 48 · 8) on every page that has one, and the scrolled-under colour runs up behind the status bar. Settings sub-nav glyphs were 20dp beside Lists' 24dp for the same control; both are 24dp (M3 drawer icon) |
| 9.45 | 2026-11 | **§page header / §settings / §About — Settings screenshot review.** On a phone a Settings section scrolled its whole header away, back arrow included; it is now the M3 large top app bar (pinned back row, title collapses into it on scroll, `surfaceContainer` when scrolled under). Settings subtitles ellipsized mid-sentence ("…scheduled on this device fro…"); they are one short sentence and wrap rather than truncate. Default reminder time wrapped "At due time" to three lines; it uses the same segments-or-menu rule as Periodic refresh. **One save model:** Tasks mixed an auto-saving Default list (with a "Saved." toast) and quick-set times behind a Save button; settings now apply immediately with no toast, invalid times stay flagged and unsaved. Copy: “About notifications” card in plain words with the full product name; Default list and the Today-grouping note drop “FAB” and “grouping thresholds”; “licences”. About's version is read from the installed build (`package_info_plus`) instead of a hard-coded `0.1.0+1` that ignored the CI build number. Menu fields ellipsize instead of overflowing at large text sizes |
| 9.44 | 2026-11 | **§first run (new) / §page header / §settings — device screenshot review.** Page-header rows were fixed-height, so any system text size above default clipped descenders ("Todav", "Fridav"); they are now minimum heights. Periodic refresh's segment labels sat in a `FittedBox`, so the selected "30 min" shrank to make room for its check; labels are never scaled, and where five segments don't fit (phones) the choice is a menu field. First run: Periodic refresh removed from the connect step (default 30 min, set in Settings); the connected account is drawn as its Settings row (no button-shaped "Connected" pill, no green slab failing AA); the reminders card matches Settings; Continue is a page action; the back arrow goes once the account is saved; the setup copy no longer says data is "stored locally" ("Your data stays on your server."); the password helper wraps; credentials are an `AutofillGroup`. Welcome: tagline line-height override removed, spacing on the 4dp scale, feature icons on the first line, wordmark start-aligned to the text column, footnote no longer repeats "any CalDAV server". iOS, Android and Windows app names are now **orlin tasks** (were "Orlin Tasks" / "orlin_tasks"); the Windows Store `DisplayName` now matches the lowercase Partner Center reservation |
| 9.43 | 2026-11 | **§navigation — the compact bar is 64dp (M3 Expressive), not 80.** On iPhone the home-indicator inset (34pt) is added under the bar, so the 80dp baseline bar left Today / Lists / Settings ~114pt above the screen edge, well above where an iPhone user expects them. M3 Expressive replaced that bar with a 64dp one, which Flutter has not yet adopted as its default; the theme sets it, on every platform, so nothing branches by OS. The FAB (16dp above the bar) and the 88dp scroll-end space follow the bar automatically |
| 9.42 | 2026-11 | **§typography — even leading on every type role.** Task-row titles sat ~1.5dp low against the checkbox and list dot although all three shared one 24dp line centre: Flutter's default proportional leading puts most of a line's spare height above the glyphs. The theme now sets even leading on all fifteen roles, so text is centred in its line box app-wide (the M3/CSS model); no layout boxes moved |
| 9.41 | 2026-11 | **§page header / §menus / §pickers — screenshot fixes, and an open task page now follows its task.** Page-header controls sharing the title's row drop 2dp onto the title's optical (x-height) centre — they sat on the cap height and read high beside "Today"; the supporting line gets 4dp under the title from its own row's spare space. The sync popover's status header was `labelSmall` (11) beside 14sp actions and truncated warnings to one line; it is now `bodyMedium`, wrapping to three lines. The Schedule picker's Time switch no longer sits 4dp inside the content edge (M3 side padding) and its row no longer leaves a 26dp gap above the time boxes. Behaviour: the compact full-screen task detail showed the copy of the task it opened with, so a new due date did not appear until you left the page, and a second edit from it sent that stale copy (old ETag → a 412 "changed on the server" warning, and other fields reverted). It now follows the live task, and detail edits apply only their own fields to the latest stored copy (ARCHITECTURE.md §conflicts) |
| 9.40 | 2026-11 | **§task creation flow — the editor's List field leads with the list's colour dot.** It showed an outlined `primary` circle for every list (green even for a pink list, and read as an unchecked radio), and the dropdown options had no dots. The field now shows the selected list's colour dot, and every option has its own, matching the rows, chips and Lists screen (and the mute-to-theme setting) |
| 9.39 | 2026-11 | **§view options / §chips / §FAB — compact padding fixes.** The compact view-options sheet reused the floating menu's 12dp item padding (labels at 12, dots ~19, checkboxes ~15 from the edge) and drew the menu's own rounded `surfaceContainer` inside the sheet; it now sits on the **24dp content margin**, draws no inner surface, and **scrolls** (Sort by was clipped under the sheet's height cap with many lists). The chip-row edge fade was a shader mask plus an overlay that was solid for two-thirds of its width, so chips vanished ~37dp short of the margin; it is now **one even 56dp gradient**. Compact scroll bodies end with **88dp** so the last row clears the FAB |
| 9.38 | 2026-11 | **§task item / §chips — accounts stay in Settings.** With more than one account, Today and Lists showed a second "All accounts · Me · …" chip row above the list chips (a wrapping row, undocumented, with a different selected style), and every task's metadata, list card, list row and the task editor added the account name. All of it is removed: the list chips are the only filter, the metadata line is due · list, and accounts appear only in **Settings → Accounts**. The "List removed" dialog now says "no longer on your server" rather than naming the account |
| 9.37 | 2026-11 | **§reminders — written as an offset from the due, so other apps name them.** Orlin wrote every reminder as an absolute date and time, which Betterbird showed as "Custom…" even when it was at the due time. With a timed due the reminder is now `TRIGGER;RELATED=END:` plus an offset in hours and minutes (`PT0S` at the due time, `-PT15M` for 15 minutes before), so Betterbird, Thunderbird and Reminders show "at due time" / "15 minutes before" and a repeating task reminds on every occurrence. With no due or an all-day due there is no time to measure from, so it stays an absolute UTC time. A reminder already on the server is only rewritten when it is changed. Rationale: `docs/ARCHITECTURE.md` "CalDAV serialization rules". |
| 9.36 | 2026-11 | **§repeat label — the repeat chip and card spell out the days and the end.** "Every week" hid which weekdays a repeat ran on and when it stopped, so a Thursday-until-Christmas task read the same as an open-ended Monday one. The label (editor chip, task detail card, list tooltip) is now e.g. `Every week on Thu until 25/12/2026`, `Every 2 weeks on Mon, Thu for 3 occurrences`, or `Every week on every day`; daily, monthly and yearly repeats add only the end. It is plain text rather than a "Custom" chip, which would tell the reader less; because the chip text is the whole rule, screen readers announce all of it. Dates follow the date-format setting. The detail card lets this value wrap onto up to four lines (paired cards stay the same height) rather than cutting it with an ellipsis. The Repeat dialog's end-date button uses the same formatter, so the date reads identically in the dialog, chip and card. |
| 9.35 | 2026-11 | **§repeat picker — "Ends on a date" is the last day in your own day.** The picker wrote the chosen day as `UNTIL=…T235959Z` (UTC), which is the next morning east of UTC: 25 Dec in Perth showed as 26 Dec in iOS Reminders. It now stores the bare date and sync writes the end of that day in the task zone as UTC (a `DATE` for an all-day repeat). Reading a UTC `UNTIL` back shows the day it falls on locally. Repeats saved by earlier builds keep their old rule until re-saved. Rationale: `docs/ARCHITECTURE.md` "CalDAV serialization rules". |
| 9.34 | 2026-11 | **§repeat picker — "Weekly" repeats on the task's due weekday, not always Monday.** The weekday chips pre-selected Monday whatever the due date, so a Friday task saved as Weekly was written `FREQ=WEEKLY;BYDAY=MO` and other apps showed "every Monday" (and, per RFC 5545, a `DTSTART` that does not match the rule is undefined). With a due date the picker now pre-selects that date's weekday (a date-only due by its own day, a timed due in the device zone); with no due date it stays Monday. A rule that already has `BYDAY` is untouched. No visual change |
| 9.33 | 2026-11 | **§due dates — whether a due has a time is stored, not guessed.** A due at exactly 00:00 UTC was read as "all day", so 8am in Perth (UTC+8) showed no time and a push wrote it back as `DUE;VALUE=DATE`, dropping the time on the server; west of UTC an all-day due showed the previous day. A task now stores `dueIsDateOnly` (DB column with a one-time backfill, set by CalDAV from `VALUE=DATE`, the Schedule picker's Time switch, the editor and quick add). A date-only due is a zone-less calendar day, shown by its own year, month and day in any zone; a timed 00:00 is now a valid time. A date-only due also notifies at 09:00 device-local, not 09:00 UTC. No visual change |
| 9.32 | 2026-11 | **§quick add — typed dates grow: `in 2 hours`, `20 nov`, `tomorrow morning`.** Adds relative times (`in 2 hours` / `90 minutes` / `an hour`, to the minute), relative days (`in 3 days`, `in 2 weeks`), a month and day (`20 nov`, `nov 20`, `20th November` — the next one, today counting), and the Morning / Afternoon / Evening quick-set times as words (`this morning`, `tomorrow morning`, `tonight`), all from Tasks settings. Impossible dates (`30 feb`) and counts of 0 or over 999 are not read; `morning` alone stays a word; a quick-set time of 00:00 is not read |
| 9.31 | 2026-11 | **§quick add — a date and time can be typed at the end of the title.** `Call Ada tomorrow 9am` saves *Call Ada* due tomorrow 09:00. Only a trailing phrase is read (a time, `today` / `tomorrow` / a weekday, `tonight`, or a day and time), a time alone rolls to tomorrow once passed, and exactly midnight is never read (the app can't store a timed 00:00 due). A **preview chip** shows the reading before Enter; pressing it or its × keeps the words in the title. Parsed dues never create a reminder. This replaces "title-only, no due date" for the quick-add row |
| 9.30 | 2026-11 | **§quick add — the hairline is an inset divider that clears the focus fill.** The quick-add row's full-width hairline sat flush against the bottom of its rounded focus fill, leaving wedge gaps at the corners and reading as the field's underline. It now uses the task rows' 14dp inset and sits 4dp below the fill, so it never meets the rounded corners |
| 9.29 | 2026-11 | **§header — a header icon button's state layer is concentric with its glyph.** The trailing `more_vert` buttons nudged the glyph toward the content margin inside a fixed 40dp circle, so the hover / press / open-menu circle sat lopsided with the dots against its right rim. The glyph is now centred (M3) and the circle's right edge is what sits on the margin; the previous "glyph on the margin, target overhangs" rule is withdrawn because an overhanging circle would be partly outside the header's hit-test bounds |
| 9.28 | 2026-11 | **§tooltips — a trailing control's tooltip is right-aligned to it, and steps aside for its own menu.** The detail header's "More actions" tooltip (and List actions / More selection actions) was centred under the button and clamped at the window edge, so it sat off its button — and, because a menu opens in the same place, it also hovered over the menu's first rows. It now right-aligns to the button (like View options) and is hidden while the menu is open |
| 9.27 | 2026-10 | **§sync — the "List removed" dialog: empty lists, counting, honest wording.** An empty removed list gets a one-step "has no tasks — remove it from this device?" dialog (no move/delete options, no "can't be undone"); several lists in a row show "1 of 2" and open after a short pause so the second reads as a different dialog; the delete confirm now says the list is already gone from the server (the usual "server isn't affected" reassurance would be false) |
| 9.26 | 2026-10 | **§sync & offline status — a list the server removes is asked about, never silently dropped; popovers are placed from their measured size.** A list that disappears from the server stays on the device until the person chooses, in a dialog that says what is stored and offers *Move the tasks to another list* (default) or *Delete the list and its tasks from this device* (behind a second confirmation); *Decide later* changes nothing. A change the server refuses outright (404/405/410) is set aside instead of aborting every sync. The sync popover now opens beside its trigger, edge-aligned and growing upward from the bottom edge when needed, with a 16dp window margin (it was a hard-coded offset that left it flush against the window edge) |
| 9.25 | 2026-10 | **§motion / §menus — menus fade in; menu rows get trailing supporting text; the Later menu opens at the pointer.** The shared `AppMenu` shell now reveals with a 150ms `Easing.standard` fade + slight expand (instant under reduce-motion), so every menu animates the same way. Rows gain M3's trailing supporting text (one line, slot widens, used on every row of that menu) — the fixed 24dp slot wrapped "13:00". The Later Afternoon/Evening menu hangs from the Later column header (a fixed, predictable anchor, not the pointer). While a drag is over a column its rows ignore hover, so only the drop surface reacts |
| 9.24 | 2026-10 | **§today layout — a drop into Later asks Afternoon or Evening.** Later (before 12:00) folds the two times together, and a drop used to take the Afternoon quick-set silently. It now opens an M3 menu at the drop point (`Set time`: Afternoon / Evening, each with its quick-set time); clicking away or Escape cancels, and reordering within Later never asks |
| 9.23 | 2026-10 | **§pickers — quick-set moves a past date to today.** Choosing Morning / Afternoon / Evening in the date picker on an overdue task changed only the time, leaving the task overdue on its old day. It now also sets the date to today (a future date is kept), matching a drop into a Today column |
| 9.22 | 2026-10 | **§pickers — the reminder picker is a "N before the due time" dropdown that remembers your last choice, and a reminder follows its due date.** The hour / minute boxes and Morning / Afternoon / Evening quick-set are replaced, for reminders, by one `Remind me` dropdown (No reminder · At due time · 5 / 15 / 30 minutes · 1 / 2 / 12 hours · 1 / 2 days · 1 week before · Custom date and time) — twelve choices are too many for radio rows, and Custom shows its date and time inline rather than stacking a second dialog. The last "before" choice is remembered as the next suggestion. When the due date moves, a reminder at or before the old due time keeps its lead (a date-only due is followed by day); one after the due time stays put. The existing `Due …` snackbar says "Reminder moved with it" and Undo restores both. New tasks never get an automatic reminder |
| 9.21 | 2026-10 | **§task detail presentation — the Expanded+ drawer is a standard (coplanar) M3 side sheet, not a modal one.** v9.0–9.20 had a hybrid: the content beside the drawer re-fitted to the effective width (coplanar) *and* sat under a scrim with a focus trap (modal), so a row checkbox next to the open drawer was visible, apparently live, and dead — the click dismissed the drawer. M3's two forms are separate (standard: no scrim, content interactive; modal: scrim, for small windows), so the scrim, the rail scrim and the focus trap are removed; the host's `more_vert`, chips and checkboxes are reachable with the sheet open; dismissal is `close` / Esc only (blank-space click does not dismiss). Supersedes the "scrim covers the rail" decision (TT §1) and the "drawer is modal" bullet. |
| 9.20 | 2026-10 | design-system alignment pass (`docs/reviews/design-system-alignment.md`). **§chips** — the chip set is **context-derived** (lists with a task that belongs on Today, plus selected lists), reversing 9.10's "every non-hidden list"; the built look stays. **§branding** — the company is **Sindorin**, "by Sindorin" on About; added the *brand art is geometry* rule and outlined wordmark SVGs. **§iconography** — **Material Symbols Outlined** (M3 prescribes no style; Outlined is what is built and ≈50 KB lighter than Rounded), `flag` filled, due date `event` / `schedule` for time-of-day only. **§typography** — M3 brand / plain typeface references: titleMedium and titleSmall use Roboto 500, Roboto Flex stays at 400. **§elevation** — M3 levels used as-is (menus level 2, FAB level 3, snackbar level 3), superseding the no-shadow menu note. **§bulk selection** — the hairline is **always drawn** (v9.17's first sentence over v9.13's wording). **Smaller:** mute-setting copy drops "CalDAV" / "Material 3"; account name `titleLarge`; content width stated as 1552; density note; light `warning` is generated, not tone-pinned; menus open below the trigger |
| 9.19 | 2026-08 | two behaviour bugs found in use. **§today layout: a drop assigns the target group's quick-set time**, replacing v9.0's vague "first free slot or a sensible default (e.g. 12:00)" — which in implementation produced a **12:00 / 12:05 / 12:10 ladder**, fabricating distinct due times to keep rows ordered and **writing them to CalDAV** as real times that sync to other clients and fire reminders. Order comes from the drop position (manual order), never from mutating the clock; a multi-row drag assigns one time to all of it; a task already inside the band keeps its own time. §Tasks settings: quick-set values are now validated **inside their own band** as well as against each other, since they're what a drop assigns. **§interaction & state layers: wide rows fade, they don't ripple** — an origin-based ripple crossing a ~1200px row reads as a progress bar and outlives the tap, so rows >~400px take a flat 10% cross-faded press layer; the press layer is **released when the gesture opens a dialog**; and **one press target per row** — a row with a value and a single action is tappable as a whole, its trailing glyph static, never a tappable icon inside a tappable row (one gesture, two owners). |
| 9.18 | 2026-08 | §settings review pass (5 screens): pinned **one content column per card** — the header block (icon + title + supporting) indents together, *everything* below it sits on the card's 24px padding edge, including trailing helper prose; three left edges in one card is what reads as "mis-aligned" even when each element is correct. Added **prose never sits below the action it qualifies** (footnote above the button, primary action last). Pinned **one title size and one icon anchor per page** — an info card is still a group header, and the header icon anchors to the title's line box in every card. §accounts: the card **states each sync fact once** (relative line canonical, absolute timestamp to its tooltip — no second "Last sync:" beside Reconnect), and **flat and filled fields share one text column** (flat changes the container, not the text inset). §hide list: hidden-list rows are **colour dot + name + Unhide**, never a leading `visibility_off` — it repeats the group header and mimics a control beside the real one. §About: the name is the **full product name "orlin tasks"**, the identity row leads with a **filled tile carrying the orlin ring mark** (not the section's `info` glyph), version and the logs disclaimer are **separate lines**, and Clear is separated from Copy. §mute preview: the demo sample **must not use a name that can collide with a real list** — a user whose real *Garden Club* is hidden sees it apparently resurfacing in Appearance. |
| 9.17 | 2026-08 | §interaction & state layers: **a fill never deletes a divider in any state**. The §bulk selection divider rule (v9.13) was scoped to selection, which let **hover** diverge — outside selection mode a hovered row swallowed the hairlines above and below it, while inside selection mode the same hover kept them. Hover, press and selected now share the one rule (hairline wherever at least one side is unfilled; the fills' own edges where both sides are filled; never an unmarked boundary), and the same geometry delivers it: the fill occupies the row's **content box**, pitch minus the divider, so the hairline is never inside it |
| 9.16 | 2026-08 | §interaction & state layers: **a row's state layer must contain its leading control's** — a checkbox/radio 40dp target sits fully inside the row shape, never overhanging the rounded edge, with ≥12dp from the row's leading edge to the control's **state-layer** edge (a radius-12 corner eats the visual gap, so a few px out already reads as cramped); option rows keep the **48dp minimum height** |
| 9.15 | 2026-08 | §interaction & state layers: spelled out that **a square-cornered band is never a valid state layer** — it's the framework default when no shape is set — and that **dialog option rows** (full-width radio/checkbox rows) take the same radius-12 shape-matched layer as a task row, on the dialog's content grid |
| 9.14 | 2026-08 | added **§tooltips** — one treatment app-wide: always the M3 **plain** tooltip (`inverseSurface` / `inverseOnSurface` `bodySmall`, single line), never a dark `surfaceContainer` panel; **one anchor per surface** (app-bar actions open **below**, the rail glance opens **right**) so neighbouring icons never disagree; copy names the control, with the **sync glance as the sole exception** (its tooltip is the status readout). §sync glance: the "anchor right / never below" clause is **rail-specific** — in the app bar at Compact the glance follows the ordinary below-the-icon rule, since the `Settings`-label collision it guards against doesn't exist in a header |
| 9.13 | 2026-08 | §bulk selection: refined the divider rule to what shipped — **every row boundary stays marked**, with a hairline wherever at least one side is unfilled and the **fills' own edges** where both sides are selected (two adjacent filled rows need no line between them). The defect is a boundary with *no* marker, not the absence of a literal hairline everywhere |
| 9.12 | 2026-08 | §bulk selection: **the contextual bar is the header, not a card on top of it** — same box, height, margins and flat `surface` as the §page header it replaces, with no container fill, radius, elevation or inset of its own (a rounded raised bar reads as a dialog and pushes `close`/`more_vert` off the §0e margins); and **row dividers are unaffected by selection** — the hairline belongs to the list, so a selected row's fill must not swallow it, and a list never shows a mix driven by selection state. §page header: **pane content starts at the top offset at every size class** — a short pane leaves the space below its header and is never vertically centred (centring strands the back arrow mid-screen and breaks the shared baseline); vertical centring is for empty states only. §chips: **the chip row scrolls and never hard-clips** — horizontal scroll with a trailing fade, never a vertically sliced pill, never wrapped to a second line |
| 9.11 | 2026-08 | §bulk selection: recorded **why Mark complete stays in the overflow** (settled, not to be revisited) — entering selection mode already costs one tap per row, the same work as ticking each row, so bulk-completing a handful saves nothing; the case that pays is **Select all → Mark complete**, two items in the same menu. Surfaced slots go to actions with no worthwhile per-row equivalent: reschedule, move list, flag |
| 9.10 | 2026-08 | reversed the §chips rule from v9.0 after implementation showed it was wrong: **chips are a filter control, not a summary of what's in view**, so **every non-hidden list gets a chip** — including one with nothing in view. "Lists with tasks in view + the selected list" made an empty list unreachable (you could never filter to it to confirm it's empty, and the selected-but-empty state was only reachable by completing the last task while looking at it). The **selected-but-empty** dashed/dimmed chip with a trailing `0` stays the one sanctioned count exception; an unselected empty list is an ordinary chip with no count. **Superseded in 9.20** (the chip set is context-derived again) |
| 9.9 | 2026-08 | §settings: the **~72–80ch measure covers every run of prose**, not just standalone info cards — card supporting lines, section explanations and field helper text are sentences too (a 170-character supporting line under a card title is the same bug as a 110-character paragraph). §empty states: added a **third case — filtered empty** (a filter is active and matches nothing): same centred hero, glyph `filter_alt_off`, **one** `bodyLarge` line naming the filter, plus a single **Clear filter** action; the filter chip stays visible and selected so the cause is on screen. The one-line rule holds — a three-line explanation of what a filter is belongs nowhere |
| 9.8 | 2026-08 | §task item: **omitting the list dot frees its slot** — in a single-list view the remaining trailing indicator (flag, recurrence) moves out to the row's trailing padding instead of staying put and leaving a phantom dot column, so the trailing-most marker sits the same distance from the row's trailing edge in every view |
| 9.7 | 2026-08 | **task-detail title `displaySmall` (36) → `headlineMedium` (28)**, both hosts. 36 was pinned when task detail was full-screen only; in a ≈580dp drawer it fits ≈30 characters a line, so ordinary titles ("Review the community garden plan", 32 chars) wrapped as a matter of course. 28 fits typical titles on one line, still wraps genuinely long ones, and makes the task title share the role every other page title already uses — one headline size in the app instead of two |
| 9.6 | 2026-08 | fixed an asymmetry in §today layout that 9.0 introduced: the column gutter applies **only between columns**, never as an extra inset at the pane's leading *or* **trailing** edge. 9.0 removed the leading inset but left "and at the trailing edge of the last one", so the last column's rows stop ~13px short of `more_vert` while every single-pane list's rows reach it — the same bug mirrored. The last column's rows now end on the trailing content margin, in line with the header glyph (§completed tasks) |
| 9.5 | 2026-08 | **§task item: a reminder that has already fired is not an error.** `error` marks what still needs action — an overdue Due date does; a Reminder whose time has passed does not. Tinting both puts two red values in one small surface and devalues the one that matters: keep Reminder `onSurface`, or `onSurfaceVariant` to signal "already fired" |
| 9.4 | 2026-08 | two consistency clauses. **§task item: the derived `error` due-time tint also governs task detail's Due card** — a row whose date reads `error` beside a detail card showing the same date in `onSurface` is the per-screen divergence in a smaller place. **§task detail presentation: scroll-anchoring clamps to the container's natural scroll extent** — never add over-scroll padding to force a trailing group to the very top; it scrolls as far as it can, like any list |
| 9.3 | 2026-08 | drawer second-pass fixes. **§page header: the header is persistent** — programmatic scrolling (scroll-anchoring to a selection) moves the **list's** scroll position, never the page's; a screen arriving with its title, chip row and `more_vert` scrolled off the top has lost its identity and its overflow menu. **§page header: all header controls align to the title's first line** — leading icon, title checkbox and trailing action group share one optical centre, so a wrapping title grows downward beneath a row of controls that doesn't move (three controls on three centres a few px apart means each is aligned to a different box). Clarified that the title *block* may grow while its first-line **baseline** stays fixed. **§task detail presentation: the title wraps against the full content width** — reserve room for the trailing actions on line 1 only; lines 2+ run to the trailing margin |
| 9.2 | 2026-08 | closed three gaps found implementing 9.1. **§today layout: columns have a 320dp minimum width and are all-or-nothing** — compute `available ÷ visibleGroupCount` and render columns only if every one clears 320, else fall back to the single stacked list; 9.1's "same thresholds that collapse three columns to one" assumed a threshold that did not exist, so `flex: 1` faithfully squeezed three columns into ~310dp each and two different tasks both truncated to "Organise an exhibit ab…". **§task detail presentation: the detail title never truncates** — `displaySmall` wraps to up to three lines (the title block is the one part of §page header allowed to vary in height), because §task item justifies row truncation *by* the detail view holding the full text. **§page header: one state-layer language for header controls** — circular 40dp for icon buttons and the title checkbox, shape-small (8) with the field's padding for the editable title (never a square-cornered box tight to the glyphs), all at the same 8% hover, and no state layer clipped by the surface edge |
| 9.1 | 2026-08 | resolved the drawer/behind-content question (§1c): the content behind the modal drawer **re-fits instead of being occluded**. Replaced "columns are not re-laid out" with one **effective-width** rule — the drawer's width is subtracted from the available width and everything behind re-lays out using the **same rules as a window resize**, so a row list narrows and ellipsis at the new edge, and Today **recomputes its column count** (collapsing to the single stacked Compact list when the remaining width no longer affords columns) with no drawer-specific layout. Added the supporting rules: nothing may be left half-visible (a title or trailing flag/dot cut by the drawer edge is a bug — losing a whole column is fine, losing half of every row is not), and the **selected row stays visible across the re-flow** so the drawer always has its subject on screen. Refined the same day: the selected row is kept in view by **scroll-anchoring to its group** (the group's header at the top of the collapsed stacked list), **not** by filtering the view down to the clicked group — hiding the other groups would make a modal overlay silently change the content beneath it, churn content twice per edit, and fork the unified behaviour again since Lists and the Compact layout have no equivalent |
| 9.0 | 2026-08 | screenshot-review pass (`docs/REVIEW-2026-08-05.md`). Added **§page header & top app bar** — one shared header component with a fixed top offset and title baseline across every destination and pane, a trailing action group ending at the shared trailing margin (aligned by the **button's trailing edge**, not the glyph centre), **`more_vert` always the last trailing action** so its position is fixed and only its contents vary, **dismiss/back always leading**, and leading + trailing icons sharing **one** top row at Compact/Medium (fixes the jumping overflow button, the mismatched pane baselines and the orphaned narrow back arrow). Added **§task detail presentation** — one component, full-screen route below 840dp and a **modal, scrimmed right-anchored overlay drawer** at Expanded+ for **every** destination including Lists; a detail pane is never replaced to render a third level, and the host's own `more_vert` being unreachable while the drawer is open is intentional. Added **§selection scope** — selection is per-destination and cleared on navigation (no task edited on Lists reappearing in Today's drawer). Added **§navigation list rows** — Settings sub-nav and Lists rows are one M3 navigation-drawer item at **`labelLarge` 14·500** on one inset grid (section label aligns to the row label, dividers span the state-layer width). §task item: the **`error` due-time tint is derived from one shared `isOverdue` predicate** on every screen (a list view reddening every dated row contradicts Today and devalues `error`), and restated that the checkbox aligns to the title's **first line**, not the row's vertical centre. §completed tasks: a **single-list *filter* counts as a single-list view** — drop both the metadata list name and the trailing dot. §chips: **chip counts are all-or-none**, and the dimmed/dashed empty treatment is for **selected**-but-empty lists only (an unselected empty list has no chip). §today layout: columns share **one** inner padding, first column included. §settings: **segmented buttons are content-sized, never stretched** to the card width, and supporting paragraphs keep a **~72–80ch measure** despite the app-wide no-cap rule |
| 8.9 | 2026-08 | added a pinned **Tasks** settings section (`checklist`) between Appearance and Notifications: **Default list for new tasks** (local, per-device; governs the FAB and quick-add only when no single list is already in view — an open list's own context still wins) and editable **Quick-set times** (Morning/Afternoon/Evening, enforced ascending) for the Schedule picker's shortcuts — explicitly independent of Today's fixed 12:00/18:00 grouping thresholds |
| 8.8 | 2026-08 | added **bulk task selection**: long-press/right-click or the list overflow's **Select** enters a selection mode where each row's completion checkbox is temporarily replaced by a selection checkbox; a contextual top app bar (leading close, "N selected", schedule/move/flag icon actions + overflow Select all) applies due date/time, list, or priority to every selected task; selection clears after apply and each row then follows its own existing transition rule as an ordinary single edit |
| 8.7 | 2026-08 | added a **quick-add row** pinned above the first section header on any task list at Expanded and wider (≥ 840dp, the existing two-pane threshold): flat at rest, `surfaceContainerHigh` on focus, title-only Enter-to-add that refocuses for rapid consecutive entries; targets the open list directly, or the configured default list (§Tasks settings) on Today/smart lists |
| 8.6 | 2026-08 | **task-detail completion consolidated to one control**: removed the duplicate "Mark complete"/"Mark incomplete" app-bar pill — the title checkbox (same component as the task-row checkbox) is now the sole completion action on the detail screen, full-screen route and side-pane alike, fixing a state-desync bug where the compact route could show a stale unchecked/"Mark complete" state after the task was already completed |
| 8.5 | 2026-08 | pinned **stable completion detail + task creation return behavior**: completing the selected task retains and updates its detail pane instead of flashing “Nothing selected”; genuine empty/detail selection changes use a restrained 200ms fade. New task Save now dismisses only the modal and returns to the chosen list with no automatic task-detail navigation; Enter submits from the single-line title field while Notes keeps multiline Enter |
| 8.4 | 2026-08 | pinned the **task-completion transition and viewport behavior**: 150ms checkbox-fill + strikethrough acknowledgement, followed by a 150ms keyed-row collapse when the task leaves its section; the next row fills the space without flashing and the current scroll offset is preserved instead of returning to the top. Reduced motion applies the final state immediately without moving the viewport |
| 8.3 | 2026-07 | implemented **Hide list** as a persisted, device-local preference: hidden collections and their tasks are removed before building Lists, Today, smart lists, counts, filters, and task list pickers; hiding the selected list returns to a safe overview/selection. **Settings → Accounts → Hidden lists** is the sole recovery surface and explains that hiding is local while CalDAV data remains untouched |
| 8.2 | 2026-07 | Settings now follows the shared adaptive list-detail rule: **Compact and Medium are single-pane** (section index → full-width section page with Back), while **Expanded and larger are two-pane** (sub-nav + content). This removes the accidental 80px rail + 300px settings pane combination from medium windows and aligns Settings with Today/Lists and the app-wide size-class table |
| 8.1 | 2026-07 | date picker calendar grids now follow the **system locale's regional week start** via `MaterialLocalizations.firstDayOfWeekIndex`; weekday headings and leading empty cells rotate together (e.g. `en_AU` Monday-first, `en_US` Sunday-first) instead of hardcoding Sunday |
| 8.0 | 2026-07 | fixed actionable snackbar lifetime for Flutter 3.44+: **Undo/Retry snackbars explicitly set `persist: false` and auto-dismiss after 4 seconds** (the framework now defaults `action != null` to persistent, silently overriding `duration`); Close remains available for immediate dismissal |
| 7.9 | 2026-07 | clarified **desktop snackbar divider clearance**: bottom-left snackbars remain width-capped, but on split layouts they preserve at least the same **16px inset before the master/detail divider** as at the outer left edge; constrain the surface rather than leaving the accidental 3–4px near-collision produced by the 480px cap against the 500px rail + master region |
| 7.8 | 2026-07 | **Today regrouped by time of day**: Overdue → Morning (<12:00) → Afternoon (12:00–17:59) → Evening (≥18:00) → Anytime (untimed) → Completed; **empty groups hidden entirely** (header included — if all Morning tasks slip overdue, Morning vanishes). **Overdue red reduced to two cues** — `error` section header + late timestamp only; the checkbox border no longer encodes overdue (always `onSurfaceVariant` at rest) and the redundant "Today ·" prefix is dropped inside Overdue |
| 7.7 | 2026-07 | **Flagged smart-list glyph `error` → `onSurfaceVariant`** — Flagged spans all three priority levels, so the high-priority red was a colour lie and duplicated Overdue's hue; `error` is now reserved for Overdue alone (one loud entry), with per-row flags carrying true priority colour inside the view. Upcoming/Flagged glyphs in the mock normalised to `onSurfaceVariant` `#9DA59C` |
| 7.6 | 2026-07 | two implementation-review decisions pinned: **smart lists show active only** — no COMPLETED disclosure and a count-only-active meta line in Overdue/Upcoming/Flagged (a completed task is no longer overdue/flagged; history lives in user-list views); **inline recurrence marker sits before the time** (`↻ 07:30 · Personal`), never after — the "either position" latitude removed |
| 7.5 | 2026-07 | **M3-compliance pass 3** (mock review follow-ups): **`outline` corrected `#404942` → `#8A938A`, `outlineVariant` `#2A322C` → `#404942`** — the old values were one tone step too dark vs true `fromSeed` dark output (outline = NV tone 60, outlineVariant = tone 30); all chip/button borders and dividers repainted in the mock. Quick-add sheet input converted from a custom pill to a **standard M3 filled field** (top corners 4, `primary` focus indicator); recurrence unit selector converted to the **filled-field/exposed-dropdown idiom**; top-app-bar avatar normalised to **40dp**; onboarding CTA leading icon **`cloud` → `add_link`** (`cloud*` stays reserved for sync status — one icon per concept) |
| 7.4 | 2026-07 | **nav backgrounds → strict M3 defaults** (closes item 10): rail `surfaceContainerLow` → **`surface`** (blends with the screen — FAB + active pill anchor it), compact bar → **`surfaceContainer`** — both now Flutter defaults, no `backgroundColor` overrides. Verified against the brand: the mark's `primary` ring carries its own contrast; nothing depended on the tint. Surface-table use column updated |
| 7.3 | 2026-07 | **M3-compliance pass 2**: rail `minWidth` **96 → 80** (M3 rail container width); compact `NavigationBar` indicator pinned at its **64×32** Flutter default (56×32 is rail-only); fonts **bundled as .ttf assets** in `pubspec.yaml` (google_fonts runtime fetch = first-frame flash — the old "no fallback" claim was wrong); motion table mapped to **M3 tokens** (`Easing.standard` / `Easing.emphasizedDecelerate` + `Durations.*`, durations unchanged); icon weight pinned to **400 everywhere** (was "300–400", which invited the mixing bug); noted `surfaceTint` is scheme-completeness only (Flutter ≥3.22 dropped elevation tinting). Nav backgrounds (item 10) still open |
| 7.2 | 2026-07 | **M3-compliance pass** (7 fixes): checkbox/glance tap targets **44 → 48dp** (M3 minimum); all menus + the sync popover **radius 14/12 → extra-small (4)** (M3 menu default); Switch off-track **`secondaryContainer` → `surfaceContainerHighest` + `outline` border** (M3 default — off no longer reads selected); filled text fields **`surfaceContainerHigh` → `surfaceContainerHighest`**; bottom sheets **`surfaceContainerLowest` → `surfaceContainerLow`** (a sheet sits *above* content, never darker than the screen); all dialogs (pickers, Edit list, Add account) unified on **`surfaceContainerHigh`** to match the destructive confirm; settings/account group cards **radius 16 → medium (12)**, matching the shape table's card token (header ink clip follows). Surface-container table use-column updated to match |
| 7.1 | 2026-07 | **buttons: outlined/text labels are `primary`, not neutral `onSurface`** (M3 default) — pinned that the **leading icon shares the label colour**, and that a **destructive** outlined/text action swaps label + icon to `error` (Remove account, Clear logs). Recoloured every outlined button in the mock (Reconnect ×2, Send test, Copy logs → `primary`; Clear logs → `error`) |
| 7.0 | 2026-07 | destructive confirm dialog: **center the action buttons** to match the centered hero/title/body composition (was right-aligned, which read unbalanced under a centered hero) — Cancel + filled `error`, 12dp apart |
| 6.9 | 2026-07 | settings **sub-nav Accounts icon `cloud` → `account_circle`** (filled when selected) — the account concept is `account_circle` everywhere now; `cloud` stays reserved for sync state |
| 6.8 | 2026-07 | settings **sub-nav selected icon = filled (`FILL 1`)**, unselected outlined — same FILL-axis rule as the primary rail (v5.3), applied to the Settings sub-nav |
| 6.7 | 2026-07 | pinned **card-header icon treatment**: settings-group headers (Periodic refresh, Theme, Date & time, Task reminders, Mute) use a **bare role-tinted icon — no filled tile**; the filled tile is reserved for **entity/identity** rows (account = teal + `account_circle`, About app row). Removed the stray filled tile behind Periodic refresh in 10c so it matches the other settings cards |
| 6.6 | 2026-07 | fixed an account-tile **icon collision**: the tertiary (teal) account tile now uses **`account_circle`**, not `cloud` — `cloud`/`cloud_done`/`cloud_off` are reserved for the **sync-status line**, so tile and status glyph are no longer both clouds (one icon per concept) |
| 6.5 | 2026-07 | added the **destructive confirm dialog** spec (Remove account / Clear logs / future Delete): M3 alert dialog, optional `delete` hero, plain-question title, body that states the **local** consequence **and reassures the server copy is untouched** (required for CalDAV), Cancel (text) + a **filled `error`** confirm (not soft tonal), scrim/Esc = Cancel. Mockup **10j** |
| 6.4 | 2026-07 | finalised the expanded-account detail: light **“Connection” section label** + supporting line (replaces the interim “UPDATE PASSWORD”); **Save name reveals only on change**; **Password carries the app-specific-password hint** (matching the add dialog); pinned the **editable = filled / read-only = flat + `lock`** field convention |
| 6.3 | 2026-07 | corrected the expandable-header state-layer rule: it's a **full-header, full-height tap target clipped to the 16dp corners** (padding ≈ h24/v18), **not** a text-only sub-rectangle (which read as a cramped band against the tile + meta line). The **Switch and chevron layer on top with their own circular M3 state layers** — those halos are expected/correct, not carved out; chevron is an `IconButton`. The state layer still must not persist as a resting tint (v6.2) |
| 6.2 | 2026-07 | expanded account card: **removed the resting header background tint** (was a lighter fill that read as a stuck hover) — header + detail share the one card surface, separated by a **1px divider**; the header's only non-resting fill is the transient hover/press state layer |
| 6.1 | 2026-07 | expandable account cards: **header state layer must be clipped to the 16dp corners and scoped to the header row** (unclipped = square corner-band overflow; whole-tile ink bleeds onto the expanded detail on hover). Replaced the expanded detail's heavy `link`+`titleLarge` “Reconnect CalDAV account” heading with a light **“UPDATE PASSWORD” `labelSmall`** and tightened **Save name** to the Name field (10c/10g) — the account identity is already in the header above |
| 6.0 | 2026-07 | added the **layout — breakpoints & content width** section: full **M3 window size-class table** (Compact/Medium/Expanded/Large/Extra-large, Extra-large = **1600+**) and the **app-wide content-width rule** — content **fills the pane to the trailing margin through Large**, then at **Extra-large the trailing edge freezes** (content left-anchored, surplus → right margin, **not** re-centred; shared cap constant ≈ 1599-dp usable width). Reconciles the earlier no-cap decision (v5.9) with ultra-wide readability |
| 5.9 | 2026-07 | **removed the Settings content cap** (was `max-width:820`): settings group cards now **span the full content-pane width** to the trailing margin, consistent with the app-wide no-cap / full-width decision (9e, 17, v3.6) — Settings was reading narrower than the rest of the app |
| 5.8 | 2026-07 | **multi-account Accounts pattern**: one account stays **expanded** (inline reconnect/remove), **2+ collapse** to M3 expandable cards (`ExpansionTile`) — compact header (teal tile, name, host, sync line) with the enable **Switch kept on the collapsed row** (own hit area, toggles without expanding) + rotating chevron; accordion, one open at a time; disabled account = sync paused / data retained. Added mockups **10g** (one expanded) and **10h** (all collapsed) |
| 5.7 | 2026-07 | **added the `settings` section** to the doc (previously only referenced in passing): pinned the sub-nav sections + order (Accounts · Appearance · Notifications · About, sync folded into Accounts), pane/group-card anatomy, control-type mapping, the **dependent-controls dim-when-master-off** rule, and destructive-action confirms. Specced **Accounts** (teal `tertiaryContainer` account tile, sync-status line, periodic-refresh segments, reconnect card with **read-only server URL** + password reveal + `error` Remove), **Notifications** (master toggle dims dependents), and **About** (local logs + Legal group). Added master mockups **10c / 10d / 10e** |
| 5.6 | 2026-07 | pinned **rail layout order**: Today · Lists top group, **Settings bottom-aligned** with the **sync glance directly above it** in the footer (compact bar keeps all three inline, sync in the top-app-bar) — closes the gap that let Settings drift into the top cluster; added the Flutter recipe for bottom-pinning via `trailing:` + `Expanded/Align` with a hand-rendered `StadiumBorder` selected state (only `destinations:` get the auto indicator). Clarified a FAB hover **tooltip** is allowed — only the persistent under-icon label is banned |
| 5.5 | 2026-07 | added **Flutter implementation notes** to the navigation section — stock `NavigationRail`/`NavigationBar` with `useIndicator` + `StadiumBorder` indicator + `labelType.all` (icon-only pill, label outside), FAB as `leading`/`Scaffold.fab` with no label, sync glance as a trailing `IconButton` (circular state layer), fill-axis-only icon swaps via `material_symbols_icons`, and theming both once globally so nothing drifts per screen |
| 5.4 | 2026-07 | **fixed the desktop `NavigationRail` order** (was Lists · Today · Settings on the two-pane screens — reversed from the pinned **Today · Lists · Settings**) and **pinned the rail active-indicator / state-layer shape**: the `secondaryContainer` indicator is a **pill around the icon only** (56×32, label below/outside), the hover/press state layer takes that **same icon-only pill** — never a tall rounded rect around icon+label — the FAB has no rail indicator or label, and the footer sync glance stays a **circular** icon-button state layer, intentionally different from the destinations' pill |
| 5.3 | 2026-07 | **pinned the primary-navigation icon set** (`today` · `list_alt` · `settings`, `add` on the FAB) and clarified that **active vs inactive is the `FILL` axis of the *same* glyph**, never a different icon — the `settings` cog legitimately redraws between outlined and filled (hollow hub → solid), which is why the active gear can look like a "different" icon but isn't; FAB carries no destination label. Locked the **other axes equal across states** (same size/`wght`/`opsz`, only `FILL` flips) and noted the filled glyph's optical-weight bloom is expected — tame with `GRAD -25` on active, never by shrinking the font-size |
| 5.2 | 2026-07 | **merged Rename + List colour into one `Edit list`** (overflow Management group now `Edit list` · `Hide list`, two rows not three): name and colour are both identity edits, and one **Edit list dialog** lets the icon tile preview repaint live. Documented the dialog (live preview tile, filled name field, swatch grid shown as true tile previews with `list_alt`) and a **custom colour** entry — the last swatch is a `colorize`/conic cell that reveals a hue slider; the picked hue is run through the same tonal mapping (container ≈ tone 30, accent ≈ tone 80) so it's **muted to the theme, never raw**. Added the **custom-colour tonal-mapping sub-spec** — HCT hue-only capture, per-mode tone table (container 30/90, accent 80/40), chroma clamps (container ≤16, accent ≤36), hue-only storage re-derived through one `tileColorsFor()`, and the ≥3:1 accent-on-container contrast rule. **Clarified standards model**: the user picks **any** spectrum colour, the **raw** value is stored/synced to **CalDAV** (RFC 7986 `COLOR` / Apple hex), and the theme-muting is a **local render transform only**, gated by a **"Mute list colours to theme"** setting (default on, *to be implemented*) — off renders the raw colour. Documented the **Settings → Appearance** home for the toggle (M3 `Switch`, local/never-synced, default on) and its **raw → muted preview** — a **fixed built-in demo list** (saturated red, not a user list) so the before/after reads even when no real list has a colour set |
| 0.1 | 2026-06 | initial system — dark scheme, tasks only |
| 1.0 | 2026-06 | M3-first rewrite: light-tint dark `primary`, tertiary (teal) account role, Roboto Flex/Roboto type, full shape scale, tonal palettes + branding/future-modules folded back in |
| 1.1 | 2026-07 | added `warning` semantic (amber, via `ThemeExtension`) as the one sanctioned non-`ColorScheme` colour; documented the task-priority colour scale and the shared picker anatomy (date/time · recurrence · priority) |
| 1.2 | 2026-07 | added the **interaction & state-layers** section (M3 hover/focus/press/drag overlays, custom-tappable guidance, focus indicators); clarified the checkbox is 44dp/18dp and encodes due status only (priority lives on the flag) |
| 1.3 | 2026-07 | task rows are **flat at rest** (M3 list, not per-row cards) — resting `surfaceContainer` fill reserved for overdue and the selected row; reconciles the doc with the mockups |
| 1.4 | 2026-07 | **overdue rows are flat too** — urgency carried by the `error` checkbox + `error` metadata under the OVERDUE header, not a per-row fill (a filled card per overdue row stacks into a "slab" at scale); the only resting fill is now the selected row |
| 1.5 | 2026-07 | filter chips are **context-derived** (only lists with tasks, stable order, All always present, never strand a selection); **view options** (show completed, sort) moved out of the header into a list-pane `more_vert` overflow menu — show-completed is a checkable item, not a switch |
| 1.6 | 2026-07 | consolidated to **one overflow menu**: list-filter overflow folds into the same `more_vert` menu as a “Filter by list” section above View/Sort (no separate “tune” chip); documented the **completed-tasks** section (Completed group, filled `primary` checkbox, strikethrough, 0.6 opacity) and the `more_vert` active-dot |
| 1.7 | 2026-07 | documented the **trailing-indicator hierarchy** (flag 18 / recurrence `repeat` 14–16 / list dot 9; `repeat` glyph, not swap-arrows) and the **list-detail empty-state / no-auto-select** rule (empty detail pane on entry, selection on tap, deep-link exception) |
| 1.8 | 2026-07 | context-derived chips now = (lists with tasks) **∪ (selected lists)** ∪ All: a **selected list keeps its chip even when empty today** (checked, dimmed, `0`), so persisted default filters never silently drop; fall back to All only on explicit Clear. Added the **chip-row scroll spec** (pinned All + horizontal scroll, right/left edge fade, wheel→horizontal + drag on pointer devices, arrow-key traversal) |
| 1.9 | 2026-07 | defined **chip selection & persistence**: `savedFilter` (persisted, empty = All default) vs `activeFilter` (session); **All ≡ empty filter, mutually exclusive** with list selection
| 2.0 | 2026-07 | spelled out the **rendering** consequence of mutual exclusivity (an active list filter forces **All to the rest token** — exactly one chip reads "on"; All filled *only* in the All state) and **collapse-at-complete** (store empty the moment the set is full); documented the **menu checkbox primary token** (checked = `primary` fill + `onPrimary` check, not neutral grey) |
| 2.1 | 2026-07 | resolved the **All-state menu** ambiguity: Filter-by-list checkboxes mirror the *included* set, so **All state = every box ticked** (never All-lit-with-empty-menu); untick to filter to the rest, all/none both normalise to All. Menu ticks, chip fills, header count and body state all derive from one `activeFilter` — no three-way desync | (never both lit; selecting all lists collapses to All); **changing to a list persists, tapping All is a transient peek** that doesn't erase the saved default (restored on re-entry), with a "Viewing all lists" header cue while peeking |
| 5.1 | 2026-07 | brought the **ambient sync glance to weight 400** (was 300) so it matches the now-standardised icon family — it was the lone 300-weight glyph and read thin/off; it stays *ambient* via its smaller **18–20px size + `onSurfaceVariant`**, not a lighter stroke |\n| 5.0 | 2026-07 | pinned the **time-picker seed**: an empty task's time field seeds at the **next 5-minute increment** (round **up**, e.g. 07:52 → 07:55 — never nearest, so a due-time can't seed in the past), as an initial suggestion only (picker still allows any minute; M3 governs the picker UI, not the seed); an already-set time seeds with its existing value |\n| 4.9 | 2026-07 | pinned task-row **vertical alignment**: **row height is content-driven** (no metadata → shorter row, not the two-line height floating in a tall band); the **leading checkbox aligns to the title's *first line* per row** (`flex-start` + optical-center on line 1), independent of a meta subline — so single-line, two-line, and **mixed** lists all keep one straight checkbox column with each box correct against its own title |\n| 4.8 | 2026-07 | pinned two **icon-weight gotchas**: **one `wght` per list** (default `400`, the `.ms`/smart-list value — a tile icon at `300` reads thinner beside them); and **don't shrink `opsz` to the rendered px** (`opsz` tracks visual role, not size — small `opsz` thins strokes, so keep `opsz 24` on tile icons) |\n| 4.7 | 2026-07 | **Lists screen now auto-selects** on the two-pane (was no-auto-select): **restore last-selected list, else `Overdue` on cold start** — the detail pane is never dead space. Clarified this is distinct from **task views** (Today / task detail), which keep no-auto-select; the \"Select a list\" placeholder is now only the rare zero-lists fallback |\n| 4.6 | 2026-07 | corrected the **empty-selection-with-completed** layout: **top-anchored natural flow** (`ACTIVE · 0` reassuring line, then **COMPLETED · N** disclosure below in flow, expands **inline** and scrolls) — **not** a centered hero + bottom-pinned disclosure (which pushed content off / reflowed on open). The centered hero is reserved for the **truly empty** view (0 active AND 0 completed) |\n| 4.5 | 2026-07 | split the detail-pane **empty state into two** (same centered glyph+line treatment, different copy): **no selection** = "Nothing selected · Choose a task…"; **empty selection** (view selected, 0 active) = contextual copy — **never** "Nothing selected" — e.g. Overdue "Nothing overdue" / empty list "No tasks in this list yet", with the COMPLETED·N disclosure still accessible below |\n| 4.4 | 2026-07 | pinned **task-detail header action placement** (top-app-bar: leading = navigation only / empty on desktop; trailing = **primary action then overflow, overflow rightmost** — `[Mark complete] [⋮]` — never overflow at top-left) and the **task overflow menu**: `AppMenu`, flat, **Duplicate · Move to… · divider · Delete** (`error` red, confirm dialog); **Share removed** (no share/export in v1, matching the list menu) |\n| 4.3 | 2026-07 | simplified **menu anchoring to drop-below + near-edge-aligned** (superseding the 4.2 cover-the-trigger model): right-side trigger → menu **right edge = button right edge**, grows down-left; left-side trigger mirrors; flip above only if no room below; never overshoot past the button ("too far right" bug). Dropping below also removes the state-layer-sliver concern entirely |\n| 4.2 | 2026-07 | corrected **menu anchoring to be position-aware (auto-flip)**: the "top-right corner → trigger" rule only fit the right-edge `more_vert`; generalised so the pinned corner is chosen by available space (left-positioned Today filter pins **top-left**, opens down-right; right-edge triggers pin top-right), always **covering** the trigger, flipping vertically when no room below — via `MenuAnchor`/`showMenu`+`RelativeRect`, never a hardcoded corner |\n| 4.1 | 2026-07 | pinned the **shared menu standard**: every overflow/dropdown renders through **one `AppMenu` shell + row primitives** (`MenuSection`/`MenuCheckItem`/`MenuRadioItem`/`MenuActionItem`/`MenuFilterItem`) — no per-menu metrics; shell owns surface/radius/8dp padding/anchoring and a **shared leading + trailing slot** (labels on one x-axis, trailing marks on one axis); **section labels all-caps `labelSmall`** ("Sort by" is a bug); two trailing-state treatments (bare `check` for a checkable action vs trailing checkbox for a multi-select set), same primary-green + slot |\n| 4.0 | 2026-07 | pinned **menu leading-control patterns**: VIEW-group rows lead with a **checkbox** (live toggles); management-group rows **all lead with a glyph** (`edit`/`palette`/`visibility_off`), and a checkable action (Hide list) keeps its **leading glyph** + shows on-state as a **trailing `check`** — never a leading checkbox (which broke the icon column). Trailing indicators (colour dot / check) align by a **shared fixed-width slot**, not by content width |
| 3.9 | 2026-07 | switched the recurrence glyph from **`repeat`/`repeat_rounded` → `loop` (`Symbols.loop_rounded`)** everywhere (row marker, detail Repeat card, picker header, add/edit chip): `repeat` renders as a **two-arrow** mark at row size and misreads as swap/shuffle; `loop` is the true closed loop. Kept the `event_upcoming` guard for Upcoming |
| 3.8 | 2026-07 | pinned **icon-button menu anchoring**: the menu's **top-right corner aligns to the trigger's state-layer circle** so it opens **over** the button (circle beneath the surface) — no clipped sliver, no hardcoded offset; the tap ripple is fine, a *held* clipped state layer is the bug |
| 3.7 | 2026-07 | defined **smart-list criteria** (derived, attention-oriented, frequently-returned, not a duplicate destination) and revised the set to **Overdue · Upcoming · Flagged**: **Today dropped** (it's a nav destination — duplication), **Recurring → filter** (browse view, not attention), no Completed tile; and **removed the Today count pill** — all counts are **plain numbers on one right edge** (M3 drawer convention), emphasis by colour+weight not a container, selected row still a plain `onSecondaryContainer` number (never a chip) |
| 3.6 | 2026-07 | dropped the 720 content cap (too many special-case fixes): detail **rows span the full pane width**, right edge aligned with `more_vert`; **long titles single-line ellipsis-truncate** (full text in the task detail) instead of a width cap; full-width row state layer is fine; COMPLETED disclosure stays compact-left |
| 3.5 | 2026-07 | corrected 3.3's chevron call: the collapsed **“COMPLETED · N” disclosure groups label + chevron on the left** (compact subheader), **not** trailing-right — with short left-aligned rows and no trailing content, a right-edge chevron floats in empty space (trailing is only right for a full-width ExpansionTile) |
| 3.4 | 2026-07 | copy: added an **empty-list** row ("No tasks in this list yet.", not "No cached tasks") and a rule that **UI copy never leaks implementation detail** ("cached", "CalDAV", "sync queue") — the offline cache is invisible to the user by design |
| 3.3 | 2026-07 | superseded 3.2's “one content grid”: defined a **standard content width of `720`** — the **header spans the pane with `more_vert` pinned far-right** (top-app-bar style, not pulled inward), while the **task list is left-aligned and capped at 720** (never centred, doesn't drag the header in); the collapsed **“COMPLETED · N” chevron sits at the trailing (right) edge**, M3 expandable-section style, not beside the label |
| 3.2 | 2026-07 | corrected the detail-pane width rule (there's **no magic px** — header + rows share **one content column**; constraining the list but not the header is what made `more_vert` “float”) and added: the **trailing list-colour dot is shown only in multi-list views** (Today/Upcoming/Flagged/All/search) and **omitted in single-list detail** where every row is the same list (redundant) |
| 3.1 | 2026-07 | with **Show completed off = default**, completed isn't hidden without a trace: a **collapsed, tappable “COMPLETED · N” header** with an `expand_more` chevron expands the rows inline (omitted when N=0); the chevron and the overflow **Show completed** item are **one persisted state, two entry points** (can't disagree); detail task content is **width-constrained (~640–720)** so the trailing dot isn't marooned |
| 3.0 | 2026-07 | pinned the **list overflow menu** (`more_vert`, detail header): View group (Show completed / Sort by) + **Rename** and **List colour** only; **Hide list** is a **local-only, non-synced** checkable that removes the list from everywhere in-app **except Settings → account → Hidden lists** (the sole unhide point); **no forwarding / share / delete** in v1; smart lists get the View group only. Detail **meta line is count-only** (never the CalDAV account name) |
| 2.9 | 2026-07 | clarified Lists count badges: **selected-row badge lifts contrast** (`onSecondaryContainer` ≈`#D4E8D8`, not the dim unselected chip that vanishes on the green fill); the **`primary`-filled pill is Today-only** and holds Today's own count (Upcoming/Flagged = plain `onSurfaceVariant` number); Upcoming glyph is `event_upcoming`, never an arrow/swap shape |
| 2.8 | 2026-07 | pinned the **Lists screen**: smart lists (Today/Upcoming/Flagged) are compact **rows** with role-correct icons (Today `primary` + filled count pill, Flagged `error`) and **no permanent “Completed” tile**; **task lists are rows by default**, the wrapping 4-up **card grid only for a small set (≲ 6)**; **counts are active-only and consistent** (no 197/234/451 totals); an explicit **New list** entry point (FAB adds a *task*); two-pane detail uses **ACTIVE / COMPLETED · N** with the `repeat` glyph and a matching list-colour dot |
| 2.7 | 2026-07 | fixed two glance/toast details: the glance hover is a **circular 40dp state layer** (icon button, **not** the rail's pill indicator — the pill's horizontal excess was the “wrong padding”) with an 18–20px glyph; and pinned **snackbar metrics** — both sync snackbars are M3 `inverseSurface` (light) pills, **max ~344–600 wide, inset 16–24 bottom-left, never full-bleed** (a full-width dark bar reads as a system banner) |
| 2.6 | 2026-07 | pinned the **sync icon set** (Material Symbols Rounded, outlined, weight 300) and split **never-synced (`cloud_queue`)** from **offline (`cloud_off`)** so the two states aren't conflated: `cloud_done` synced · `sync` syncing/Sync-now · `cloud_queue` never-synced · `cloud_off` offline · `sync_problem` failed · `refresh` Retry · `link` Reconnect · `settings` open sync settings · `sync` per-task whisper · `error` inline failure |
| 2.5 | 2026-07 | pinned **glance sizing** (18–20px glyph, weight 300 — deliberately smaller than the 22–24px nav-destination icons, but a full 48×48 tap target with the M3 state layer) and **glance interaction**: **hover reads** (tooltip), **click acts** (state-adaptive popover with the status line + **Sync now**/**Retry**/**Reconnect** + “Open sync settings”) — never a silent force-sync on tap, never a straight jump to Settings |
| 2.4 | 2026-07 | pinned the **glance tooltip** (M3 plain tooltip via `Overlay` so the rail `ClipRect` can't clip it; anchor **right** of the icon, **above** as fallback, **never below** — collides with the Settings label; `bodySmall`/`inverseSurface`, 24 min-height, single line) and the **never-synced copy rule** (`lastSyncedAt` null → “Not synced yet”, never “Synced · not yet”; append the relative time only in the synced state) with a state→glance→detail copy table |
| 2.3 | 2026-07 | added **sync & offline status**: offline-first means a queued change is the *normal* state → **one ambient home in two tiers** — a **glance** in the rail footer / app-bar (glyph + one word/count; idle near-silent) and the **full detail** on the Settings account row, surfaced on hover/tap of the glance — **not** a per-row "Pending update" chip, a detail banner and a snackbar all at once. **No progress snackbar** (continuous status ≠ discrete event); **glyph rotates while syncing** (reduce-motion aware); **success is silent for automatic sync**, a "Synced" toast fires **only after a user-initiated** Retry/Sync-now; per-task pending is a 14–16px `onSurfaceVariant` whisper; **failure is the one loud state** — transient → M3 `inverseSurface` snackbar + Retry, persistent → inline `error` on the account row |
| 2.2 | 2026-07 | pinned the **high-priority icon tile to `errorContainer`** (was described only as an "error-tinted tile") so the four-level scale is a clean container/accent ramp (`surfaceContainerHigh` · `primaryContainer` · `warningContainer` · `errorContainer`); documented that the **priority picker never recolours the row by level** — severity is icon-tile-only and the selected option always uses the shared `primary` selection treatment, not a red row |
