# orlin — TODO

> Source of truth: [Orlin design guide](../docs/DESIGN.md). Review history:
> `docs/REVIEW-2026-08-05.md`. Earlier checklists in `TODO/archive/`.

## §18 Task sorting

- [x] Label the A–Z sort **Title** in Today, lists and smart lists. Keep
      **Date created** for the old Manual order and honour the selection
      in regular lists.
- [x] [Check Title and Due time on device](CALDAV-COMPLIANCE.md#live-check-for-h30h32).

## §17 Task rows and selection

Orlin's [task item](../docs/DESIGN.md#task-item) and
[bulk selection](../docs/DESIGN.md#bulk-task-selection) rules apply Material 3
[list guidance](https://m3.material.io/components/lists/guidelines),
[contextual app bars](https://developer.android.com/develop/ui/compose/components/app-bars-dynamic)
and [confirmation dialogs](https://developer.android.com/develop/ui/compose/components/dialog).

- [x] Show an outlined bell beside a standalone reminder time. Keep the
      existing deadline display when a due date is present.
- [x] Save pending edits and close the detail panel or page on entering
      selection. Only checked rows retain the selection highlight.
- [x] Put Delete last in the selection menu, separated by a divider.
      Confirm the count and warn about whole repeating series. Exclude
      collapsed history from Select all and stop if a task changed during
      confirmation.

### Device checks

- [ ] **Reminder** — Clear only the due date of a flagged test task with a
      reminder. After sync and restart, check the bell and time in the user
      list, Flagged and Today when applicable. Check that a screen reader
      announces the reminder once and that adding a due date hides the bell.
- [ ] **Selection** — Edit a title, then right-click or long-press a different
      row. Check the saved title, closed panel and highlighted count. On a
      phone, choose Select from task detail and check the same list reopens.
- [ ] **Delete** — In a disposable list with two active test tasks (one
      repeating) and one completed task, collapse Completed. Select all,
      choose Delete and check the count of two and the whole-series warning.
      Cancel first. Confirm the selection remains, then delete the two test
      tasks. Sync and restart. Check only the completed task remains in the
      list on both clients.

## §16 Device checks and store submission (raised 2026-10-12)

Raised by the brand-art and store-asset work in
`docs/reviews/design-system-alignment.md` (C32, C34, B24, B26). Everything below
needs a real device, a real OS or a store console, so none of it can be closed
from the codebase.

### Device checks

- [ ] **Windows — startup splash.** Run a Windows build once and watch the
      first frames. `WindowsStartupWarmUp` (`lib/main.dart`) now paints the
      outlined wordmark with `CustomPaint` instead of a PNG mark and Roboto Flex
      text. It is plain canvas drawing with no new engine path, but commit
      `60d2450` was a first-frame rendering fix, so confirm: the wordmark is
      visible from the first frame, the two rings are distinguishable, the letters
      are crisp at 100% and at 150% / 200% display scaling, and there is no flash
      of a fallback typeface or an empty window before it appears.
      *First look (2026-10-12): the lockup sat left of the progress bar's centre
      because the wordmark box has empty space right of the letters. Fixed with
      `OrlinWordmarkPainter.centerContent` and enlarged to 300 wide — re-check.*
- [ ] **Android — adaptive icon.** Install a build on a device (ideally two
      launchers/OEM skins) and check the icon under the circle, squircle and
      rounded-square masks: the rings stay inside the safe zone and are not
      clipped, the `#171D19` background fills edge to edge, and on Android 13+
      with **Themed icons** on the monochrome layer renders as a single-colour
      ring pair. Also check a pre-Android 8 / non-adaptive launcher shows the
      rounded legacy PNG, not a square.
- [ ] **macOS — Dock icon.** Run a macOS build and compare the icon with other
      Dock icons at several Dock sizes. It is a plain rounded rectangle
      (824 px body, `rx` 185, 100 px margin, soft shadow), not Apple's exact
      continuous-curve squircle; if it reads as slightly off, regenerate it with
      the continuous-corner path in `orlin-design-system/tools/export-icons.mjs`
      (`macosIcon`).
- [ ] **iOS — home screen and Settings.** Confirm the 1024 / 180 / 120 / 87 / 58
      px renditions look right on a device (full-bleed, no black or white corners
      — the iOS mask is applied by the OS) and that Xcode's archive validation
      shows no "icon contains alpha channel" warning.

### Store submission

- [ ] **Re-check each store's current icon and graphic requirements** before
      uploading — the sizes and alpha rules change and sources disagreed on the
      Play icon. App Store (1024 px, RGB, no alpha), Google Play (512 px icon,
      1024 × 500 feature graphic, screenshots), and any others you submit to.
- [ ] **Review the Play feature graphic.** `assets/store/play-feature-graphic-1024x500.png`
      in `orlin-design-system` is the wordmark lockup centred on `#0F1512`; it is
      the one asset with real design latitude (tagline, a screenshot, a different
      background). Make the call, then re-run
      `node tools/export-icons.mjs ../orlin-tasks` if the master changes.
- [ ] **Microsoft Store logos — only if the Microsoft Store becomes a channel.**
      Not produced because the Windows route is winget (`docs/WINGET.md`). If
      that changes, the Store needs its own logo sizes (Square 44 / 150, Wide
      310 × 150, Store logo 50, plus scale variants); add them to
      `tools/export-icons.mjs`.

## §15 §14 verification + polish — CLOSED 2026-08-11

§14 verified from 3 screenshots (row hover, invalid Evening after Save, Today
Overdue). Tooltip now anchors to the trailing value/pencil cluster · the failing
Evening row carries an error outline with its value in the error role · every
Overdue timestamp is error-role including same-day times.

- [x] **Scope the validation message to the failure.** Now that the offending row
      is marked, reciting all three bands makes the user re-read rules that
      didn't fail. Name only the failing one — "Evening must be 18:00 or later" —
      and keep the full three-band sentence for when more than one row fails.

## §14 §13 verification — CLOSED 2026-08-11

§13 verified from 5 screenshots (hover, picker open, Today after drops, invalid
quick-set before/after Save). Flat full-row hover fill with no ink on the pencil ·
row released under the scrim · band validation fires on Save · new Afternoon
drops all read **13:00**. Three residuals:

- [x] **The row tooltip lands at the row's horizontal centre, ~600px from the
      pointer.** Making the whole row one target (correct, §13) also made the
      tooltip anchor to the row's centre, so "Edit Morning time" appears mid-card
      under the pointer's row, nowhere near the pencil the user is aiming at, and
      overlapping the gap above Afternoon. Anchor the tooltip to the **trailing
      value/pencil cluster** (or to the pointer) while keeping the *press target*
      the full row — target size and tooltip anchor are separate decisions.
- [x] **The validation message doesn't identify the offending row.** One combined
      sentence covering all three bands sits above the footnote while the Evening
      row still renders 11:00 in the normal `onSurfaceVariant` — nothing on the
      row itself says it's the problem. Mark the failing row (error-role value +
      error state on the row) and let the sentence stay as the explanation; with
      three near-identical rows, a message that names all three bands makes the
      user re-check each one.
- [x] **Overdue rows colour their date but not their time.** In Overdue, "4 Aug"
      and "Yesterday" render in `error`, while "09:30", "10:00", "12:00" (all
      today, all past, all in the same group) render in the normal metadata
      colour. Either every row in Overdue carries the error-role timestamp or
      none does — confirm which is intended and pin it, since right now the
      column looks like it holds two different kinds of task.
      **Pinned:** the entire due timestamp uses the error role, including a
      same-day time. Older date labels and same-day times have widget regression
      coverage.

## §13 Two behaviour bugs — CLOSED 2026-08-11

Rules pinned in DESIGN.md **v9.19**.

Implemented with regression coverage on 2026-08-11. Previously written
five-minute ladder values are not auto-repaired because the cache cannot
distinguish them from due times the user intentionally chose.

- [x] **Quick-set row: the press ripple sweeps horizontally across the row.**
      Pressing the pencil runs the *row's* ink from the touch point out to both
      ends, so a ~1200px row reads as a progress bar filling, and the animation
      is still running when the time picker opens. Two causes, both fixed by
      v9.19: (a) **one press target per row** — make the whole row the control,
      leave the pencil a static trailing glyph with no ink, and move the "Edit
      Morning time" tooltip onto the row; (b) **wide rows fade, they don't
      ripple** — rows over ~400px take a flat 10% layer cross-faded over ~100ms
      (`NoSplash.splashFactory`), with the origin ripple kept for buttons, chips
      and checkboxes.
- [x] **Release the press layer when the picker opens** so the row doesn't sit
      lit under the scrim (v9.19).
- [x] **Today drop assigns a 12:00 / 12:05 / 12:10 ladder instead of the group's
      quick-set time.** Eight tasks dropped into Afternoon came out at 12:00,
      12:05, 12:10, 12:15, 12:20, 12:25, 12:30 — the old "first free slot"
      rule, now removed from the doc. Per v9.19 every one of them should read
      **13:00** (the Afternoon quick-set from Settings → Tasks), with the drop
      position carried by manual order. **This one writes to CalDAV**: those
      invented minutes are real due times that sync to other clients and fire
      reminders, so it's a data bug, not a display one — check whether
      already-synced tasks need repairing.
- [x] **Validate quick-set values against their own band** on Save (Morning <
      12:00, Afternoon 12:00–17:59, Evening ≥ 18:00), not just against each
      other — otherwise a drop can eject a task from the group it landed in
      (v9.19).
- [x] **Check the sibling rows for the same double-target pattern**: Hidden
      lists (row + `Unhide`), Legal (row + trailing icon), Default list (row +
      dropdown). The same rule applies to each.

## §12a Settings review — follow-up — CLOSED 2026-08-11

Verification of §12 against fresh screenshots (all 5 screens + sync tooltip +
Task reminders off). 15 of 15 confirmed fixed; two residuals, both in the same
family as the items just closed.

- [x] **Notifications — the Permission card's supporting line is still a smaller
      size than its neighbours'.** The three *titles* now match (§12 fixed), but
      "Reminders are registered with your system when orlin starts…" renders
      visibly smaller than "Requests notification permission…" and "Tasks with a
      due time…". v9.18 covers the supporting line too: an info card is a group
      header, and its supporting line is the same `bodySmall` as the rest.
- [x] **Notifications — the Task reminders header block sits ~5px left of the
      other two cards'.** Title and supporting both start at ≈470 where Default
      reminder time and Permission start at ≈475. The `notifications_active`
      glyph is wider than `schedule`/`info`, so the icon→text gap differs. Fix
      the header block's icon slot to a **fixed width** so the text column is
      identical regardless of glyph, rather than letting each glyph set its own
      indent (this is the per-page half of the v9.18 content-column rule).
- [x] **Confirm the new Quick-set pencil is the tap target** (or that the whole
      row is, and the pencil is decorative). If both are tappable, or if the
      pencil's target is under 48dp, it lands in the same trap as the
      `visibility_off` glyph just removed from Hidden lists — a control-looking
      element next to the real control. → **Confirmed a real double-target;
      moved to §13.**

### Verified fixed

Content column reduced to two edges on all five screens (header block indents,
controls/rows/footnotes on the 24px padding edge) · Tasks footnote above Save,
Save last in the card, pencil affordance on all three rows · Notifications titles
unified and all three icons anchored to the title line box · Hidden lists on
colour dots · last-sync stated once, absolute time in the tooltip ("Last synced
Today, 10:30") · Server URL label/value/caption on the filled fields' text column
· About reads "orlin tasks" with the ring-mark tile, version under the name, logs
disclaimer with the buttons, Clear separated from Copy, Legal card present with
`open_in_new` + `chevron_right` · mute sample renamed "Sample list" · dependent
cards dim correctly when Task reminders is off.

## §12 Settings screens — review pass — CLOSED 2026-08-11

From a five-screen pass over Accounts / Appearance / Tasks / Notifications /
About. Rules pinned in DESIGN.md v9.18.

Implemented and covered by widget regressions on 2026-08-11. `flutter analyze`
and the complete `flutter test` suite pass.

### Layout — the systemic one

- [x] **Every settings card has three left edges; it should have two.** On Tasks
      the section description sits at the icon indent (~66), the rows at ~66, and
      the trailing footnote at the card padding edge (24). Appearance splits the
      same way (segmented controls at 438, prose at 474). Per v9.18: the header
      block indents together, **everything else** — controls, rows, sub-labels,
      helper prose — sits on the **24px padding edge**. This is the fix for the
      "Save button looks mis-aligned" report; the button was never the problem.
- [x] **Tasks → Quick-set times: the footnote is below the Save button.** Move
      "Today's Overdue/Morning/Afternoon/Evening grouping thresholds are fixed…"
      **above** Save, directly under the Evening row, and let Save be the card's
      last element (v9.18).
- [x] **Notifications has two title sizes.** "Default reminder time" renders
      visibly larger than "Task reminders" and "Permission and platform
      behaviour". All three are group headers → one `titleLarge` (v9.18).
- [x] **Notifications header icons anchor differently per card.** The clock
      aligns to the title's cap; the bell and `info` centre against the whole
      title+supporting block. Anchor all three to the title's line box (v9.18).

### Accounts

- [x] **Hidden lists: drop the leading `visibility_off`, add the list colour
      dot.** It repeats the group header and, being the Hide action's own glyph,
      reads as a dead control beside the live **Unhide** (v9.18).
- [x] **The last-sync time appears twice.** "Synced · 26 min ago" in the header
      and "Last sync: Today, 08:00" above Reconnect. Keep the relative line; move
      the absolute timestamp into its tooltip (v9.18).
- [x] **Server URL text sits ~5px left of the Name and Password fields.** The
      flat container is correct (read-only = flat + `lock`); the **text column**
      must still match the filled fields above and below, caption included
      (v9.18).
- [x] **Whitespace band between Remove account and Hidden lists** is larger than
      any other gap on the page — check it's the intended section break and not a
      doubled margin.

### About

- [x] **Name reads "orlin"; it must read "orlin tasks"** — matching the window
      title and every other surface (v9.18).
- [x] **Identity row uses a bare `info` glyph.** It's an identity row, so it
      takes the **filled tile** exception, and the tile should carry the **orlin
      ring mark** — `info` is the sub-nav icon for the section, not the app's
      avatar (v9.18).
- [x] **Version and the logs disclaimer are one sentence.** Split: version under
      the name, "Logs stay on this device…" with the log buttons (v9.18).
- [x] **The Legal card is missing.** DESIGN.md §About specifies Privacy policy
      (`open_in_new`) + Open-source licenses (`chevron_right`) — table stakes for
      a privacy-first app. Never implemented.
- [x] **Clear logs sits flush against Copy logs.** Separate the destructive
      action from the benign ones (v9.18).

### Tasks

- [x] **Quick-set time rows have no edit affordance.** The times read as static
      labels, yet the card carries a Save button — make the editable part look
      editable.

### Appearance

- [x] **The mute preview's demo list is named "Garden Club", which is also the name
      of a real (hidden) list.** The preview is a fixed built-in demo and behaves
      correctly, but the collision makes it look data-bound — and makes a hidden
      list appear to resurface outside Settings → account. Rename the sample
      (v9.18).

### Checked and correct — not to be re-raised

- The **butted raw → muted swatch pair** with a single caption is the spec
  (§appearance settings — the mute toggle); don't split it with a gap and arrow.
- The **flat, unfilled Server URL** field is the spec (editable = filled,
  read-only = flat + `lock`); only its text column is wrong.
- Segmented buttons are **content-sized**, not stretched — correct on all three
  screens that use them.

## §11 Hover vs selection dividers — CLOSED 2026-08-10

✅ **Normal Today** — hovering *Water the seedlings* keeps the hairlines above
(≈607) and below (≈678); the list's rhythm no longer changes as the pointer moves.
✅ **Selection mode** — same row selected, same two hairlines present.
✅ **Adjacent selections** — *Clean the brushes* and *Label the paint tins* are both filled, and the boundary between them is marked by the
**fills' own edges** with no hairline drawn, exactly as v9.13 specifies. Every
boundary in the column is marked; none is marked twice.

Hover, press and selected now share one rule (v9.17).

Before the fix, hovering removed the dividers in normal mode and preserved them
in selection mode. **DESIGN.md never said hover hides the hairlines** — the only rule is
§bulk selection's (v9.13), which was scoped to selection and so left hover
unspecified.

- [x] **Make hover follow the selection rule** (now v9.17: state-agnostic).
      Selection mode already proves the geometry works — fill on the content box,
      hairline outside it — so this is applying the same construction to the
      non-selection path, not new work. A list whose rhythm changes as the pointer
      moves reads as a rendering fault, and it's the more visible of the two
      because hover happens constantly.

## §10 Bulk selection — selected row — CLOSED 2026-08-10

✅ **Fill only, no outline** — the stroke is gone (v9.12).
✅ **Fill is on the column content grid** — ≈116→630, matching the hairlines.
✅ **Fill spans the row's content box** — ≈747→818, full height minus the divider.
✅ **Dividers survive selection** — the hairline above the selected row (≈742) and
below it (≈820) both render, so the list's 71px rhythm is unbroken through the
selection. This was the v9.12 defect; it's now geometry rather than paint order.
✅ **Contextual bar** sits in the header box: flat, no card, `close` on the leading
margin, `more_vert` last.

### Already settled, noted so it isn't re-raised

- The selected checkbox being a filled green check identical to a completed
  task's is M3-consistent (same checkbox component) and stays.
- **Rounded fill + hairline coexist** by making the fill the row's *content box*
  (pitch minus the 1px divider), not the full pitch — don't "fix" it back to full
  pitch, that's what swallowed the dividers.

## §9 Repeat dialog — option-row hover — CLOSED 2026-08-07

✅ **Height** — the layer now fills the 48px row pitch and centres on the row
(≈251).

✅ **Shape** — radius-12, symmetric 8px inset each side of the content box.
✅ **Leading inset** — row fill starts ≈50, radio's 40dp target ≈62→102: exactly
12px to the state-layer edge, target fully contained (v9.16).

- [x] **The layer is still ≈7px shorter than its row.** Row pitch is 48px (centres
      145 / 193 / 241 / 289 / 337) but the fill runs y≈221→262 — ≈41px. A state
      layer *is* the target, so it should paint the full 48dp height; a 41px band
      in a 48px row leaves a gap between adjacent hovers and understates the hit
      area.

✅ **Shape fixed** — the layer is radius-12 and on the dialog's content grid
(≈90→590 against a content box of ≈87→593).

- [x] **The radio's target overhangs the row it sits in.** Radio centre ≈104 → its
      40dp state layer spans ≈84→124, but the row fill starts at ≈90 — so the
      control's own target crosses outside the shape meant to contain it. That's
      what reads as tight, and the radius-12 corner exaggerates it. Per v9.16:
      ≥12dp from the row's leading edge to the control's **state-layer** edge —
      here that puts the radio centre nearer ≈119 than ≈104.
- [x] **The row is ≈41px tall; option rows keep the 48dp minimum** (v9.16). Fill
      runs y≈240→281. This is a target-size issue as much as a spacing one.

- [x] **The radio row's state layer is a square-cornered band.** Hovering `Daily`
      paints a hard-edged rectangle where every other row in the app uses a
      radius-12 shape-matched layer. §interaction has always required shape
      matching; v9.15 now says explicitly that a square band is never valid and
      that dialog option rows take the same radius as a task row. This is the third
      place the layer has drifted (Today columns, narrow list rows, now dialogs) —
      worth fixing at the shared component rather than per-surface.
- [x] **It also isn't on the dialog's content grid.** The fill runs ≈85→583 inside
      a dialog whose 24px padding puts content at ≈79→590 — 6px in at the left,
      7px short at the right, and it doesn't line up with the radio's own 40dp
      state-layer edge (≈77) either. Pick one: the dialog content box.

## §8 Header tooltips & sync menu (raised 2026-08-07)

✅ **Sync menu right margin fixed** — at Compact the menu now runs ≈268→548 against
a window edge of ≈608, with all four corners rendering.
✅ **Rail glance still opens to the right** at Expanded (menu ≈90→370 beside the
rail) — the rail-specific exception survived the below-anchor change.
✅ **Chip strip** — the trailing chip now fades rather than slicing.

### Verified 2026-08-07 ✅

`View options` now aligns its **trailing edge to `more_vert`'s state-layer
trailing edge** (≈608 vs ≈606) instead of clamping ≈45px in · both tooltips clear
their state layer by the same amount · sync menu sits on a visibly distinct
container tier against the page · status header de-emphasised with a divider · all
three rows share one icon inset (≈345) and one label inset (≈371) · divider spans
the full menu width.

### Open

- [x] **The sync menu has no right margin — it's flush to the window edge.** At
      Compact it spans x≈290 → ≈540 against a window edge of ≈540, so the right
      rounded corner is clipped away while the left one renders normally. A menu
      must clear the window edge by at least the **same trailing margin its anchor
      uses** (M3: 8–16dp minimum). Right now the label padding is also effectively
      asymmetric — a full inset on the left, none on the right.
- [x] **§6 chip strip — still reads as a hard slice.** In the Compact shot
      `Personal` is cut mid-word at the window edge with a full-strength border and
      no visible fade. If a fade was added it's too subtle to register; it needs to
      be legible enough to say "scroll me" rather than "broken" (v9.12).

✅ **Menu anchoring fixed** — it now opens below the header icons (y≈130 vs the
icon row at y≈88), so the glance and `more_vert` both stay visible.

- [x] **`View options` isn't aligned to its icon.** Tooltip centre ≈457 against a
      `more_vert` centre of ≈477 — pushed ~20px left, and sitting ≈45px in from the
      window edge. It's being edge-clamped far too eagerly. For the **last trailing
      action**, align the tooltip's **trailing edge to the icon's state-layer
      trailing edge**, or clamp at a fixed 8–16px window margin — not an arbitrary
      45. The glance tooltip beside it *is* centred, which is why this one reads as
      broken.
- [x] **Sync menu block insets are asymmetric** — ≈12px above the status header,
      ≈17px below the last row. One vertical inset top and bottom.
- [x] **The status header's own padding doesn't match the item rows'.** Its icon
      and label sit on the same left inset ✅, but the row's height and internal
      padding are ad hoc rather than a shorter, deliberate header metric. Pin it:
      header rows get their own height, applied consistently wherever a menu has
      one.
- [x] **Check the menu's elevation tint.** It reads flat against the background.
      Per §surface containers, dark-mode elevation is expressed **through the
      surface-container tier, never a drop shadow** — so the menu should sit on
      `surfaceContainer` `#1B211D` against the `surface` `#0F1512` page. Verify it
      isn't painting `surface` on `surface`. (Correcting my earlier note: do **not**
      add an M3 elevation-2 shadow — this theme doesn't use shadows.)

### DESIGN.md gap

- [x] **`inverseSurface` / `inverseOnSurface` aren't pinned.** §tooltips and
      §snackbars both name them, and the colour table lists `inversePrimary`
      `#3A6B4C` — but not these two, so every tooltip and snackbar is being built
      from an unpinned value. Add both to the §dark scheme table.

## §7 Repeat dialog (raised 2026-08-07)

> **Mockup: `Repeat Dialog v2.dc.html`** — two states side by side (Ends · Never,
> Ends · After N) showing all of the below applied.

### Verified 2026-08-07 ✅

Editable interval field · `week` dropdown gone · Monday-first day strip · Ends as
a `Select` · no nested card · no `X` · no permanent divider · one inset scale
(radios x≈68, nested content x≈100, fields x≈145) · **Monthly reuses the row
verbatim** ("Every [1] month", no day strip) — the shared-row change worked.

### Open — day chips

✅ **Both closed 2026-08-07.** Unselected chips have their 40dp outlined circles
back with legible labels; `Every 2 weeks` pluralises correctly; the `Saturday`
tooltip disambiguates the S/T chips and is centred on its chip.

- [x] **Minor: the day-chip tooltip overlaps its chip.** `Saturday` starts at
      y≈411 against a chip whose circle ends at y≈419. §8 pinned a fixed gap below
      the **state layer** for the header tooltips — same gap here.

- [x] **Unselected day chips lost their container.** Only the selected `M` has a
      shape; `T W T F S S` are bare letters with no outline and no bounds, so
      nothing but the selected day reads as tappable — and the 40dp target is
      invisible. The approved mockup gave every chip the same 40dp circle
      (`outline` `#8A938A` border when unselected). M3's day selector keeps one
      shape across all states; only the container fill and label colour change.
- [x] **Unselected day labels look below the contrast floor.** They read ≈`#5A625B`
      against `surfaceContainerHigh` `#262C27` — roughly 2:1, where the token for
      an unselected-but-enabled label is `onSurfaceVariant` `#9DA59C`. If these are
      meant to look disabled they shouldn't be dimmer than M3's 38% disabled state
      either; if they're enabled, they're simply the wrong token.

### Can't verify from these shots

- [x] **Noun pluralisation** — every screenshot shows interval `1`, so "week" /
      "month" are correct singular. Needs one shot at `2` to confirm it reads
      "weeks", not "week".
- [x] **Day-chip tooltips** (the S/T ambiguity fix) — needs a hover.

### Blocking

- [x] **The interval can't be set.** In "Every **1** week" the `1` renders as bare
      text with no field affordance, so a fortnightly or 3-weekly repeat is
      impossible. Same defect on "After **10** occurrences". Both need a real
      editable number field (M3 outlined text field, numeric, min 1, narrow —
      ~72px), visually matched to each other.
- [x] **The `week` unit dropdown is disabled *and* redundant.** It's greyed out and
      unusable, and the radio above already says Weekly — so it restates the
      choice while offering no choice. Drop it and make the row read
      **"Every [ 1 ] weeks"**, with the noun pluralising off the value. The same
      row then works verbatim for Daily / Monthly / Yearly.

### Correctness

- [x] **The day strip starts on Sunday, ignoring the locale week start.** DESIGN.md
      v8.1 pins date grids to `MaterialLocalizations.firstDayOfWeekIndex`; this
      strip is hard-coded `S M T W T F S`. On a UK locale it must start Monday.
      Two components disagreeing about where the week begins is a real bug, not a
      cosmetic one.
- [x] **`S`/`T` are ambiguous** — two S's and two T's with nothing to tell them
      apart. Add a tooltip per chip (Sunday / Saturday…) and the `aria`/semantic
      label; the visible glyph can stay single-letter.

### Structure — needs a decision

- [x] **Nested radio groups.** "Ends: Never / On a date… / After N" is a radio
      group living *inside* a radio option (Weekly) of another radio group. Two
      levels of radio is hard to scan and hard to navigate by keyboard. Suggest
      **Ends becomes a `Select`** ("Never" / "On a date" / "After N occurrences")
      with the date or number field revealed beside it — one control, one line,
      no nesting.
- [x] **The options panel is a nested container inside a dialog.** The Weekly
      branch sits in its own filled card, so the dialog has a surface within a
      surface. M3 dialogs are a single surface — the branch's controls should sit
      directly on the dialog with indentation and spacing doing the grouping.

### Minor

- [x] **`X` and Cancel do the same thing.** A dialog with explicit Cancel/Save
      actions doesn't also need a close affordance in the header — M3 uses one or
      the other. Drop the `X`.
- [x] **The divider above the actions is permanent.** In M3 that line appears only
      when the content scrolls under it; this content fits, so it should be absent
      (or the dialog should genuinely be scrolling).
- [x] **Inset grid inside the dialog.** Outer radios at x≈632, panel labels at
      x≈681, nested radios at x≈690 — three left edges. One inset scale.

## Review 2026-08-07 (final) — tooltips verified

✅ **Both tooltips are now the M3 plain tooltip** — light `inverseSurface` pill,
`inverseOnSurface` `bodySmall`, single line, on both the sync glance and
`more_vert`.
✅ **Both anchor below**, matching each other and the app-bar rule.
✅ **Sync menu status header** is now visually non-interactive — dimmed
`labelSmall` with a divider before Sync now / Open sync settings.

**All items from the original nine-point review, and every follow-up raised since,
are closed.**

### One small thing, if you're back in the header

- [x] **The two tooltips clear their icons by different amounts.** `View options`
      overlaps the top of `more_vert`'s 40dp state-layer circle, while
      `Synced · 3 min ago` sits clear of the glance's. Same fixed gap below the
      **state layer** (not the glyph) for both. Cosmetic only. **Resolved:** both
      tooltip containers now clear their state-layer bounds by 8dp.

## Review 2026-08-07 (later) — tooltips

✅ **5 — sync glance at Compact.** Now in the top app bar, left of `more_vert`
(last trailing action preserved), with the rotating glyph for in-flight sync and
the full menu on click. Last of the original nine.
✅ **Leading icons on the margin.** `close` and `arrow_back` glyphs now start on the
content edge (≈135) with the title pushed right.

### Completed — tooltip consistency (v9.14)

The two icons sitting **next to each other** in the Compact Today header disagree
in all three respects:

| | sync glance | `more_vert` |
|---|---|---|
| container | **light** (`inverseSurface`) ✅ | **dark** panel ❌ |
| anchor | **above** the icon | **below** the icon |
| copy | "Synced · just now" (status) | "View options" (action) |

- [x] **Use the M3 plain tooltip everywhere.** The dark `surfaceContainer` tooltip
      on `more_vert` isn't one — on a dark background it reads as a floating panel.
      Both should be the light `inverseSurface` pill with `inverseOnSurface`
      `bodySmall`.
- [x] **One anchor per surface — app-bar tooltips open below.** The glance's
      "anchor right, never below" rule is **rail-specific** (it guards against the
      `Settings` label); in a header there's nothing to collide with, so it should
      match its neighbour and open below.
- [x] The copy difference is **correct as-is** — the glance is the one control
      whose tooltip is deliberately a status readout, since reading sync state
      without opening the menu is the point of a glance. Now written into §tooltips
      as an explicit exception so it doesn't get "fixed".

### Worth a look

- [x] **The sync menu's first row is a status line styled as a menu item**
      ("Synced · 1 min ago", with an icon, same metrics as **Sync now** below it).
      If it isn't clickable it shouldn't look identical to the two rows that are —
      M3 would make it a non-interactive menu header. **Resolved:** it is now a
      semantic, non-interactive header with `labelSmall` status typography and a
      divider before the actionable rows.

---

## Review 2026-08-07 — all items closed

✅ **Contextual bar is the header now.** Flat, no container fill, no radius, no
elevation; `close` ≈137 / `more_vert` ≈1688 against a row grid of ≈120→1690. At
Medium it correctly takes the two-row form (icons on the top row, "4 selected"
below), matching the pushed-route header at that width.
✅ **Hairlines — correct as shipped** (rule refined in v9.13). Every boundary is
marked: a hairline where at least one side is unfilled, and the fills' own edges
between two adjacent selected rows. Two filled rows need no line between them; the
defect was a boundary with *no* marker, which is gone.
✅ **7 — dead space fixed.** Settings → Tasks at ≈642 now starts at the top (back
arrow y≈121, title y≈163) instead of floating mid-screen.
✅ **6 — chip fade.** The trailing partial chip now fades out rather than being
sliced (clearest in the All-filter shot).
✅ **Compact `NavigationBar`** — Today · Lists · Settings with the active pill, FAB
above it at the bottom-right.

### Open

- [x] **5 — the sync glance is still missing at Compact.** In the <600 shot the
      rail (and its cloud icon) is correctly gone, but the Today header carries
      only the title, date line and `more_vert` — no sync status anywhere, so it's
      unreachable below 600. §navigation requires it to **move to the top app bar**
      when the rail's footer disappears. This is the last item from the original
      nine.

### Minor — worth a look while you're in the header

- [x] **Leading icons sit ≈10px inboard of the content edge.** `close` in the
      selection bar and `arrow_back` on the pushed Settings route both start their
      glyph ≈130/≈137 against a content edge of ≈120/≈128. M3 puts the nav icon's
      **glyph** on the leading margin (and pushes the title right instead) — the
      same optical-edge rule already applied to the trailing `more_vert` in §0b.
      Low priority, but it's the mirror of the bug §0 spent four passes on.

---

## Review 2026-08-06 (evening) — all 9 closed

✅ **1 — empty chips.** `Wildlife` and `Garden` now render as ordinary uncounted chips
while unselected, under both All and Personal.
✅ **2 — single-list filter.** Personal now reads `18:10` with no "· Personal" and
no dot, matching Work. Multi-list views (Overdue) correctly keep both.
✅ **3 — quick-add.** The text-field underline is gone; focus is the
`surfaceContainerHigh` fill only.
✅ **4 — selected rows.** Fill only, no outline.
✅ **9 — snackbar + footnote.** `Saved.` now clears the rail; the Tasks footnote
wraps to two lines.

### Completed

- [x] **NEW — the contextual selection bar is a raised card, not the header**
      (v9.12). It renders as a rounded, filled container floating inside the
      content area (≈122→1697, ≈70px tall) where the header it replaces has no
      container at all — hence "too big". It must occupy the **same box** as the
      §page header: same top offset, same height, same margins, flat `surface`, no
      radius, no elevation, no inset of its own. This is also why `close` (≈134)
      and `more_vert` (≈1693) sit off the row grid — **it fixes item 8 too**.
- [x] **NEW — selection mode leaves ragged hairlines** (v9.12). Unselected rows
      keep their dividers, selected rows lose theirs, so the list turns
      gap-toothed as you select. The hairline belongs to the **list**, not the
      row: every row keeps its divider regardless of selection state.
- [x] **6 — chip strip still hard-clips.** At ≈740 wide, `Garden` is sliced
      vertically at the pane edge with no fade (v9.12: scroll + trailing fade,
      never a sliced pill, never wrapped).
- [x] **7 — dead space is still there at narrow.** Settings → Tasks at ≈732 wide
      centres the pane's content vertically: ≈340px of empty space, then the back
      arrow at y≈386 and the title at y≈438. Content starts at the shared header
      top offset at **every** size class (v9.12). Wide and ≈1200 are correct ✅.
- [x] **5 — Compact sync glance: still unverified.** Both narrow shots are ≈732–740
      wide, i.e. Medium, where the rail (and its sync cloud) is correctly present.
      Needs a **<600** window.

### Settled — do not revisit

- **Mark complete stays in the bulk overflow.** Selection mode already costs one
  tap per row, so bulk-completing a handful saves nothing; the case that pays is
  **Select all → Mark complete**, both in the same menu. Surfaced slots go to
  reschedule / move / flag, which have no worthwhile per-row equivalent. (v9.11)
- **Chips are a filter control** — every non-hidden list gets one, including empty
  ones, or an empty list becomes unreachable. (v9.10)
- **Account tile** = `tertiaryContainer` + `account_circle`. (§settings)
- **Nested state layers stack** — hovering a row's checkbox lights both. (§interaction)
- **Task-detail title** = `headlineMedium` (28), wraps to three lines. (v9.7)
- **Reminder is never `error`-tinted**; only an overdue Due date is. (v9.5)

---

## Completed — final list (2026-08-06)

§0–§6 and the nine final fixes below are closed. Every rule is covered by the
implementation and regression tests.

### A. Rules the app diverges from

1. **Empty chips — dashed + `0` must be exclusive to the *selected* chip.** Under
   the Personal filter, `Wildlife 0` and `Garden 0` wear it while unselected; under All
   the same lists render plain. One list, one emptiness, two treatments — and it
   puts mixed counts back in one row. (§chips, v9.10)
2. **Single-list filter behaves differently per list.** Work → rows read `09:30`,
   no list name, no dot ✅. Personal → rows keep `· Personal` **and** the dot, at
   both wide and Compact. Same rule, two outcomes. (§completed tasks)
3. **Quick-add's focused state adds a text-field underline.** The row must stay
   flat and read as part of the list; focus adds only the `surfaceContainerHigh`
   fill, shape-matched to the row. Drop the green indicator. (§quick add)
4. **Selected rows in bulk mode carry an outline as well as a fill.** M3 selected
   list items use a shape-matched state layer only — a stroke reads as a focus
   ring, and it's the one place in the app a row gets one. If it exists to separate
   selection from hover, raise the fill opacity instead. (§interaction & state
   layers)

### B. Compact / Medium

5. **Compact loses the sync glance.** When the rail's footer disappears, sync
   status **moves to the top app bar** — the Compact Today header carries only
   `more_vert`, so sync state is unreachable below 600. (§navigation)
6. **Compact hard-clips the chip strip.** "Shopping" is sliced at the pane edge
   with no fade or scroll affordance, so it reads as broken rather than scrollable.
7. **Medium (≈860): Settings → Tasks has ≈347px of dead space** above the back
   arrow — pane starts y≈40, first content y≈387. Content begins at the shared
   header top offset. (§page header)

### C. Margins & polish

8. **The contextual selection bar bypasses the shared header margins** —
   `more_vert` ends ≈1688 against a row box ending ≈1705; `close` starts ≈137
   against rows at ≈127. **§0e's assertion must cover the contextual bar**, not just
   the normal header — otherwise this is the next thing to drift.
9. **Minor:** the `Saved.` snackbar sits on top of the rail's Settings destination
   (it should clear the rail); the Tasks footnote runs ≈113 characters on one line
   in the wide window (~72–80ch, v9.9).

### Settled — do not revisit

- **Mark complete stays in the bulk overflow.** Selection mode already costs one
  tap per row, so bulk-completing a handful saves nothing; the case that pays is
  **Select all → Mark complete**, both in the same menu. Surfaced slots go to
  reschedule / move / flag, which have no worthwhile per-row equivalent. (v9.11)
- **Chips are a filter control** — every non-hidden list gets one, including empty
  ones, or an empty list becomes unreachable. (v9.10)
- **Account tile** = `tertiaryContainer` + `account_circle`; not `cloud`, not
  `primary` green. (§settings)
- **Nested state layers stack** — hovering a row's checkbox lights both the row and
  the checkbox; don't suppress the row. (§interaction)
- **Task-detail title** = `headlineMedium` (28), wraps to three lines, never
  truncates. (v9.7)
- **Reminder is never `error`-tinted**; only an overdue Due date is. (v9.5)

### Verified closed

§0 shared page header · §1 drawer (modal, effective-width re-fit, scroll-anchored
selection) · §2 task rows (checkbox on the title's first line, derived overdue
tint, single-list dot/name, state layers) · §2a collapsed-pane back arrow ·
§3 filtered-empty state · §4 nav-list rows, segmented buttons, paragraph measure ·
§5 code checks · §6 Tasks settings, save feedback, Compact `NavigationBar`.

---

## Review 2026-08-06 — §6 screens + Compact

✅ "Viewing all lists" removed from the Today supporting line.
✅ **Settings → Tasks renders** (Default list, Quick-set times, Save) and **Save now
confirms** with a `Saved.` snackbar in the `inverseSurface` pill.
✅ **Compact (<600) `NavigationBar`** — Today · Lists · Settings inline with the FAB
above it; single stacked list; back arrow on the pushed Tasks route.

### Outstanding — correctness

- [x] **Empty-chip treatment contradicts v9.10.** Under the **Personal** filter,
      `Wildlife 0` and `Garden 0` render dashed/dimmed with counts even though they are
      **unselected**; under **All** the same two lists render as ordinary chips with
      no count. Same list, same emptiness, two treatments depending on which *other*
      chip is selected — and it reintroduces mixed counts in one row. Per §chips the
      dashed + trailing `0` is **exclusive to the selected chip**.
- [x] **Single-list filter drops the list encoding inconsistently.** With **Work**
      selected, rows read `09:30` — no "· Work", no dot ✅. With **Personal**
      selected, rows read `18:10 · Personal` **and** keep the colour dot, at both
      wide and Compact. Same rule, two outcomes.
- [x] **Compact: the sync glance is missing.** §navigation says that when the rail's
      footer disappears, sync status **moves to the top app bar**. The Compact Today
      header carries only `more_vert`, so sync state is unreachable at this size.
- [x] **Compact: the chip strip hard-clips mid-chip.** "Shopping" is cut vertically
      at the pane edge with no fade or scroll affordance — it reads as broken rather
      than scrollable.
- [x] **Medium (≈860): Settings → Tasks has ≈347px of dead space above the back
      arrow.** The pane starts at y≈40 but its first content sits at y≈387. Content
      should begin at the shared header top offset (§page header).

### Outstanding — minor

- [x] **The `Saved.` snackbar sits on top of the rail**, covering the Settings
      destination. §snackbars requires it to preserve its inset from the
      master/detail divider — it should clear the rail, not overlap it.
- [x] **Tasks footnote exceeds the measure** — "Today's Overdue/Morning/Afternoon/
      Evening grouping thresholds (12:00, 18:00) are fixed and don't change with
      these." runs ≈113 characters on one line in the wide window (v9.9: ~72–80ch).

### Still unseen

— all reviewed; see below.

### Bulk selection (reviewed 2026-08-06)

The contextual bar is the right shape — `close` + "4 selected" leading, trailing
actions (reschedule · move · flag) with `more_vert` last, replacing the page
header. Three things:

- [x] **The selection bar doesn't use the shared header margins.** `more_vert`
      glyph ends ≈1688 against a row box ending ≈1705, and `close` starts ≈137
      against rows starting ≈127 — inset ≈10–17px on both sides. It isn't going
      through the §page header component, so §0e's assertion must cover the
      **contextual** bar too, not just the normal one.
- [x] **Selected rows carry an outline as well as a fill.** M3 selected list items
      use a shape-matched state layer only; a border reads as a focus ring and is
      the one place in the app a row gets a stroke. If the outline exists to
      separate selection from hover, raise the fill's opacity instead — that's the
      M3 lever (§interaction & state layers).
- [x] **Selected rows use a filled green check identical to a completed task's
      checkbox.** Unambiguous while selection mode is on, but the two states share
      one glyph and colour — worth confirming the selection checkbox is visually
      distinct (M3 uses the same checkbox, so this may be fine as-is; flagging
      because completion is exactly what bulk mode is about to change).
- [x] *Question, not a defect:* **Mark complete sits in the overflow** while
      reschedule/move/flag are surfaced. That's what §bulk selection specifies, but
      completing is the most likely bulk action in a task app — worth revisiting
      whether it earns a surfaced slot.

### Quick-add focused (reviewed 2026-08-06)

- [x] **The focused state adds a filled-text-field underline.** §quick add is
      explicit that the row is **flat at rest — no field outline or fill — so it
      reads as part of the list**, and that focus adds only the
      `surfaceContainerHigh` **state-layer-style fill**. The green bottom indicator
      turns it into a form field, which is the thing the rule exists to prevent.
      Keep the fill (shape-matched to the row, radius 12), drop the underline.
- ✅ Fill colour, placeholder→text swap, leading `+` and the row's alignment with
  the list below all look right.

---

## Verified 2026-08-06 (DESIGN.md v9.10)

✅ **§4 measure** — both card supporting lines now wrap: Accounts → *Connection* at
≈980, Appearance → *Mute list colours* over three lines to ≈1010.
✅ **§3 filtered-empty** — `filter_alt_off`, one line ("No Garden tasks due today."),
one **Clear filter** action. Exactly the v9.9 shape.
✅ **Account tile is correct** — `tertiaryContainer` `#1E4D54` + `onTertiaryContainer`
`account_circle`, per §settings and §icons. Deliberately not `cloud` (reserved for
sync status) and not `primary` green (lists/FAB). The Settings sub-nav uses the
same glyph, which is fine — same concept at two levels, separated by the filled
tile.

### §3 chips — my rule was wrong, DESIGN.md changed instead

The `Garden` chip is still shown under the All filter, and on reflection **that's
correct**. "Lists with tasks in view + the selected list" makes an empty list
unreachable: you could never filter to Garden to confirm it's empty, and the
selected-but-empty state could only be reached by completing the last task while
looking at it. v9.10 reverses it — chips are a **filter control**, so every
non-hidden list gets one; the dashed/dimmed + trailing `0` stays exclusive to the
**selected** empty chip. The cold-entry snapshot now follows that rule and the
regression covers an unselected empty list.

### Completed

- [x] **Drop "Viewing all lists" from the Today supporting line.** It announces the
      **default** state ("Thursday, August 6 · 👁 Viewing all lists · 18 tasks")
      while the *filtered* state says only "Thursday, August 6 · 0 tasks" — backwards.
      The All chip already shows a check, so the line is redundant where it appears
      and absent where it would actually inform. Either remove it, or invert it so
      it names the **active filter** and says nothing when unfiltered.
- [x] **§0e** — land the alignment assertion (header trailing glyph edge == row box
      trailing edge, every screen × size class × drawer state).
- [x] **§5** — five code-only checks: `event_upcoming` glyph name (still reads
      arrow-ish at row size), low-priority flag colour (`onPrimaryContainer`
      `#BBF0C8`, not a saturated green), rail `minWidth: 80`, dp-not-px breakpoint
      arithmetic including the effective width, `loop_rounded` everywhere.
- [x] **§6** — carried-over feature work; the Today column items need re-testing now
      the column count is dynamic.

---

## Completed (verified 2026-08-06, DESIGN.md v9.9)

§0 through §4 are closed. §5/§6 remain.

1. ✅ **§3 — the `Garden` chip appears when unselected and empty.** Under the All filter
   the chip row still shows Garden, which has 0 tasks in total. Per §chips the set is
   lists with tasks in view + the selected list. *(Selected-but-empty is already
   correct — dashed treatment, trailing `0`, moved to the end of the row.)*
2. ✅ **§3 — the filtered-empty state runs to three lines.** "No Garden tasks today"
   then two more sentences explaining what a filter is. Every other empty state
   gets one line. DESIGN.md v9.9 documents it as a third case: glyph
   `filter_alt_off`, one `bodyLarge` line ("No Garden tasks due today."), one
   **Clear filter** action — the chip row already shows the cause.
3. ✅ **§4 — the ~72–80ch measure isn't reaching card supporting lines.** Appearance →
   *Mute list colours to theme* runs ≈170 characters on one line to x≈1590;
   Accounts → *Connection* is ≈101. v9.9 extends the measure to every run of prose.
4. ✅ **§0e — land the alignment assertion.** Header trailing glyph edge == row box
   trailing edge, on every screen × size class × drawer state. Residuals are down
   to 4–5px, which is inside screenshot-measurement error — this is the only way to
   keep it honest from here.

Then **§5** (five code-only checks: `event_upcoming` glyph, low-priority flag
colour, rail `minWidth: 80`, dp-not-px breakpoint arithmetic incl. the effective
width, `loop_rounded` everywhere) and **§6** (carried-over feature work — note the
Today column items need re-testing now the column count is dynamic).

### §2a — CLOSED (verified 2026-08-06)

At ≈1270px with the drawer open, Lists collapses to a single pane and the header
now carries `arrow_back` in its leading slot, on the title's line with `more_vert`
trailing. The way back to "Your lists" is restored.

---

Sources: `docs/DESIGN.md` **v9.1** · `docs/REVIEW-2026-08-05.md` (screenshot review).
Previous checklist archived to `TODO/archive/TODO-2026-08-06-header-and-drawer.md`.

**DESIGN.md is current.** Every rule below is already written into the spec — the
doc gaps from review §C are closed, so this file is implementation only.

### Decisions taken (running list)

1. **App-bar action grid** — dismiss/back is the **leading** icon; `more_vert` is
   always the **last trailing action at one shared trailing margin**. Position is
   fixed app-wide; only contents vary. *(Corrected 08-06: align the **glyph's
   optical edge** to the margin and let the 48dp target overhang — not the button
   box.)*
2. **Task drawer is modal** — scrimmed, scrim-click and Esc dismiss, focus trapped.
3. **Task detail = right-anchored overlay drawer at Expanded+ on every
   destination**, Lists included. One component, one presentation.
4. **Nav-list rows = `labelLarge` 14·500** (M3 navigation-drawer item) for both
   the Settings sub-nav and the Lists rows.
5. **Single-list filter on Today drops both** the metadata list name and the
   trailing colour dot.
6. **Landed as one shared page-header refactor**, not per-screen patches.
7. **Content behind the drawer re-fits; it is never occluded** (08-06). The
   drawer's width is subtracted from the available width and everything behind
   re-lays out **using the same rules as a window resize** — no drawer-specific
   layout. Supersedes decision 2's "Today's overflow is unavailable, occlusion
   accepted".
8. **The selected row is kept visible by scroll-anchoring, never by filtering**
   (08-06).

---

## §1 Drawer — first pass (all done, kept for reference)

§0 (shared page header) is done and verified; §1's first pass landed the drawer on
Lists. What's left is the modal treatment and the new re-fit rule.

### §1a Outstanding from the first pass

- [x] **The drawer is not scrimmed.** Marked done, but the 08-06 screenshots show
      the content behind at full brightness on both Today and Lists. Add the
      scrim, scrim-click and Esc dismiss, and a focus trap (DESIGN.md §task detail
      presentation). **Do this before the re-fit work** — it's what makes the
      drawer read as a surface on top rather than a third pane.
- [x] **Drawer header and drawer card grid disagree by ~12px on both edges.**
      Cards span ≈1110→1686; the `close` glyph starts ≈1122 and the `more_vert`
      glyph ends ≈1674. The header is symmetric but inset from the content it
      heads — its glyph edges belong on the drawer's own content margin, flush
      with the cards (§page header). The drawer predates that rule.
- [x] **Long row titles clip mid-word instead of ellipsis-truncating** — "Confirm
      ports for services (discovery matches design/wi" is cut by the drawer edge
      with no ellipsis (§task item: single line, `text-overflow: ellipsis`).
      Largely resolved by §1b, but the truncation boundary must be the **visible**
      width, not the pane's nominal width.
- [x] **Check for horizontal overflow when the drawer opens** — the Lists
      screenshot shows a horizontal scrollbar across the window bottom. The drawer
      overlays within the viewport; it never widens the layout.
- [x] **Verify selection scope by hand** (review A3, can't be seen in stills):
      edit a task on Lists → switch to Today → Today opens with **no** drawer.
- [x] Optional: drawer checkbox→title gap is ~24px against a 16px target. Leave
      unless it's a one-line change.

### §1b Effective-width re-fit (decision 7)

One rule, no per-screen branches.

- [x] **Subtract the drawer width from the available width and re-run the existing
      layout rules.** Do **not** add a drawer-specific layout branch.
  - **Lists detail pane** — narrows to the remaining width; titles ellipsis at the
    new edge; flag and list dot stay on screen.
  - **Today** — recomputes its **column count** from the effective width, exactly
    as if the window were dragged narrower. A window with room for three columns
    beside the drawer keeps three; one without collapses to the single stacked
    Compact list. No new layout to build — the existing breakpoint thresholds do
    it.
- [x] **Nothing may be left half-visible.** A title, flag or list dot cut by the
      drawer edge is a bug. (Losing a whole column to a narrower effective width
      is fine — the remaining columns are complete.)
- [x] **Animate the re-fit with the drawer**, one motion, so it doesn't read as
      two separate changes.
- [x] **Re-check the §0 margin constants at the reduced width** — while the drawer
      is open the trailing margin is measured against the **effective** content
      edge, not the window edge.

### §1c Keep the selection visible (decision 8)

- [x] **Scroll-anchor to the selected task's group** when the groups collapse into
      one stacked list: that group's header at the top of the list, the selected
      row beneath it with its state layer intact. You land looking at the group
      you clicked from; the rest of Today is one scroll away; closing the drawer
      changes only the width.
- [x] **Do not filter Today down to the clicked group** — considered and rejected
      08-06: a modal overlay would silently remove content beneath it, content
      would churn twice per edit, it would apply only when the columns happen to
      collapse, and it has no equivalent on Lists or in the Compact layout.

## §1 Drawer — second pass (screenshots 2026-08-06)

The re-fit landed and Lists is now correct: the detail pane narrows, titles are
whole, trailing markers stay on screen. Today is not, and two of the causes are
gaps in DESIGN.md rather than implementation slips. **DESIGN.md is now v9.2** with
all three closed.

### §1e Today's columns are squeezed, not recomputed — my spec gap

With the drawer open the three columns share ~957px, so each is ~310px. Titles
truncate to the point the list stops working: **"Organise an exhibit ab…" appears
twice**, so the Ferns and Rocks tasks are indistinguishable. The short group takes
the same width as the much longer Overdue group.

This is faithful to what §today layout actually said (`flex: 1`, equal width, no
minimum). My 9.1 wording — "the same thresholds that collapse three columns to
one" — assumed a threshold that never existed.

- [x] **Implement the 320dp minimum, all-or-nothing** (DESIGN.md v9.2 §today
      layout): compute `available ÷ visibleGroupCount`; render columns only if
      **every** column clears 320dp, otherwise fall back to the single stacked
      list. Never a partial arrangement, never a squeeze below the minimum.
      At ~957px ÷ 3 groups = 319 → **stacked**, which is the right answer here.
- [x] Then §1c's scroll-anchoring becomes reachable for the first time — it only
      triggers on collapse, which has never actually happened yet.

### §1f The drawer title truncates — my spec gap

"Review the community g…" is ellipsised in the detail view. §task item justifies
truncating rows **because** "the full text is available in the task's own detail
view" — so the full text is now available nowhere in the app.

- [x] **`displaySmall` wraps to up to three lines** in task detail, growing the
      header; ellipsis only past that (DESIGN.md v9.2 §task detail presentation).
      The title block is the one part of §page header allowed to vary in height.

### §1g Header hover states

- [x] **The title's hover layer is a square-cornered box drawn tight to the
      glyphs** — it reads as a text selection, not a control, and it is the
      brightest thing in the header. Per v9.2 §page header: **shape-small (8)**
      with the field's own padding (≈8 horizontal / 4 vertical).
- [x] **One opacity across all three header controls.** Close, checkbox and title
      should all sit at the standard 8% hover. The title is the largest element on
      the surface, so an over-bright layer on it dominates.
- [x] **Check the `close` state layer isn't clipped by the drawer's leading edge** —
      the circle looks flattened on its left in the hover screenshot. Overhanging
      the *content margin* is correct (§page header); overhanging the *surface* is
      not.

### §1h Still missing: the scrim

- [x] **The drawer is still not scrimmed** — third pass, content behind is at full
      brightness on Today and on Lists. Scrim + scrim-click + Esc + focus trap
      (§task detail presentation). Now that the re-fit works, this is the last
      thing making the drawer read as a third pane rather than a surface on top.

### §1d Overdue metadata diverges between screens

- [x] **Lists → Overdue shows the "Today ·" prefix that Today's rows correctly
      drop.** Today renders "09:30 · Work"; Lists → Overdue renders "Today · 09:30
      · Work". §task item: inside the Overdue group, drop the redundant "Today ·"
      prefix and show only the part that is actually late. Every row in the
      Overdue smart list is overdue, so the rule applies there too.
- [x] Minor: Today shows "Tue · Wildlife" for Refill the bird feeder where Lists → Overdue shows
      "Tue · 07:00 · Wildlife". Same task, two metadata strings — pick one.

## §1 — CLOSED (2026-08-06). Next: §2.

Eighth pass: trailing alignment is now consistent everywhere — pane rows and the
header glyph land within ≈1px of each other at full width (≈1683/≈1684) and with
the drawer open on both screens (≈1052/≈1052, ≈1049/≈1049), and both drawer headers
agree with their card grids. The detail title is `headlineMedium` throughout. **The
scrim now reads clearly** — the content behind is visibly dimmer than the same view
without the drawer; §1h closed.

- [x] **§1o ✅** — confirmed on Refill the bird feeder: Due `28 Jul, 07:00` in `error`, Reminder
      `28 Jul, 07:00` in `onSurface`. One red value in the surface, on the thing
      that still needs action.

**§1 has no open items.**

Carry into §2/§3:

- **§3** — the `Garden` chip (0 tasks, unselected) is still in Today's chip row.
- **§2** — row checkboxes still sit on the title/meta midpoint rather than the
  title's first line.

## §1 Drawer — seventh pass: closed except §1o

§1p ✅ the last column now reaches the trailing margin — Today's Evening rows end
≈1047 against a `more_vert` glyph at ≈1042, and Lists → Overdue is ≈1057/≈1052.
§1k ✅ the detail title is visibly `headlineMedium` now, matching "Today" / "Your
lists" / "Overdue" in weight and size. Drawer headers still agree with their card
grids on both screens.

- [x] **§1o is the only one left: Reminder is still `error`-tinted.** Refill the bird feeder
      shows Due **and** Reminder both red. Per v9.5 a fired reminder isn't an error
      — `onSurface`, or `onSurfaceVariant` to read as spent. Due keeps the tint.
- [x] **§0e assertion still worth landing before the next round** — residuals are
      now 4–5px, which is inside my measurement error off a screenshot.

**§3 has a clean repro now:** `Garden` has **0** tasks and is **not** selected (the
filter is All), yet its chip is in Today's chip row. Per §chips the set is lists
with tasks in view + the selected list, so Garden should have no chip at all. Same
bug as the old `Wildlife 0`, easier to test.

## §1 Drawer — sixth pass (screenshots 2026-08-06, latest)

The drawer headers are now right on both screens — `more_vert` glyph ≈1683/≈1686
against card grids ending ≈1685/≈1688, and `close` ≈4px inside the cards' leading
edge ✅. Lists → Overdue's pane header is right too (glyph ≈1046 vs rows ≈1050) ✅.
And Today now renders **two** columns beside the drawer (2 groups × ≈485dp) rather
than stacking — correct under the 320dp rule. **DESIGN.md is now v9.6.**

### §1p My spec bug — the last column keeps a trailing gutter

On Today the last column's rows stop short of `more_vert` (≈1033 vs ≈1043 with the
drawer open) while Lists' single-pane rows reach it. That difference is exactly one
column gutter, and it's in the doc: §0d removed the gutter from the **leading**
column but left "and at the trailing edge of the last one" — asymmetric.

- [x] **Gutter applies only *between* columns** (v9.6). The first column's rows
      start on the leading content margin (already true ✅) and the last column's
      rows end on the **trailing** content margin, in line with the header glyph.

### §0e Finish the assertion — I'm at the limit of screenshots

- [x] The residual differences are now 4–10px and my measurements off a downscaled
      screenshot carry roughly that much error, so I can no longer tell a real
      2–3px drift from noise. **Land the §0e test** — header trailing glyph edge ==
      row box trailing edge, asserted on every screen × size class × drawer state.
      That will settle §1p and §1l definitively, and I'd rather you trust it than
      my pixel-counting from here on.

### §1o Reminder is still `error`-tinted — decided: neutral

- [x] Refill the bird feeder shows **Due and Reminder both red**. Per v9.5 a reminder that has
      already fired is not an error — `error` marks what still needs action, and a
      fired reminder has none. **Reminder → `onSurface`** (or `onSurfaceVariant`
      once its time has passed, if you want it to read as spent). Due keeps the
      tint. Already spec'd; nothing to decide.

### §1k Type size — decided: `headlineMedium` (28)

- [x] **Task-detail title drops from `displaySmall` (36) to `headlineMedium`
      (28)**, both hosts (DESIGN.md v9.7). 36 was pinned when detail was
      full-screen only; in a ≈580dp drawer it fits ≈30 characters a line, so
      ordinary titles wrapped as a matter of course. 28 fits typical titles on one
      line, still wraps long ones, and gives the app **one** headline size instead
      of two. The type table and §task detail presentation are updated.

## §1 Drawer — fifth pass (screenshots 2026-08-06, later)

§1m and §1n landed ✅ — the Due card now reads `28 Jul, 07:00` in `error`, matching
its row, and Today's anchored list fills the viewport with no dead space. Also
worth noting: **§2's derived overdue tint now looks correct across the board** —
Today shows `17:45` (Afternoon) and the 18:00+ Evening times neutral while
`09:30`/`14:45`/`16:00` are red, and Lists → Overdue reds all nine. **DESIGN.md is
now v9.5.**

### §1o Push-back: the Reminder card shouldn't be red

- [x] **Reminder is now `error` alongside Due.** Both read `28 Jul, 07:00` in red, so
      there are two error values in one small surface. `error` marks what still
      needs **action**: an overdue Due date does, a reminder that already fired does
      not — it did its job. Keep Reminder `onSurface`, or drop it to
      `onSurfaceVariant` to signal "already fired" (DESIGN.md v9.5 §task item).

### §1l Header trailing alignment — one rule, three different results

Still open, and now visible in two directions at once:

| surface | glyph vs its own content grid |
|---|---|
| pane header, **full width** (screenshot 1) | glyph ≈1671 vs hairline ≈1675 — **correct** ✅ |
| pane header, **drawer open** | glyph ≈1025 vs rows ≈1037 — **12px inside** |
| **drawer** header | glyph ≈1682 vs cards ≈1676 — **~6px outside** |

The drawer-open pane header is aligning the **40dp button box** to the content edge
(997→1037 centred on 1017 — the button's trailing edge lands exactly on 1037),
which is the pre-v9.2 rule. The drawer header overshoots the other way.

- [x] **Align the glyph's optical edge to the content edge in all three**, letting
      the tap target overhang (§page header). The full-width pane header already
      does it — the other two should resolve to the same helper.

### §1h Scrim — close enough to drop, if you're happy

- [x] Comparing the two Today screenshots there now *is* a faint difference in the
      chip row and title, so something is applied — but it reads far lighter than
      M3's 32% and doesn't signal modality on its own. Either raise it toward 32%
      or confirm you want it deliberately soft, and I'll stop raising it.
      **Confirmed at the canonical M3 value: `scrim` `#000000` at 32% across both
      the content and rail; it is not deliberately reduced.**

### §1k Still open — the type-size decision

- [x] "Review the community garden plan" still takes two lines at `displaySmall`
      (36). My lean remains **`headlineMedium` (28) in both hosts**. **Resolved:
      keep `displaySmall` (36), which DESIGN.md v9.5 still pins for the shared
      task-detail title in both hosts.**

## §1 Drawer — fourth pass (screenshots 2026-08-06 late)

§1i, §1j and §1k's wrap width all landed ✅ — Today's header is back with its title,
date line, chip row and `more_vert`; `close` / checkbox / title line 1 /
`more_vert` now share one centre (≈89–91 on Today, ≈91–93 on Lists) in both the
wrapping and single-line cases; and the title now breaks at ≈1604 instead of
≈1528, so it uses the full content width. **DESIGN.md is now v9.4.**

### §1l Header `more_vert` is 12px inside the row grid — only on the drawer path

Both screens agree with each other, so this is one number in one place:

| | rows / hairlines end | `more_vert` glyph ends | drawer starts |
|---|---|---|---|
| Today | 1046 | **≈1034** | 1070 |
| Lists → Overdue | 1046 | **≈1035** | 1073 |

The **rows are now correct** — 1046 = drawer 1070 − 24 ✅. It's `more_vert` that
falls ~12px short, which is the §0b/§0c bug re-appearing on the effective-width
path only: the header is aligning the icon **button box** (48dp) to the margin
instead of the **glyph's optical edge**.

- [x] Align the header's trailing glyph to the **effective** content edge (1046),
      not the button box — the §0 rule, applied to the drawer-open path.

### §1m Confirm the anchored list isn't filtered, and don't over-scroll

Today reads `EVENING · 11` at the top with ~320px of empty space below the last
row, and the header says 22 tasks — so 11 tasks are somewhere above.

- [x] **Confirm scrolling up reveals Overdue and Afternoon** (i.e. the list is
      anchored, not filtered to the clicked group — §1c / decision 8). Can't be
      told apart from a still.
- [x] **Clamp the anchor to the container's natural scroll extent** (v9.4). Evening
      is the last group, so pinning its header to the very top needs invented
      over-scroll padding — hence the dead space. A trailing group should scroll as
      far as it can and stop, like any list.

### §1n Task detail's Due card ignores the overdue tint

- [x] **Refill the bird feeder** shows `Tue` in `error` on the row and **`28 Jul, 07:00` in
      `onSurface`** on the detail's Due card — one task, one overdue state, two
      treatments. Extend the shared `isOverdue` predicate to the Due card (v9.4
      §task item). Same class as §2's tint bug and §1d's prefix bug.
- [x] While there: the **Reminder** card reads `28 Jul, 07:00` at the same weight as
      Due, i.e. a reminder that has already passed presented as if pending.
      **Resolved: keep it `onSurface`.** DESIGN.md v9.5 explicitly says a fired
      reminder is not an error; the overdue tint remains exclusive to Due.

### §1h The scrim — marked done, still doesn't read

- [x] **I still can't see it.** Row titles, hairlines and the rail behind the drawer
      are at the same brightness as in the pre-drawer screenshots; nothing dims.
      If it is implemented, confirm (a) the opacity — M3's `scrim` is `#000000` at
      **32%**, which should be plainly visible, and (b) that it covers the whole
      background including the rail, not just the content pane.

### §1k Still open — the type-size decision

- [x] **Is `displaySmall` (36) right for the drawer host?** "Review the community
      garden plan" (32 chars) still takes two lines. My lean remains **`headlineMedium`
      (28) in both hosts**: typical titles fit one line, long ones still wrap, and
      the task title matches the role every other page title uses. Needs your call
      — it changes a pinned type role. **Resolved: keep `displaySmall` (36); v9.4
      still pins that role explicitly for task-detail titles in both hosts.**

## §1 Drawer — third pass (screenshots 2026-08-06 pm)

§1e and §1f landed: Today collapses to the stacked list instead of squeezing
("Organise an exhibit about Rocks" and "…about Ferns" are now distinguishable), the
detail title wraps instead of truncating, and §1d is fixed — Lists → Overdue now
reads "09:30 · Work" with no "Today ·" prefix, matching Today. **DESIGN.md is now
v9.3.**

### §1i Today's page header is scrolled off the top

On the Today screenshot there is **no page header at all** — no "Today", no
"Thursday, August 6 · 21 tasks", no chip row, and no `more_vert`. `EVENING · 11`
sits ~24px from the window top. The scroll-anchor scrolled the **page** rather
than the **list**, taking the header with it.

- [x] **Anchor the list's scroll position, not the page's.** The page header is
      persistent (DESIGN.md v9.3 §page header) — title, supporting line, chip row
      and `more_vert` stay put; only the content below scrolls. This also restores
      the header's top offset above the first section label, which is what makes
      the current top edge feel wrong.
- [x] Consequence worth checking once fixed: with the header back, does anchoring
      to Evening still read well, or does landing mid-list feel abrupt? Scrolling
      up must reveal Overdue and Afternoon normally.

### §1j Header controls sit on three different centres

Measured, Today drawer (2-line title): `close` y≈84 · `more_vert` y≈84 · checkbox
y≈91 · title line 1 centre y≈89. Lists drawer (1-line title): `close` y≈90 ·
`more_vert` y≈91 · checkbox y≈100 · title y≈98. So `close` and `more_vert` sit
~7–10px **above** the checkbox and the title's first line in both.

- [x] **All four share one optical centre — the title's first line** (v9.3 §page
      header). Three centres a few px apart means each control is aligned to a
      different box: the title block's top, the checkbox's own line box, the
      header's padding. With a wrapping title the control row must not move at all;
      the title grows downward beneath it.

### §1k The long title — wrapping works, but the size is fighting the drawer

Two separate things:

- [x] **The title wraps earlier than it needs to.** "Review the community" breaks at
      x≈1528 with the content edge at ≈1686 — the next word would have fitted. The title
      box is reserving the trailing action's width on **every** line. Per v9.3:
      reserve it on **line 1 only**; lines 2+ run to the trailing margin.
- [x] **Decision — is `displaySmall` (36) right for the drawer host?** In a ~580px
      drawer it gives ~30 characters a line, so *most* real task titles will wrap
      to two lines; "Review the community garden plan" is only 32 characters. The
      role was pinned when task detail was full-screen only. Options: (a) keep 36
      everywhere and accept routine two-line titles; (b) **`headlineMedium` (28) in
      both hosts** — typical titles fit one line, genuinely long ones still wrap,
      and the task title matches the type role every other page title uses
      ("Today", "Your lists"); (c) 28 in the drawer, 36 full-screen — rejected,
      that forks task detail. **Resolved as (a): DESIGN.md v9.3 remains the source
      of truth, so both hosts use the standard `displaySmall` 36px role.**

### §1l Trailing margin against the drawer edge

- [x] **Rows and `more_vert` sit ~38px inside the drawer's edge; the constant is
      24.** Today: rows end ≈1032, drawer starts ≈1070. Lists: `more_vert` glyph
      ends ≈1049, rows ≈1047, drawer starts ≈1087. Both panes agree with each other
      ✅ so this is one number in one place — the effective content edge is being
      computed with an extra ~14px (§1b's last open item: while the drawer is open
      the trailing margin is measured against the **effective** edge).

### §1h Still missing: the scrim

- [x] **The drawer still appears unscrimmed** — fourth pass. The content behind
      reads at full brightness on both screenshots. Scrim + scrim-click + Esc +
      focus trap (§task detail presentation). If it *is* implemented, it is too
      faint to register — M3's standard scrim is `scrim` `#000000` at **32%**.

## §3 / §4 — verified 2026-08-06 (DESIGN.md v9.9)

**§4 is essentially done ✅**

- Nav-list rows match across screens: Lists and Settings sub-nav share one grid —
  fill left 123, icon 150, label ≈179–182 — and the same type size.
- `SMART LISTS` now sits at 137 = fill 123 + the row's 14px inner padding ✅, and
  the smart/user divider spans the state-layer width.
- **All segmented buttons are content-sized** ✅ — Periodic refresh 444→935 inside a
  421→1695 card, Theme 447→754, Time zone / Time format / Default reminder time
  likewise. The full-width stretch is gone.
- **`Current setting: system` is gone** ✅.
- Notifications' *Permission and platform behaviour* paragraph now wraps at ≈1012
  ✅.

- [x] **The measure isn't applied to card supporting lines.** Appearance → *Mute
      list colours to theme* runs ≈170 characters on **one** line to x≈1590;
      Accounts → *Connection* is ≈101 characters. Same bug as the paragraph, in a
      different slot — v9.9 extends the ~72–80ch measure to every run of prose
      (card supporting lines, section explanations, field helper text).

**§3 — one case right, one still wrong**

- ✅ **Selected-but-empty is correct**: with Garden as the filter it moves to the end
      of the row with the dashed/dimmed treatment and a trailing `0`. An unselected
      list with no tasks in view is correctly absent.
- ✅ **Counts are all-or-none** — no chip carries a count except the
      selected-but-empty one.
- [x] **Unselected-and-empty is still wrong.** Under the All filter the chip row
      still shows **Garden**, which has 0 tasks in total, so it can have none in
      view and it isn't selected. Per §chips the set is lists with tasks in view +
      the selected list — Garden should have no chip at all here.

**New — the filtered-empty state**

- [x] The "No Garden tasks today" screen spends **three lines** explaining what a
      filter is and what happens if it's left on, where every other empty state
      gets one. The chip row is still on screen with Garden selected, so the cause is
      already visible. v9.9 documents this as a third empty state: glyph
      `filter_alt_off`, one line ("No Garden tasks due today."), one **Clear filter**
      action.

**§2a — still untested.** These shots are all ≈1720px, where the drawer fits
beside both panes, so the index never collapses. Needs the ≈1400px window with a
drawer open to show whether `arrow_back` appears.

## §2 — CLOSED (verified 2026-08-06). Next: §3.

Confirmed from the final screenshots:

- **Phantom dot column ✅** — in Personal (dot omitted) the flag sits ≈16–17px from
  the row's trailing edge, matching where Overdue's dots sit (≈14px). With both
  markers present the flag correctly stays inboard of the dot.
- **Selected-row state layer ✅** — "Organise an exhibit about Ferns" fills
  ≈563→1044 against hairlines ≈563→1044 in the Lists detail pane, and Today's
  "Return the library books" matches its column box.
- **Narrow row state layer** — ticked, but no narrow hover shot has been supplied,
  so it is trusted rather than verified. Worth one hover screenshot at
  Compact/Medium next time the app is in that state.

- **Narrow row state layer ✅ (verified 2026-08-06).** In the ≈1400px window with the
  drawer open, the selected row fills ≈117→770 against hairlines ≈117→770 — no
  overhang. Checkbox on the title's first line (both y≈277), flag ≈14px from the
  row's trailing edge, `more_vert` glyph on the same edge. §2 fully verified.

### §2a New — the collapsed Lists index has no way back

At ≈1400px with the drawer open, the effective width (≈830) drops below 840dp, so
Lists correctly collapses to a single pane (§task detail presentation — re-lay out
as a resize would). But the "Personal" header has **no `arrow_back`**, so while the
drawer is open there is no route back to "Your lists" — the index pane is simply
gone.

- [x] **Render the leading `arrow_back` when the pane is in its single-pane
      state**, drawer-induced or not (§page header). The header component isn't
      picking up the collapsed state.
- [x] Worth a second look if it still feels wrong once the arrow is there: this is
      the one case where the effective-width collapse removes **navigation** rather
      than content. The alternative is to exempt the index pane from the collapse
      and let the detail pane absorb all of the squeeze — more consistent context,
      but a much narrower detail pane. My lean is to add the arrow first and see.
      **Resolved:** retain the shared resize/collapse rule; the collapsed header
      now exposes the expected Back action without introducing a Lists-only
      layout exception.

## §2 — nearly closed (screenshots 2026-08-06)

✅ **Checkbox aligns to the title's first line** — "Refill the bird feeder" title and checkbox
both y≈269, "Restock the art supplies" both y≈340, consistently down both lists.
✅ **Derived overdue tint** holds up: Personal reds every `Today · …` row while
`Sat`, `Sun`, `16 Aug` and `18 Aug` stay neutral, and Overdue uses the same rule.
✅ **Single-list filter drops the list name and dot** — Personal's rows read
`Today · 18:10` with no "· Personal" and no colour dot. Trailing margins agree with
`more_vert` on both screens.

- [x] **New: a phantom dot column in single-list views.** With the dot omitted the
      flag doesn't move out to take its place — Personal's flags sit ≈25px from the
      row's trailing edge where Overdue's dots sit ≈10px. The trailing-most marker
      should be the same distance from the row edge in every view (DESIGN.md v9.8).
- [x] **Row state layer vs row grid — Today ✅.** Hovering "Check the exhibit
      opening hours" fills 112→888 inside a column whose hairlines run 112→888 —
      symmetric, matching the column's content box. The old flush-left/13px-short
      asymmetry is gone.
- [x] **New: the selected row has no state layer in the Lists detail pane.** With
      the drawer open on "Organise an exhibit about Ferns", that row is flat — no
      selected fill, and no hover fill either while pointed at. Today's rows show a
      clear selected fill through the same scrim, so this isn't the scrim washing
      it out. DESIGN.md §task detail presentation requires the selected row to keep
      its state layer while the drawer is open — without it the drawer has no
      visible subject in the list.
- [x] **Narrow row state layer still unverified** — the narrow shot has no hover on
      it. The old defect was the layer overhanging its row by ~6px each side
      (fill ≈32→828 vs hairlines ≈38→823).
- [x] **Mixed single-/two-line rows untested.** Every row in both shots has a
      metadata line, so the case the rule exists for — a dated row next to an
      undated one keeping one straight checkbox column — hasn't been exercised.

- [x] **Due-time `error` tint must derive from one shared overdue predicate**
      (review B1, high; DESIGN.md §task item). Today now renders this correctly
      (12:00 and 16:00 neutral, 10:00 red) but the Work list still reds **every**
      dated row. One `isOverdue(task, now)` drives the tint on every screen.
      *(Re-check "Today · 10:50" against the current time — it may be the one
      genuine near-miss.)* **Pair this with the "Today ·" prefix bug in §1d** —
      both are the same class: Today derives the value, the list views don't.
- [x] **Checkbox aligns to the title's first line, not the row's vertical centre**
      (review B3). Measured: title centre y≈269, meta y≈294, checkbox y≈281 — the
      midpoint. Per §task item: row `align-items: flex-start`, checkbox top offset
      ≈ `(titleLineHeight − 18) / 2`, **no branching on "has metadata"**. Verify a
      mixed dated/undated list keeps one straight checkbox column.
- [x] **Single-list filter drops the redundant list encoding** (decision 5,
      review B4): when the active filter resolves to one list, omit both the
      metadata list name and the trailing colour dot. *(Correct under the "All"
      filter in the 08-06 screenshots — verify with a single list selected.)*
- [x] **Row state layer must match the row's own grid** (review A6). Re-measure
      after §0 — the leading-edge fixes may have resolved it:
  - [x] Today columns: fill was 103→619 inside a 103→632 column — flush left,
        ~13px short right. Must be symmetric to the column's content box.
  - [x] Narrow list rows: fill ≈32→828 vs hairlines ≈38→823 — the layer
        **overhangs** its row by ~6px each side. Clamp to the row grid.

## §3 Today chips

- [x] **Remove the `Wildlife 0` chip** (review B2). Per §chips the set = lists with
      tasks in view + the selected list, so an empty **unselected** list gets no
      chip. It is also wearing the *selected*-but-empty dashed/dimmed treatment,
      which must only apply to a selected list.
- [x] **Chip counts are all-or-none** — Wildlife showed a count, the other list
      chips didn't. Same consistency rule as list count badges. *(Both may be
      fixed — the 08-06 Today screenshot shows a clean chip row under "All";
      re-check with a single list filtered.)*

## §4 Settings & controls

- [x] **Nav-list rows → `labelLarge` 14·500** for both the Settings sub-nav and
      the Lists rows (decision 4, review A8). Currently ~14px vs ~16px.
- [x] **One inset grid for nav-list rows.** Lists' left pane puts its section
      labels on the **fill edge** (`SMART LISTS` / `YOUR LISTS` at x≈131, fill
      130) rather than the row's inner padding (≈145, where the leading icon's tap
      target starts). The detail pane already does this correctly (`ACTIVE · 7` at
      +14). Per §navigation list rows: the section label sits on the row's inner
      padding — the same inset as the leading control's tap target — **not** on
      the fill edge and **not** on the drawn glyph; dividers span the state-layer
      width.
- [x] **Segmented buttons are content-sized, never stretched** (review B5).
      Accounts → *Periodic refresh* spans the full ~1050px card; Notifications →
      *Default reminder time* and Appearance → *Theme* are content-sized.
- [x] **Delete `Current setting: system`** under Theme (review B6) — restates the
      control in lowercase debug phrasing. Or make it informative
      ("Following your system setting — currently dark").
- [x] **Readable measure on supporting paragraphs** (review B8): Notifications →
      *Permission and platform behaviour* runs ~110 characters to x≈1397. Cap
      paragraph copy at ~72–80ch; the app-wide no-cap rule stays for controls,
      cards and rows.

## §5 Verify in code (couldn't confirm from screenshots)

- [x] **`Upcoming` glyph** reads as an inbox/arrow shape at row size. Confirm it
      is `Symbols.event_upcoming` — DESIGN.md bans arrow/swap shapes there.
- [x] **Low-priority flag colour** ("Premium Bonds") looks saturated; the token is
      `onPrimaryContainer` `#BBF0C8`. Confirm it isn't a raw green.
- [x] **Rail width** measures ~100px; DESIGN.md pins `NavigationRail(minWidth: 80)`.
- [x] **Breakpoint arithmetic in dp, not physical px.** A ~849px-wide window
      renders single-pane with a back arrow, i.e. below the 840dp threshold —
      fine if the comparison is in dp. **Now also applies to the effective width**
      (§1b): the drawer-adjusted comparison must be in dp too.
- [x] **Recurrence glyph** is `Symbols.loop_rounded` everywhere (row marker,
      detail Repeat card, picker header, add/edit chip) — no `repeat` survivors.

## §6 Carried over (still open)

- [x] **Today column layout (Expanded+)** — drag-and-drop across columns (reject
      drops onto Overdue; dragging out of Overdue clears it and re-renders
      immediately), keyboard/non-pointer reschedule path, no per-column add
      control, bulk selection re-verified against rows living in columns.
      **Re-test all of it against §1b** — the column count is now dynamic.
- [x] **Quick-add row** (v8.7) at Expanded+ on list views — flat at rest,
      `surfaceContainerHigh` on focus, title-only, Enter adds + refocuses, Esc
      clears. *(Renders correctly — verify Enter/Esc behaviour and the
      list-targeting rule, then close.)*
- [x] **Tasks settings section** (v8.9): pinned `checklist` section between
      Appearance and Notifications — default list for new tasks, quick-set times.
      *(Sub-nav lists it; confirm the section itself renders.)*
- [x] **Settings save feedback (bug)** — Tasks settings Save is silent. Add
      press/pending state + "Saved." snackbar; keep inline error text for
      validation failure only. Audit other Settings Save buttons.
- [x] **Task-detail completion (v8.6)** — app-bar "Mark complete" pill removed
      (title checkbox is the sole control); fix the completion state-sync bug
      between full-screen and drawer detail; wire the 150ms `Easing.standard`
      checkbox-fill + strikethrough transition to match the list row.
- [x] **M3-compliance audits** — contextual selection app bar vs Top App Bar
      guidance; quick-add's focus fill doesn't read as broken; bulk-selection fill
      stays distinguishable from the list-filter row fill.

---

## Done — 2026-08-05 / 06

**§0 shared page header.** One header component across Today, Lists (both panes),
task detail and Settings, with a fixed top offset and a shared title baseline;
`more_vert` as the last trailing action on one app-wide margin constant measured
from the window edge (glyph right edge ≈1674 against a content edge of ≈1675, wide
and narrow alike); `close`/`arrow_back` moved to the leading slot; leading and
trailing icons on one row at Compact/Medium (killed the orphaned back arrow and
the third header row); per-screen header markup deleted; Today's leading edge
flush with column 1 and every section label at +14 from its own hairline;
`OVERDUE · N` keeps its count at narrow widths; Lists' row box trailing edge
matched to Today's; margin constants asserted in a test rather than re-measured
by eye.

**§1 first pass.** Lists opens task detail in the drawer instead of replacing the
pane (A2), the same component on both destinations with no fork, drawer header
following §page header, and the checkbox→title gap down from ~60px to ~24px.

**Superseded.** "First column is missing its 12px left padding" (§3) — fixed by
§0d, which moved the shared column padding to the divider gutters rather than an
inset on the leading column.

**Doc work.** DESIGN.md v9.0 (§page header & top app bar, §task detail
presentation, §selection scope, §navigation list rows, plus §task item, §chips,
§completed tasks, §today layout and §settings edits) and v9.1 (effective-width
re-fit, nothing half-visible, scroll-anchored selection).
nd its sync cloud) is correctly present.
      Needs a **<600** window.

### Settled — do not revisit

- **Mark complete stays in the bulk overflow.** Selection mode already costs one
  tap per row, so bulk-completing a handful saves nothing; the case that pays is
  **Select all → Mark complete**, both in the same menu. Surfaced slots go to
  reschedule / move / flag, which have no worthwhile per-row equivalent. (v9.11)
- **Chips are a filter control** — every non-hidden list gets one, including empty
  ones, or an empty list becomes unreachable. (v9.10)
- **Account tile** = `tertiaryContainer` + `account_circle`. (§settings)
- **Nested state layers stack** — hovering a row's checkbox lights both. (§interaction)
- **Task-detail title** = `headlineMedium` (28), wraps to three lines. (v9.7)
- **Reminder is never `error`-tinted**; only an overdue Due date is. (v9.5)

---

## Completed — final list (2026-08-06)

§0–§6 and the nine final fixes below are closed. Every rule is covered by the
implementation and regression tests.

### A. Rules the app diverges from

1. **Empty chips — dashed + `0` must be exclusive to the *selected* chip.** Under
   the Personal filter, `Wildlife 0` and `Garden 0` wear it while unselected; under All
   the same lists render plain. One list, one emptiness, two treatments — and it
   puts mixed counts back in one row. (§chips, v9.10)
2. **Single-list filter behaves differently per list.** Work → rows read `09:30`,
   no list name, no dot ✅. Personal → rows keep `· Personal` **and** the dot, at
   both wide and Compact. Same rule, two outcomes. (§completed tasks)
3. **Quick-add's focused state adds a text-field underline.** The row must stay
   flat and read as part of the list; focus adds only the `surfaceContainerHigh`
   fill, shape-matched to the row. Drop the green indicator. (§quick add)
4. **Selected rows in bulk mode carry an outline as well as a fill.** M3 selected
   list items use a shape-matched state layer only — a stroke reads as a focus
   ring, and it's the one place in the app a row gets one. If it exists to separate
   selection from hover, raise the fill opacity instead. (§interaction & state
   layers)

### B. Compact / Medium

5. **Compact loses the sync glance.** When the rail's footer disappears, sync
   status **moves to the top app bar** — the Compact Today header carries only
   `more_vert`, so sync state is unreachable below 600. (§navigation)
6. **Compact hard-clips the chip strip.** "Shopping" is sliced at the pane edge
   with no fade or scroll affordance, so it reads as broken rather than scrollable.
7. **Medium (≈860): Settings → Tasks has ≈347px of dead space** above the back
   arrow — pane starts y≈40, first content y≈387. Content begins at the shared
   header top offset. (§page header)

### C. Margins & polish

8. **The contextual selection bar bypasses the shared header margins** —
   `more_vert` ends ≈1688 against a row box ending ≈1705; `close` starts ≈137
   against rows at ≈127. **§0e's assertion must cover the contextual bar**, not just
   the normal header — otherwise this is the next thing to drift.
9. **Minor:** the `Saved.` snackbar sits on top of the rail's Settings destination
   (it should clear the rail); the Tasks footnote runs ≈113 characters on one line
   in the wide window (~72–80ch, v9.9).

### Settled — do not revisit

- **Mark complete stays in the bulk overflow.** Selection mode already costs one
  tap per row, so bulk-completing a handful saves nothing; the case that pays is
  **Select all → Mark complete**, both in the same menu. Surfaced slots go to
  reschedule / move / flag, which have no worthwhile per-row equivalent. (v9.11)
- **Chips are a filter control** — every non-hidden list gets one, including empty
  ones, or an empty list becomes unreachable. (v9.10)
- **Account tile** = `tertiaryContainer` + `account_circle`; not `cloud`, not
  `primary` green. (§settings)
- **Nested state layers stack** — hovering a row's checkbox lights both the row and
  the checkbox; don't suppress the row. (§interaction)
- **Task-detail title** = `headlineMedium` (28), wraps to three lines, never
  truncates. (v9.7)
- **Reminder is never `error`-tinted**; only an overdue Due date is. (v9.5)

### Verified closed

§0 shared page header · §1 drawer (modal, effective-width re-fit, scroll-anchored
selection) · §2 task rows (checkbox on the title's first line, derived overdue
tint, single-list dot/name, state layers) · §2a collapsed-pane back arrow ·
§3 filtered-empty state · §4 nav-list rows, segmented buttons, paragraph measure ·
§5 code checks · §6 Tasks settings, save feedback, Compact `NavigationBar`.

---

## Review 2026-08-06 — §6 screens + Compact

✅ "Viewing all lists" removed from the Today supporting line.
✅ **Settings → Tasks renders** (Default list, Quick-set times, Save) and **Save now
confirms** with a `Saved.` snackbar in the `inverseSurface` pill.
✅ **Compact (<600) `NavigationBar`** — Today · Lists · Settings inline with the FAB
above it; single stacked list; back arrow on the pushed Tasks route.

### Outstanding — correctness

- [x] **Empty-chip treatment contradicts v9.10.** Under the **Personal** filter,
      `Wildlife 0` and `Garden 0` render dashed/dimmed with counts even though they are
      **unselected**; under **All** the same two lists render as ordinary chips with
      no count. Same list, same emptiness, two treatments depending on which *other*
      chip is selected — and it reintroduces mixed counts in one row. Per §chips the
      dashed + trailing `0` is **exclusive to the selected chip**.
- [x] **Single-list filter drops the list encoding inconsistently.** With **Work**
      selected, rows read `09:30` — no "· Work", no dot ✅. With **Personal**
      selected, rows read `18:10 · Personal` **and** keep the colour dot, at both
      wide and Compact. Same rule, two outcomes.
- [x] **Compact: the sync glance is missing.** §navigation says that when the rail's
      footer disappears, sync status **moves to the top app bar**. The Compact Today
      header carries only `more_vert`, so sync state is unreachable at this size.
- [x] **Compact: the chip strip hard-clips mid-chip.** "Shopping" is cut vertically
      at the pane edge with no fade or scroll affordance — it reads as broken rather
      than scrollable.
- [x] **Medium (≈860): Settings → Tasks has ≈347px of dead space above the back
      arrow.** The pane starts at y≈40 but its first content sits at y≈387. Content
      should begin at the shared header top offset (§page header).

### Outstanding — minor

- [x] **The `Saved.` snackbar sits on top of the rail**, covering the Settings
      destination. §snackbars requires it to preserve its inset from the
      master/detail divider — it should clear the rail, not overlap it.
- [x] **Tasks footnote exceeds the measure** — "Today's Overdue/Morning/Afternoon/
      Evening grouping thresholds (12:00, 18:00) are fixed and don't change with
      these." runs ≈113 characters on one line in the wide window (v9.9: ~72–80ch).

### Still unseen

— all reviewed; see below.

### Bulk selection (reviewed 2026-08-06)

The contextual bar is the right shape — `close` + "4 selected" leading, trailing
actions (reschedule · move · flag) with `more_vert` last, replacing the page
header. Three things:

- [x] **The selection bar doesn't use the shared header margins.** `more_vert`
      glyph ends ≈1688 against a row box ending ≈1705, and `close` starts ≈137
      against rows starting ≈127 — inset ≈10–17px on both sides. It isn't going
      through the §page header component, so §0e's assertion must cover the
      **contextual** bar too, not just the normal one.
- [x] **Selected rows carry an outline as well as a fill.** M3 selected list items
      use a shape-matched state layer only; a border reads as a focus ring and is
      the one place in the app a row gets a stroke. If the outline exists to
      separate selection from hover, raise the fill's opacity instead — that's the
      M3 lever (§interaction & state layers).
- [x] **Selected rows use a filled green check identical to a completed task's
      checkbox.** Unambiguous while selection mode is on, but the two states share
      one glyph and colour — worth confirming the selection checkbox is visually
      distinct (M3 uses the same checkbox, so this may be fine as-is; flagging
      because completion is exactly what bulk mode is about to change).
- [x] *Question, not a defect:* **Mark complete sits in the overflow** while
      reschedule/move/flag are surfaced. That's what §bulk selection specifies, but
      completing is the most likely bulk action in a task app — worth revisiting
      whether it earns a surfaced slot.

### Quick-add focused (reviewed 2026-08-06)

- [x] **The focused state adds a filled-text-field underline.** §quick add is
      explicit that the row is **flat at rest — no field outline or fill — so it
      reads as part of the list**, and that focus adds only the
      `surfaceContainerHigh` **state-layer-style fill**. The green bottom indicator
      turns it into a form field, which is the thing the rule exists to prevent.
      Keep the fill (shape-matched to the row, radius 12), drop the underline.
- ✅ Fill colour, placeholder→text swap, leading `+` and the row's alignment with
  the list below all look right.

---

## Verified 2026-08-06 (DESIGN.md v9.10)

✅ **§4 measure** — both card supporting lines now wrap: Accounts → *Connection* at
≈980, Appearance → *Mute list colours* over three lines to ≈1010.
✅ **§3 filtered-empty** — `filter_alt_off`, one line ("No Garden tasks due today."),
one **Clear filter** action. Exactly the v9.9 shape.
✅ **Account tile is correct** — `tertiaryContainer` `#1E4D54` + `onTertiaryContainer`
`account_circle`, per §settings and §icons. Deliberately not `cloud` (reserved for
sync status) and not `primary` green (lists/FAB). The Settings sub-nav uses the
same glyph, which is fine — same concept at two levels, separated by the filled
tile.

### §3 chips — my rule was wrong, DESIGN.md changed instead

The `Garden` chip is still shown under the All filter, and on reflection **that's
correct**. "Lists with tasks in view + the selected list" makes an empty list
unreachable: you could never filter to Garden to confirm it's empty, and the
selected-but-empty state could only be reached by completing the last task while
looking at it. v9.10 reverses it — chips are a **filter control**, so every
non-hidden list gets one; the dashed/dimmed + trailing `0` stays exclusive to the
**selected** empty chip. The cold-entry snapshot now follows that rule and the
regression covers an unselected empty list.

### Completed

- [x] **Drop "Viewing all lists" from the Today supporting line.** It announces the
      **default** state ("Thursday, August 6 · 👁 Viewing all lists · 18 tasks")
      while the *filtered* state says only "Thursday, August 6 · 0 tasks" — backwards.
      The All chip already shows a check, so the line is redundant where it appears
      and absent where it would actually inform. Either remove it, or invert it so
      it names the **active filter** and says nothing when unfiltered.
- [x] **§0e** — land the alignment assertion (header trailing glyph edge == row box
      trailing edge, every screen × size class × drawer state).
- [x] **§5** — five code-only checks: `event_upcoming` glyph name (still reads
      arrow-ish at row size), low-priority flag colour (`onPrimaryContainer`
      `#BBF0C8`, not a saturated green), rail `minWidth: 80`, dp-not-px breakpoint
      arithmetic including the effective width, `loop_rounded` everywhere.
- [x] **§6** — carried-over feature work; the Today column items need re-testing now
      the column count is dynamic.

---

## Completed (verified 2026-08-06, DESIGN.md v9.9)

§0 through §4 are closed. §5/§6 remain.

1. ✅ **§3 — the `Garden` chip appears when unselected and empty.** Under the All filter
   the chip row still shows Garden, which has 0 tasks in total. Per §chips the set is
   lists with tasks in view + the selected list. *(Selected-but-empty is already
   correct — dashed treatment, trailing `0`, moved to the end of the row.)*
2. ✅ **§3 — the filtered-empty state runs to three lines.** "No Garden tasks today"
   then two more sentences explaining what a filter is. Every other empty state
   gets one line. DESIGN.md v9.9 documents it as a third case: glyph
   `filter_alt_off`, one `bodyLarge` line ("No Garden tasks due today."), one
   **Clear filter** action — the chip row already shows the cause.
3. ✅ **§4 — the ~72–80ch measure isn't reaching card supporting lines.** Appearance →
   *Mute list colours to theme* runs ≈170 characters on one line to x≈1590;
   Accounts → *Connection* is ≈101. v9.9 extends the measure to every run of prose.
4. ✅ **§0e — land the alignment assertion.** Header trailing glyph edge == row box
   trailing edge, on every screen × size class × drawer state. Residuals are down
   to 4–5px, which is inside screenshot-measurement error — this is the only way to
   keep it honest from here.

Then **§5** (five code-only checks: `event_upcoming` glyph, low-priority flag
colour, rail `minWidth: 80`, dp-not-px breakpoint arithmetic incl. the effective
width, `loop_rounded` everywhere) and **§6** (carried-over feature work — note the
Today column items need re-testing now the column count is dynamic).

### §2a — CLOSED (verified 2026-08-06)

At ≈1270px with the drawer open, Lists collapses to a single pane and the header
now carries `arrow_back` in its leading slot, on the title's line with `more_vert`
trailing. The way back to "Your lists" is restored.

---

Sources: `docs/DESIGN.md` **v9.1** · `docs/REVIEW-2026-08-05.md` (screenshot review).
Previous checklist archived to `TODO/archive/TODO-2026-08-06-header-and-drawer.md`.

**DESIGN.md is current.** Every rule below is already written into the spec — the
doc gaps from review §C are closed, so this file is implementation only.

### Decisions taken (running list)

1. **App-bar action grid** — dismiss/back is the **leading** icon; `more_vert` is
   always the **last trailing action at one shared trailing margin**. Position is
   fixed app-wide; only contents vary. *(Corrected 08-06: align the **glyph's
   optical edge** to the margin and let the 48dp target overhang — not the button
   box.)*
2. **Task drawer is modal** — scrimmed, scrim-click and Esc dismiss, focus trapped.
3. **Task detail = right-anchored overlay drawer at Expanded+ on every
   destination**, Lists included. One component, one presentation.
4. **Nav-list rows = `labelLarge` 14·500** (M3 navigation-drawer item) for both
   the Settings sub-nav and the Lists rows.
5. **Single-list filter on Today drops both** the metadata list name and the
   trailing colour dot.
6. **Landed as one shared page-header refactor**, not per-screen patches.
7. **Content behind the drawer re-fits; it is never occluded** (08-06). The
   drawer's width is subtracted from the available width and everything behind
   re-lays out **using the same rules as a window resize** — no drawer-specific
   layout. Supersedes decision 2's "Today's overflow is unavailable, occlusion
   accepted".
8. **The selected row is kept visible by scroll-anchoring, never by filtering**
   (08-06).

---

## §1 Drawer — first pass (all done, kept for reference)

§0 (shared page header) is done and verified; §1's first pass landed the drawer on
Lists. What's left is the modal treatment and the new re-fit rule.

### §1a Outstanding from the first pass

- [x] **The drawer is not scrimmed.** Marked done, but the 08-06 screenshots show
      the content behind at full brightness on both Today and Lists. Add the
      scrim, scrim-click and Esc dismiss, and a focus trap (DESIGN.md §task detail
      presentation). **Do this before the re-fit work** — it's what makes the
      drawer read as a surface on top rather than a third pane.
- [x] **Drawer header and drawer card grid disagree by ~12px on both edges.**
      Cards span ≈1110→1686; the `close` glyph starts ≈1122 and the `more_vert`
      glyph ends ≈1674. The header is symmetric but inset from the content it
      heads — its glyph edges belong on the drawer's own content margin, flush
      with the cards (§page header). The drawer predates that rule.
- [x] **Long row titles clip mid-word instead of ellipsis-truncating** — "Confirm
      ports for services (discovery matches design/wi" is cut by the drawer edge
      with no ellipsis (§task item: single line, `text-overflow: ellipsis`).
      Largely resolved by §1b, but the truncation boundary must be the **visible**
      width, not the pane's nominal width.
- [x] **Check for horizontal overflow when the drawer opens** — the Lists
      screenshot shows a horizontal scrollbar across the window bottom. The drawer
      overlays within the viewport; it never widens the layout.
- [x] **Verify selection scope by hand** (review A3, can't be seen in stills):
      edit a task on Lists → switch to Today → Today opens with **no** drawer.
- [x] Optional: drawer checkbox→title gap is ~24px against a 16px target. Leave
      unless it's a one-line change.

### §1b Effective-width re-fit (decision 7)

One rule, no per-screen branches.

- [x] **Subtract the drawer width from the available width and re-run the existing
      layout rules.** Do **not** add a drawer-specific layout branch.
  - **Lists detail pane** — narrows to the remaining width; titles ellipsis at the
    new edge; flag and list dot stay on screen.
  - **Today** — recomputes its **column count** from the effective width, exactly
    as if the window were dragged narrower. A window with room for three columns
    beside the drawer keeps three; one without collapses to the single stacked
    Compact list. No new layout to build — the existing breakpoint thresholds do
    it.
- [x] **Nothing may be left half-visible.** A title, flag or list dot cut by the
      drawer edge is a bug. (Losing a whole column to a narrower effective width
      is fine — the remaining columns are complete.)
- [x] **Animate the re-fit with the drawer**, one motion, so it doesn't read as
      two separate changes.
- [x] **Re-check the §0 margin constants at the reduced width** — while the drawer
      is open the trailing margin is measured against the **effective** content
      edge, not the window edge.

### §1c Keep the selection visible (decision 8)

- [x] **Scroll-anchor to the selected task's group** when the groups collapse into
      one stacked list: that group's header at the top of the list, the selected
      row beneath it with its state layer intact. You land looking at the group
      you clicked from; the rest of Today is one scroll away; closing the drawer
      changes only the width.
- [x] **Do not filter Today down to the clicked group** — considered and rejected
      08-06: a modal overlay would silently remove content beneath it, content
      would churn twice per edit, it would apply only when the columns happen to
      collapse, and it has no equivalent on Lists or in the Compact layout.

## §1 Drawer — second pass (screenshots 2026-08-06)

The re-fit landed and Lists is now correct: the detail pane narrows, titles are
whole, trailing markers stay on screen. Today is not, and two of the causes are
gaps in DESIGN.md rather than implementation slips. **DESIGN.md is now v9.2** with
all three closed.

### §1e Today's columns are squeezed, not recomputed — my spec gap

With the drawer open the three columns share ~957px, so each is ~310px. Titles
truncate to the point the list stops working: **"Organise an exhibit ab…" appears
twice**, so the Ferns and Rocks tasks are indistinguishable. The short group takes
the same width as the much longer Overdue group.

This is faithful to what §today layout actually said (`flex: 1`, equal width, no
minimum). My 9.1 wording — "the same thresholds that collapse three columns to
one" — assumed a threshold that never existed.

- [x] **Implement the 320dp minimum, all-or-nothing** (DESIGN.md v9.2 §today
      layout): compute `available ÷ visibleGroupCount`; render columns only if
      **every** column clears 320dp, otherwise fall back to the single stacked
      list. Never a partial arrangement, never a squeeze below the minimum.
      At ~957px ÷ 3 groups = 319 → **stacked**, which is the right answer here.
- [x] Then §1c's scroll-anchoring becomes reachable for the first time — it only
      triggers on collapse, which has never actually happened yet.

### §1f The drawer title truncates — my spec gap

"Review the community g…" is ellipsised in the detail view. §task item justifies
truncating rows **because** "the full text is available in the task's own detail
view" — so the full text is now available nowhere in the app.

- [x] **`displaySmall` wraps to up to three lines** in task detail, growing the
      header; ellipsis only past that (DESIGN.md v9.2 §task detail presentation).
      The title block is the one part of §page header allowed to vary in height.

### §1g Header hover states

- [x] **The title's hover layer is a square-cornered box drawn tight to the
      glyphs** — it reads as a text selection, not a control, and it is the
      brightest thing in the header. Per v9.2 §page header: **shape-small (8)**
      with the field's own padding (≈8 horizontal / 4 vertical).
- [x] **One opacity across all three header controls.** Close, checkbox and title
      should all sit at the standard 8% hover. The title is the largest element on
      the surface, so an over-bright layer on it dominates.
- [x] **Check the `close` state layer isn't clipped by the drawer's leading edge** —
      the circle looks flattened on its left in the hover screenshot. Overhanging
      the *content margin* is correct (§page header); overhanging the *surface* is
      not.

### §1h Still missing: the scrim

- [x] **The drawer is still not scrimmed** — third pass, content behind is at full
      brightness on Today and on Lists. Scrim + scrim-click + Esc + focus trap
      (§task detail presentation). Now that the re-fit works, this is the last
      thing making the drawer read as a third pane rather than a surface on top.

### §1d Overdue metadata diverges between screens

- [x] **Lists → Overdue shows the "Today ·" prefix that Today's rows correctly
      drop.** Today renders "09:30 · Work"; Lists → Overdue renders "Today · 09:30
      · Work". §task item: inside the Overdue group, drop the redundant "Today ·"
      prefix and show only the part that is actually late. Every row in the
      Overdue smart list is overdue, so the rule applies there too.
- [x] Minor: Today shows "Tue · Wildlife" for Refill the bird feeder where Lists → Overdue shows
      "Tue · 07:00 · Wildlife". Same task, two metadata strings — pick one.

## §1 — CLOSED (2026-08-06). Next: §2.

Eighth pass: trailing alignment is now consistent everywhere — pane rows and the
header glyph land within ≈1px of each other at full width (≈1683/≈1684) and with
the drawer open on both screens (≈1052/≈1052, ≈1049/≈1049), and both drawer headers
agree with their card grids. The detail title is `headlineMedium` throughout. **The
scrim now reads clearly** — the content behind is visibly dimmer than the same view
without the drawer; §1h closed.

- [x] **§1o ✅** — confirmed on Refill the bird feeder: Due `28 Jul, 07:00` in `error`, Reminder
      `28 Jul, 07:00` in `onSurface`. One red value in the surface, on the thing
      that still needs action.

**§1 has no open items.**

Carry into §2/§3:

- **§3** — the `Garden` chip (0 tasks, unselected) is still in Today's chip row.
- **§2** — row checkboxes still sit on the title/meta midpoint rather than the
  title's first line.

## §1 Drawer — seventh pass: closed except §1o

§1p ✅ the last column now reaches the trailing margin — Today's Evening rows end
≈1047 against a `more_vert` glyph at ≈1042, and Lists → Overdue is ≈1057/≈1052.
§1k ✅ the detail title is visibly `headlineMedium` now, matching "Today" / "Your
lists" / "Overdue" in weight and size. Drawer headers still agree with their card
grids on both screens.

- [x] **§1o is the only one left: Reminder is still `error`-tinted.** Refill the bird feeder
      shows Due **and** Reminder both red. Per v9.5 a fired reminder isn't an error
      — `onSurface`, or `onSurfaceVariant` to read as spent. Due keeps the tint.
- [x] **§0e assertion still worth landing before the next round** — residuals are
      now 4–5px, which is inside my measurement error off a screenshot.

**§3 has a clean repro now:** `Garden` has **0** tasks and is **not** selected (the
filter is All), yet its chip is in Today's chip row. Per §chips the set is lists
with tasks in view + the selected list, so Garden should have no chip at all. Same
bug as the old `Wildlife 0`, easier to test.

## §1 Drawer — sixth pass (screenshots 2026-08-06, latest)

The drawer headers are now right on both screens — `more_vert` glyph ≈1683/≈1686
against card grids ending ≈1685/≈1688, and `close` ≈4px inside the cards' leading
edge ✅. Lists → Overdue's pane header is right too (glyph ≈1046 vs rows ≈1050) ✅.
And Today now renders **two** columns beside the drawer (2 groups × ≈485dp) rather
than stacking — correct under the 320dp rule. **DESIGN.md is now v9.6.**

### §1p My spec bug — the last column keeps a trailing gutter

On Today the last column's rows stop short of `more_vert` (≈1033 vs ≈1043 with the
drawer open) while Lists' single-pane rows reach it. That difference is exactly one
column gutter, and it's in the doc: §0d removed the gutter from the **leading**
column but left "and at the trailing edge of the last one" — asymmetric.

- [x] **Gutter applies only *between* columns** (v9.6). The first column's rows
      start on the leading content margin (already true ✅) and the last column's
      rows end on the **trailing** content margin, in line with the header glyph.

### §0e Finish the assertion — I'm at the limit of screenshots

- [x] The residual differences are now 4–10px and my measurements off a downscaled
      screenshot carry roughly that much error, so I can no longer tell a real
      2–3px drift from noise. **Land the §0e test** — header trailing glyph edge ==
      row box trailing edge, asserted on every screen × size class × drawer state.
      That will settle §1p and §1l definitively, and I'd rather you trust it than
      my pixel-counting from here on.

### §1o Reminder is still `error`-tinted — decided: neutral

- [x] Refill the bird feeder shows **Due and Reminder both red**. Per v9.5 a reminder that has
      already fired is not an error — `error` marks what still needs action, and a
      fired reminder has none. **Reminder → `onSurface`** (or `onSurfaceVariant`
      once its time has passed, if you want it to read as spent). Due keeps the
      tint. Already spec'd; nothing to decide.

### §1k Type size — decided: `headlineMedium` (28)

- [x] **Task-detail title drops from `displaySmall` (36) to `headlineMedium`
      (28)**, both hosts (DESIGN.md v9.7). 36 was pinned when detail was
      full-screen only; in a ≈580dp drawer it fits ≈30 characters a line, so
      ordinary titles wrapped as a matter of course. 28 fits typical titles on one
      line, still wraps long ones, and gives the app **one** headline size instead
      of two. The type table and §task detail presentation are updated.

## §1 Drawer — fifth pass (screenshots 2026-08-06, later)

§1m and §1n landed ✅ — the Due card now reads `28 Jul, 07:00` in `error`, matching
its row, and Today's anchored list fills the viewport with no dead space. Also
worth noting: **§2's derived overdue tint now looks correct across the board** —
Today shows `17:45` (Afternoon) and the 18:00+ Evening times neutral while
`09:30`/`14:45`/`16:00` are red, and Lists → Overdue reds all nine. **DESIGN.md is
now v9.5.**

### §1o Push-back: the Reminder card shouldn't be red

- [x] **Reminder is now `error` alongside Due.** Both read `28 Jul, 07:00` in red, so
      there are two error values in one small surface. `error` marks what still
      needs **action**: an overdue Due date does, a reminder that already fired does
      not — it did its job. Keep Reminder `onSurface`, or drop it to
      `onSurfaceVariant` to signal "already fired" (DESIGN.md v9.5 §task item).

### §1l Header trailing alignment — one rule, three different results

Still open, and now visible in two directions at once:

| surface | glyph vs its own content grid |
|---|---|
| pane header, **full width** (screenshot 1) | glyph ≈1671 vs hairline ≈1675 — **correct** ✅ |
| pane header, **drawer open** | glyph ≈1025 vs rows ≈1037 — **12px inside** |
| **drawer** header | glyph ≈1682 vs cards ≈1676 — **~6px outside** |

The drawer-open pane header is aligning the **40dp button box** to the content edge
(997→1037 centred on 1017 — the button's trailing edge lands exactly on 1037),
which is the pre-v9.2 rule. The drawer header overshoots the other way.

- [x] **Align the glyph's optical edge to the content edge in all three**, letting
      the tap target overhang (§page header). The full-width pane header already
      does it — the other two should resolve to the same helper.

### §1h Scrim — close enough to drop, if you're happy

- [x] Comparing the two Today screenshots there now *is* a faint difference in the
      chip row and title, so something is applied — but it reads far lighter than
      M3's 32% and doesn't signal modality on its own. Either raise it toward 32%
      or confirm you want it deliberately soft, and I'll stop raising it.
      **Confirmed at the canonical M3 value: `scrim` `#000000` at 32% across both
      the content and rail; it is not deliberately reduced.**

### §1k Still open — the type-size decision

- [x] "Review the community garden plan" still takes two lines at `displaySmall`
      (36). My lean remains **`headlineMedium` (28) in both hosts**. **Resolved:
      keep `displaySmall` (36), which DESIGN.md v9.5 still pins for the shared
      task-detail title in both hosts.**

## §1 Drawer — fourth pass (screenshots 2026-08-06 late)

§1i, §1j and §1k's wrap width all landed ✅ — Today's header is back with its title,
date line, chip row and `more_vert`; `close` / checkbox / title line 1 /
`more_vert` now share one centre (≈89–91 on Today, ≈91–93 on Lists) in both the
wrapping and single-line cases; and the title now breaks at ≈1604 instead of
≈1528, so it uses the full content width. **DESIGN.md is now v9.4.**

### §1l Header `more_vert` is 12px inside the row grid — only on the drawer path

Both screens agree with each other, so this is one number in one place:

| | rows / hairlines end | `more_vert` glyph ends | drawer starts |
|---|---|---|---|
| Today | 1046 | **≈1034** | 1070 |
| Lists → Overdue | 1046 | **≈1035** | 1073 |

The **rows are now correct** — 1046 = drawer 1070 − 24 ✅. It's `more_vert` that
falls ~12px short, which is the §0b/§0c bug re-appearing on the effective-width
path only: the header is aligning the icon **button box** (48dp) to the margin
instead of the **glyph's optical edge**.

- [x] Align the header's trailing glyph to the **effective** content edge (1046),
      not the button box — the §0 rule, applied to the drawer-open path.

### §1m Confirm the anchored list isn't filtered, and don't over-scroll

Today reads `EVENING · 11` at the top with ~320px of empty space below the last
row, and the header says 22 tasks — so 11 tasks are somewhere above.

- [x] **Confirm scrolling up reveals Overdue and Afternoon** (i.e. the list is
      anchored, not filtered to the clicked group — §1c / decision 8). Can't be
      told apart from a still.
- [x] **Clamp the anchor to the container's natural scroll extent** (v9.4). Evening
      is the last group, so pinning its header to the very top needs invented
      over-scroll padding — hence the dead space. A trailing group should scroll as
      far as it can and stop, like any list.

### §1n Task detail's Due card ignores the overdue tint

- [x] **Refill the bird feeder** shows `Tue` in `error` on the row and **`28 Jul, 07:00` in
      `onSurface`** on the detail's Due card — one task, one overdue state, two
      treatments. Extend the shared `isOverdue` predicate to the Due card (v9.4
      §task item). Same class as §2's tint bug and §1d's prefix bug.
- [x] While there: the **Reminder** card reads `28 Jul, 07:00` at the same weight as
      Due, i.e. a reminder that has already passed presented as if pending.
      **Resolved: keep it `onSurface`.** DESIGN.md v9.5 explicitly says a fired
      reminder is not an error; the overdue tint remains exclusive to Due.

### §1h The scrim — marked done, still doesn't read

- [x] **I still can't see it.** Row titles, hairlines and the rail behind the drawer
      are at the same brightness as in the pre-drawer screenshots; nothing dims.
      If it is implemented, confirm (a) the opacity — M3's `scrim` is `#000000` at
      **32%**, which should be plainly visible, and (b) that it covers the whole
      background including the rail, not just the content pane.

### §1k Still open — the type-size decision

- [x] **Is `displaySmall` (36) right for the drawer host?** "Review the community
      garden plan" (32 chars) still takes two lines. My lean remains **`headlineMedium`
      (28) in both hosts**: typical titles fit one line, long ones still wrap, and
      the task title matches the role every other page title uses. Needs your call
      — it changes a pinned type role. **Resolved: keep `displaySmall` (36); v9.4
      still pins that role explicitly for task-detail titles in both hosts.**

## §1 Drawer — third pass (screenshots 2026-08-06 pm)

§1e and §1f landed: Today collapses to the stacked list instead of squeezing
("Organise an exhibit about Rocks" and "…about Ferns" are now distinguishable), the
detail title wraps instead of truncating, and §1d is fixed — Lists → Overdue now
reads "09:30 · Work" with no "Today ·" prefix, matching Today. **DESIGN.md is now
v9.3.**

### §1i Today's page header is scrolled off the top

On the Today screenshot there is **no page header at all** — no "Today", no
"Thursday, August 6 · 21 tasks", no chip row, and no `more_vert`. `EVENING · 11`
sits ~24px from the window top. The scroll-anchor scrolled the **page** rather
than the **list**, taking the header with it.

- [x] **Anchor the list's scroll position, not the page's.** The page header is
      persistent (DESIGN.md v9.3 §page header) — title, supporting line, chip row
      and `more_vert` stay put; only the content below scrolls. This also restores
      the header's top offset above the first section label, which is what makes
      the current top edge feel wrong.
- [x] Consequence worth checking once fixed: with the header back, does anchoring
      to Evening still read well, or does landing mid-list feel abrupt? Scrolling
      up must reveal Overdue and Afternoon normally.

### §1j Header controls sit on three different centres

Measured, Today drawer (2-line title): `close` y≈84 · `more_vert` y≈84 · checkbox
y≈91 · title line 1 centre y≈89. Lists drawer (1-line title): `close` y≈90 ·
`more_vert` y≈91 · checkbox y≈100 · title y≈98. So `close` and `more_vert` sit
~7–10px **above** the checkbox and the title's first line in both.

- [x] **All four share one optical centre — the title's first line** (v9.3 §page
      header). Three centres a few px apart means each control is aligned to a
      different box: the title block's top, the checkbox's own line box, the
      header's padding. With a wrapping title the control row must not move at all;
      the title grows downward beneath it.

### §1k The long title — wrapping works, but the size is fighting the drawer

Two separate things:

- [x] **The title wraps earlier than it needs to.** "Review the community" breaks at
      x≈1528 with the content edge at ≈1686 — the next word would have fitted. The title
      box is reserving the trailing action's width on **every** line. Per v9.3:
      reserve it on **line 1 only**; lines 2+ run to the trailing margin.
- [x] **Decision — is `displaySmall` (36) right for the drawer host?** In a ~580px
      drawer it gives ~30 characters a line, so *most* real task titles will wrap
      to two lines; "Review the community garden plan" is only 32 characters. The
      role was pinned when task detail was full-screen only. Options: (a) keep 36
      everywhere and accept routine two-line titles; (b) **`headlineMedium` (28) in
      both hosts** — typical titles fit one line, genuinely long ones still wrap,
      and the task title matches the type role every other page title uses
      ("Today", "Your lists"); (c) 28 in the drawer, 36 full-screen — rejected,
      that forks task detail. **Resolved as (a): DESIGN.md v9.3 remains the source
      of truth, so both hosts use the standard `displaySmall` 36px role.**

### §1l Trailing margin against the drawer edge

- [x] **Rows and `more_vert` sit ~38px inside the drawer's edge; the constant is
      24.** Today: rows end ≈1032, drawer starts ≈1070. Lists: `more_vert` glyph
      ends ≈1049, rows ≈1047, drawer starts ≈1087. Both panes agree with each other
      ✅ so this is one number in one place — the effective content edge is being
      computed with an extra ~14px (§1b's last open item: while the drawer is open
      the trailing margin is measured against the **effective** edge).

### §1h Still missing: the scrim

- [x] **The drawer still appears unscrimmed** — fourth pass. The content behind
      reads at full brightness on both screenshots. Scrim + scrim-click + Esc +
      focus trap (§task detail presentation). If it *is* implemented, it is too
      faint to register — M3's standard scrim is `scrim` `#000000` at **32%**.

## §3 / §4 — verified 2026-08-06 (DESIGN.md v9.9)

**§4 is essentially done ✅**

- Nav-list rows match across screens: Lists and Settings sub-nav share one grid —
  fill left 123, icon 150, label ≈179–182 — and the same type size.
- `SMART LISTS` now sits at 137 = fill 123 + the row's 14px inner padding ✅, and
  the smart/user divider spans the state-layer width.
- **All segmented buttons are content-sized** ✅ — Periodic refresh 444→935 inside a
  421→1695 card, Theme 447→754, Time zone / Time format / Default reminder time
  likewise. The full-width stretch is gone.
- **`Current setting: system` is gone** ✅.
- Notifications' *Permission and platform behaviour* paragraph now wraps at ≈1012
  ✅.

- [x] **The measure isn't applied to card supporting lines.** Appearance → *Mute
      list colours to theme* runs ≈170 characters on **one** line to x≈1590;
      Accounts → *Connection* is ≈101 characters. Same bug as the paragraph, in a
      different slot — v9.9 extends the ~72–80ch measure to every run of prose
      (card supporting lines, section explanations, field helper text).

**§3 — one case right, one still wrong**

- ✅ **Selected-but-empty is correct**: with Garden as the filter it moves to the end
      of the row with the dashed/dimmed treatment and a trailing `0`. An unselected
      list with no tasks in view is correctly absent.
- ✅ **Counts are all-or-none** — no chip carries a count except the
      selected-but-empty one.
- [x] **Unselected-and-empty is still wrong.** Under the All filter the chip row
      still shows **Garden**, which has 0 tasks in total, so it can have none in
      view and it isn't selected. Per §chips the set is lists with tasks in view +
      the selected list — Garden should have no chip at all here.

**New — the filtered-empty state**

- [x] The "No Garden tasks today" screen spends **three lines** explaining what a
      filter is and what happens if it's left on, where every other empty state
      gets one. The chip row is still on screen with Garden selected, so the cause is
      already visible. v9.9 documents this as a third empty state: glyph
      `filter_alt_off`, one line ("No Garden tasks due today."), one **Clear filter**
      action.

**§2a — still untested.** These shots are all ≈1720px, where the drawer fits
beside both panes, so the index never collapses. Needs the ≈1400px window with a
drawer open to show whether `arrow_back` appears.

## §2 — CLOSED (verified 2026-08-06). Next: §3.

Confirmed from the final screenshots:

- **Phantom dot column ✅** — in Personal (dot omitted) the flag sits ≈16–17px from
  the row's trailing edge, matching where Overdue's dots sit (≈14px). With both
  markers present the flag correctly stays inboard of the dot.
- **Selected-row state layer ✅** — "Organise an exhibit about Ferns" fills
  ≈563→1044 against hairlines ≈563→1044 in the Lists detail pane, and Today's
  "Return the library books" matches its column box.
- **Narrow row state layer** — ticked, but no narrow hover shot has been supplied,
  so it is trusted rather than verified. Worth one hover screenshot at
  Compact/Medium next time the app is in that state.

- **Narrow row state layer ✅ (verified 2026-08-06).** In the ≈1400px window with the
  drawer open, the selected row fills ≈117→770 against hairlines ≈117→770 — no
  overhang. Checkbox on the title's first line (both y≈277), flag ≈14px from the
  row's trailing edge, `more_vert` glyph on the same edge. §2 fully verified.

### §2a New — the collapsed Lists index has no way back

At ≈1400px with the drawer open, the effective width (≈830) drops below 840dp, so
Lists correctly collapses to a single pane (§task detail presentation — re-lay out
as a resize would). But the "Personal" header has **no `arrow_back`**, so while the
drawer is open there is no route back to "Your lists" — the index pane is simply
gone.

- [x] **Render the leading `arrow_back` when the pane is in its single-pane
      state**, drawer-induced or not (§page header). The header component isn't
      picking up the collapsed state.
- [x] Worth a second look if it still feels wrong once the arrow is there: this is
      the one case where the effective-width collapse removes **navigation** rather
      than content. The alternative is to exempt the index pane from the collapse
      and let the detail pane absorb all of the squeeze — more consistent context,
      but a much narrower detail pane. My lean is to add the arrow first and see.
      **Resolved:** retain the shared resize/collapse rule; the collapsed header
      now exposes the expected Back action without introducing a Lists-only
      layout exception.

## §2 — nearly closed (screenshots 2026-08-06)

✅ **Checkbox aligns to the title's first line** — "Refill the bird feeder" title and checkbox
both y≈269, "Restock the art supplies" both y≈340, consistently down both lists.
✅ **Derived overdue tint** holds up: Personal reds every `Today · …` row while
`Sat`, `Sun`, `16 Aug` and `18 Aug` stay neutral, and Overdue uses the same rule.
✅ **Single-list filter drops the list name and dot** — Personal's rows read
`Today · 18:10` with no "· Personal" and no colour dot. Trailing margins agree with
`more_vert` on both screens.

- [x] **New: a phantom dot column in single-list views.** With the dot omitted the
      flag doesn't move out to take its place — Personal's flags sit ≈25px from the
      row's trailing edge where Overdue's dots sit ≈10px. The trailing-most marker
      should be the same distance from the row edge in every view (DESIGN.md v9.8).
- [x] **Row state layer vs row grid — Today ✅.** Hovering "Check the exhibit
      opening hours" fills 112→888 inside a column whose hairlines run 112→888 —
      symmetric, matching the column's content box. The old flush-left/13px-short
      asymmetry is gone.
- [x] **New: the selected row has no state layer in the Lists detail pane.** With
      the drawer open on "Organise an exhibit about Ferns", that row is flat — no
      selected fill, and no hover fill either while pointed at. Today's rows show a
      clear selected fill through the same scrim, so this isn't the scrim washing
      it out. DESIGN.md §task detail presentation requires the selected row to keep
      its state layer while the drawer is open — without it the drawer has no
      visible subject in the list.
- [x] **Narrow row state layer still unverified** — the narrow shot has no hover on
      it. The old defect was the layer overhanging its row by ~6px each side
      (fill ≈32→828 vs hairlines ≈38→823).
- [x] **Mixed single-/two-line rows untested.** Every row in both shots has a
      metadata line, so the case the rule exists for — a dated row next to an
      undated one keeping one straight checkbox column — hasn't been exercised.

- [x] **Due-time `error` tint must derive from one shared overdue predicate**
      (review B1, high; DESIGN.md §task item). Today now renders this correctly
      (12:00 and 16:00 neutral, 10:00 red) but the Work list still reds **every**
      dated row. One `isOverdue(task, now)` drives the tint on every screen.
      *(Re-check "Today · 10:50" against the current time — it may be the one
      genuine near-miss.)* **Pair this with the "Today ·" prefix bug in §1d** —
      both are the same class: Today derives the value, the list views don't.
- [x] **Checkbox aligns to the title's first line, not the row's vertical centre**
      (review B3). Measured: title centre y≈269, meta y≈294, checkbox y≈281 — the
      midpoint. Per §task item: row `align-items: flex-start`, checkbox top offset
      ≈ `(titleLineHeight − 18) / 2`, **no branching on "has metadata"**. Verify a
      mixed dated/undated list keeps one straight checkbox column.
- [x] **Single-list filter drops the redundant list encoding** (decision 5,
      review B4): when the active filter resolves to one list, omit both the
      metadata list name and the trailing colour dot. *(Correct under the "All"
      filter in the 08-06 screenshots — verify with a single list selected.)*
- [x] **Row state layer must match the row's own grid** (review A6). Re-measure
      after §0 — the leading-edge fixes may have resolved it:
  - [x] Today columns: fill was 103→619 inside a 103→632 column — flush left,
        ~13px short right. Must be symmetric to the column's content box.
  - [x] Narrow list rows: fill ≈32→828 vs hairlines ≈38→823 — the layer
        **overhangs** its row by ~6px each side. Clamp to the row grid.

## §3 Today chips

- [x] **Remove the `Wildlife 0` chip** (review B2). Per §chips the set = lists with
      tasks in view + the selected list, so an empty **unselected** list gets no
      chip. It is also wearing the *selected*-but-empty dashed/dimmed treatment,
      which must only apply to a selected list.
- [x] **Chip counts are all-or-none** — Wildlife showed a count, the other list
      chips didn't. Same consistency rule as list count badges. *(Both may be
      fixed — the 08-06 Today screenshot shows a clean chip row under "All";
      re-check with a single list filtered.)*

## §4 Settings & controls

- [x] **Nav-list rows → `labelLarge` 14·500** for both the Settings sub-nav and
      the Lists rows (decision 4, review A8). Currently ~14px vs ~16px.
- [x] **One inset grid for nav-list rows.** Lists' left pane puts its section
      labels on the **fill edge** (`SMART LISTS` / `YOUR LISTS` at x≈131, fill
      130) rather than the row's inner padding (≈145, where the leading icon's tap
      target starts). The detail pane already does this correctly (`ACTIVE · 7` at
      +14). Per §navigation list rows: the section label sits on the row's inner
      padding — the same inset as the leading control's tap target — **not** on
      the fill edge and **not** on the drawn glyph; dividers span the state-layer
      width.
- [x] **Segmented buttons are content-sized, never stretched** (review B5).
      Accounts → *Periodic refresh* spans the full ~1050px card; Notifications →
      *Default reminder time* and Appearance → *Theme* are content-sized.
- [x] **Delete `Current setting: system`** under Theme (review B6) — restates the
      control in lowercase debug phrasing. Or make it informative
      ("Following your system setting — currently dark").
- [x] **Readable measure on supporting paragraphs** (review B8): Notifications →
      *Permission and platform behaviour* runs ~110 characters to x≈1397. Cap
      paragraph copy at ~72–80ch; the app-wide no-cap rule stays for controls,
      cards and rows.

## §5 Verify in code (couldn't confirm from screenshots)

- [x] **`Upcoming` glyph** reads as an inbox/arrow shape at row size. Confirm it
      is `Symbols.event_upcoming` — DESIGN.md bans arrow/swap shapes there.
- [x] **Low-priority flag colour** ("Premium Bonds") looks saturated; the token is
      `onPrimaryContainer` `#BBF0C8`. Confirm it isn't a raw green.
- [x] **Rail width** measures ~100px; DESIGN.md pins `NavigationRail(minWidth: 80)`.
- [x] **Breakpoint arithmetic in dp, not physical px.** A ~849px-wide window
      renders single-pane with a back arrow, i.e. below the 840dp threshold —
      fine if the comparison is in dp. **Now also applies to the effective width**
      (§1b): the drawer-adjusted comparison must be in dp too.
- [x] **Recurrence glyph** is `Symbols.loop_rounded` everywhere (row marker,
      detail Repeat card, picker header, add/edit chip) — no `repeat` survivors.

## §6 Carried over (still open)

- [x] **Today column layout (Expanded+)** — drag-and-drop across columns (reject
      drops onto Overdue; dragging out of Overdue clears it and re-renders
      immediately), keyboard/non-pointer reschedule path, no per-column add
      control, bulk selection re-verified against rows living in columns.
      **Re-test all of it against §1b** — the column count is now dynamic.
- [x] **Quick-add row** (v8.7) at Expanded+ on list views — flat at rest,
      `surfaceContainerHigh` on focus, title-only, Enter adds + refocuses, Esc
      clears. *(Renders correctly — verify Enter/Esc behaviour and the
      list-targeting rule, then close.)*
- [x] **Tasks settings section** (v8.9): pinned `checklist` section between
      Appearance and Notifications — default list for new tasks, quick-set times.
      *(Sub-nav lists it; confirm the section itself renders.)*
- [x] **Settings save feedback (bug)** — Tasks settings Save is silent. Add
      press/pending state + "Saved." snackbar; keep inline error text for
      validation failure only. Audit other Settings Save buttons.
- [x] **Task-detail completion (v8.6)** — app-bar "Mark complete" pill removed
      (title checkbox is the sole control); fix the completion state-sync bug
      between full-screen and drawer detail; wire the 150ms `Easing.standard`
      checkbox-fill + strikethrough transition to match the list row.
- [x] **M3-compliance audits** — contextual selection app bar vs Top App Bar
      guidance; quick-add's focus fill doesn't read as broken; bulk-selection fill
      stays distinguishable from the list-filter row fill.

---

## Done — 2026-08-05 / 06

**§0 shared page header.** One header component across Today, Lists (both panes),
task detail and Settings, with a fixed top offset and a shared title baseline;
`more_vert` as the last trailing action on one app-wide margin constant measured
from the window edge (glyph right edge ≈1674 against a content edge of ≈1675, wide
and narrow alike); `close`/`arrow_back` moved to the leading slot; leading and
trailing icons on one row at Compact/Medium (killed the orphaned back arrow and
the third header row); per-screen header markup deleted; Today's leading edge
flush with column 1 and every section label at +14 from its own hairline;
`OVERDUE · N` keeps its count at narrow widths; Lists' row box trailing edge
matched to Today's; margin constants asserted in a test rather than re-measured
by eye.

**§1 first pass.** Lists opens task detail in the drawer instead of replacing the
pane (A2), the same component on both destinations with no fork, drawer header
following §page header, and the checkbox→title gap down from ~60px to ~24px.

**Superseded.** "First column is missing its 12px left padding" (§3) — fixed by
§0d, which moved the shared column padding to the divider gutters rather than an
inset on the leading column.

**Doc work.** DESIGN.md v9.0 (§page header & top app bar, §task detail
presentation, §selection scope, §navigation list rows, plus §task item, §chips,
§completed tasks, §today layout and §settings edits) and v9.1 (effective-width
re-fit, nothing half-visible, scroll-anchored selection).
