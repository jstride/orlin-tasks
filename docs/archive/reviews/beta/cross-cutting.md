# cross-cutting — review

Items that recur across multiple screens. Fixing these once (centrally, via theme /
shared widgets) clears the same note in several of the per-screen reviews. Checked
against `DESIGN.md` (M3, dark-first, seed `#3D5A47`). `[P1]`/`[P2]`/`[P3]` as before.

---

## Text fields (off-spec everywhere)
Appears on: onboarding, account setup, settings → reconnect.
- [x] **[P2]** Fields render as fully-rounded boxes with no active indicator. M3
  filled spec (`DESIGN.md`): fill `surfaceContainerHigh`, **top corners 4 / square
  bottom**, bottom active indicator (`outline` at rest, `primary` on focus). The
  themed `inputDecorationTheme` already matches — these screens are using
  un-themed fields. Route them all through the theme so it can't drift.

## Buttons / CTAs (tonal where they should be Filled)
Appears on: splash, account setup, today detail.
- [x] **[P2]** Primary CTAs ("Connect your account", "Connect", "Reconnect", "Mark
  complete") read as low-contrast tonal pills. Primary action = **Filled**: bg
  `primary #9FD3AD`, label + icon `onPrimary #07391E`, full stadium, 40h. Unify on
  one themed Filled button; verify the label passes AA on the green.
- [x] **[P2]** Destructive actions ("Remove account", "Delete") use `error` red, not
  neutral styling.

## Vertical placement / responsive
Appears on: splash, account setup, all settings pages.
- [x] **[P1]** Content is **true-centred** vertically, so on tall/narrow windows it
  reads low with big gaps above and below (and risks clipping when short). Pattern:
  **top-anchor** content with a responsive top offset and let the page **scroll**;
  centre only when the window is short enough not to open a gap. Apply consistently
  to forms and settings pages.
- [x] **[P1]** Compact list–detail has **no way into detail/edit** (Today). Below the
  ~840px two-pane breakpoint, tapping a row should **push** a full-screen detail with
  a back arrow; the detail actions move into that screen's app bar.

## Date / time formatting
Appears on: today, lists, account/sync timestamps.
- [x] **[P1]** **One clock format app-wide**, read from the new Settings → Time format
  control (Lists still shows 24h "15:00" while other screens imply 12h).
- [x] **[P1]** **One human date rule everywhere** — relative for near dates ("Today",
  "Tomorrow", weekday this week, "Jun 26" this year), never raw ISO. In date-scoped
  views the date is implied by the group header → don't repeat it on every row.
- [x] **[P2]** Show a **time only when one is actually set**; never stamp a default.

## List colour (identity accent)
Appears on: lists, today, detail, chips.
- [x] **[P1]** Honour the (now harmonised) CalDAV list colour as **identity only** — a
  small dot / leading-icon tint in lists, the Today **trailing dot** (replacing "·
  Personal" text), the detail "List" field, and filter chips. It must **never** touch
  the checkbox or status — those stay semantic (`outline`/`primary`/`error`).
- [x] **[P1]** Add a **"list colour"** subsection to `DESIGN.md` (ingest → harmonise →
  where it may appear → seed-derived fallback) and resolve the existing assign-vs-
  honour conflict ("Work → primaryContainer" etc.).

## Voice / branding (no jargon, lowercase orlin)
Appears on: notifications, about, lists, list rows.
- [x] **[P1]** Strip **developer/CalDAV jargon** from user-facing copy: the
  Notifications "package identity / production builds" line, raw `CALDAV` URLs on
  Lists rows, "CalDAV lists" section labels. Humanise per the voice guide.
- [x] **[P1]** Product name is **orlin**, always **lowercase** (`DESIGN.md` branding) —
  fix "Orlin Tasks" on About; audit everywhere. Add "orlin by sindorin" attribution
  on About (sindorin smaller / lighter).

## Component coverage gaps in DESIGN.md
- [x] **[P3]** **Segmented buttons** are used heavily (refresh interval, theme, time
  zone/format, due-date fallback) but aren't documented. Add a component entry
  (selected = `secondaryContainer`/`onSecondaryContainer` + check; rest transparent)
  and theme centrally.
- [x] **[P2]** **Chips**: rest should be transparent + `outline` + `onSurfaceVariant`;
  selected = `secondaryContainer`, no border, `onSecondaryContainer`. Current rest
  chips look filled and selected text stays low-contrast — known `chipTheme` bug, fix
  once for the Today/Lists filter pills.

## Stray render artifact
Appears on: account setup, settings → accounts.
- [x] **[P2]** A thin colour **sliver bleeds in at the window edge** (teal earlier,
  green/purple on Accounts). Not part of any layout — track down the source (leftover
  rail indicator / overflowing child) and remove.
  - Resolved by disabling automatic desktop edge scrollbars in the app shell; covered
    by a source guard.

---

## Suggested order
1. Top-anchor + compact detail navigation. *(P1 — unblocks layout on every screen)*
2. One date/time + clock rule, wired to Settings. *(P1)*
3. List-colour model + `DESIGN.md` section. *(P1)*
4. Voice/branding sweep (lowercase orlin, de-jargon). *(P1)*
5. Themed fields, Filled CTAs, chip fix, segmented-button doc. *(P2–P3)*
6. Hunt the edge sliver. *(P2)*
