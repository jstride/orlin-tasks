# design system ↔ app alignment — review

Compares the published design system (`../orlin-design-system/`: tokens,
`components/components.css`, React components, `ui_kits/orlin-tasks/`,
`readme.md`) with the app and `docs/DESIGN.md` (v9.19). Every finding was
checked against git history, the decision records (`TODO/TODO.md`,
`TODO/archive/`, `docs/archive/reviews/`, `docs/reviews/settings.md`, the
DESIGN.md changelog) and the widget tests, so that recorded app decisions are
**not** reverted to match the DS.

`[P1]`/`[P2]`/`[P3]` as in the other reviews. Each app fix lists the tests that
pin the current value — the fix includes updating them.

**Abbreviations**

| key | path |
|-----|------|
| SC | `lib/app/startup/startup_content.dart` |
| TH | `lib/app/theme/app_theme.dart` |
| AS | `lib/features/account_setup/presentation/account_setup_screen.dart` |
| NG | `lib/infrastructure/notifications/flutter_local_task_notification_gateway.dart` |
| D | `docs/DESIGN.md` |
| TT | `TODO/TODO.md` |
| SR | `docs/reviews/settings.md` |
| AR | `docs/archive/reviews/` |
| W | `test/widget_test.dart` |
| AT | `test/app/theme/app_theme_test.dart` |
| DS | `../orlin-design-system/` |

Line numbers are as of `47b2513`; D line numbers drift between versions.

---

## 0. Provenance

- The DS was generated on 2026-10-08 from **`d87df04`**. Its spec copy
  (`DS/guidelines/orlin-tasks-DESIGN.md`) equals `d87df04:docs/DESIGN.md`
  except the branding section, which the DS edited deliberately.
- Only one design change has landed since: **`2aec813`** (list-picker colour
  tile, D §pickers).
- Several design decisions hide in commits whose messages don't say so:
  `f9e99bc` "Refactor widget tests" (drawer width clamp, surface, elevation),
  `d87df04` "enhance task sorting" (D v9.18 + v9.19, incl. *wide rows fade*),
  `80e550c` "add inverse surface colors" (popover shadow removed, menu row
  heights).
- Precedence for resolving future drift: **D → TT decisions → tests → DS.**

---

## A. Decisions

Status after the 2026-10-10 review. **A1 and A2 were answered directly.** Items
that are wording or simple values were resolved by taking the design-system
version (stated preference: align to the DS where it's wording/simple). What
remains open is visual, behavioural or asset work.

### Resolved

- [x] **A1 — Today chips: keep as built.** The screenshot is the intended look
  and behaviour. The chip set stays **context-derived** (`_todayChipCollectionIds`,
  SC:1203-1243: lists with a task that is overdue, due today or has a reminder
  today — completed included — ∪ selected lists; `All` pinned; selected-but-empty
  moved to the end). Look stays as built: outlined chip, check on `All`, list-colour
  dot, padding 16, gap 9, 56px fade, 40px row. Consequences: the D:668 "every
  non-hidden list" paragraph and the v9.10 changelog row are superseded; the DS
  chip components follow the app (B10); the old chip metric item is dropped (C15).
  **Colour check** — the dot is the list's *accent* via
  `_collectionAccentColorForCollection` → `tileColorsForCollection`
  (`task_collection_colors.dart`), muted unless "Mute list colours" is off. The
  generated palette was compared against the DS `--list-*` tokens: **53 of 54
  identical, dark and light.** The one difference is the DS light
  `--list-red-container` `#FED5D2`; the DS's own rule (chroma 16, tone 90, hue 25)
  yields `#FFDAD6`, which is what the app renders → the DS token is wrong, not the
  app (B20).
- [x] **A2 — Attribution: keep, as "Sindorin".** About keeps "by" + company name,
  but the company name is capitalised: **"by Sindorin"**. The product stays
  lowercase (**orlin**, **orlin tasks**). Changes: SC:12413 `'by sindorin'` →
  `'by Sindorin'`; D §branding ("sindorin, always lowercase" → "Sindorin"; keep
  "smaller and lighter, never dominant"); DS readme ("No parent-company
  attribution appears anywhere") and the About kit (B1). Copyright strings already
  say "Sindorin".
- [x] **A3 — Mute-setting copy → DS wording.** "Soften each list's colour to match
  your theme. Turn off to show the exact colour saved on your server. Your saved
  colours never change either way." (DS `Settings.jsx:77`) replaces the "CalDAV
  colour… current Material 3 theme" text (SC:12203-12206). Update D:1484-1487; no
  exception to D:2250 needed. The Edit-list caption "Toned to match your theme"
  is already compliant.
- [x] **A4 — Today empty copy → DS wording.** "No tasks. Add one when you're
  ready." replaces "Nothing due today. Enjoy it." (SC:8394) in both variants
  (AR/today.md 6a/6b); keep the "Browse your lists" nudge. Tests: W:5985, 6086.
- [x] **A5 — Due-date glyph → `event`** everywhere a due date is shown or set
  (editor Due chip SC:3357, Schedule dialog SC:3807, all-day panel SC:5714,
  selection bar SC:14696, detail Due tile SC:17392); `schedule` stays
  time-of-day only. Update D:906. Changelog 8.8 names the *action* "schedule", not
  the glyph, so no recorded decision is reversed.
- [x] **A6 — Detail tile placeholders → DS.** Empty tiles read "None"
  (Due, Reminder, Priority) and "Does not repeat" (Repeat); notes placeholder
  "Add notes" (no ellipsis). Replaces "Add due date…", "Add repeat…", "Add
  reminder…", "Add notes…", "No priority" (SC:17395-17458, 4663, 17599).
  Tests: W:8579-8595, 9098.
- [x] **A11 — Simple values → DS.**
  - dependent-control dim 0.45 → 0.38, header stays full opacity (SC:11997; W:1791)
  - hidden-list dot 12 → 9 (SC:12925; W:1036)
  - account name `titleMedium` → `titleLarge` (SC:12755; resolves D:1326 vs D:1371)
  - account tile 52 → 48 (SC:12741; DS `IconTile.prompt.md` example 52 → 48)
  - "View logs (N)" → "View logs", tonal (SC:12441; W:2056)
  - "Synced." snackbar gets the close button (D:2134; SC:2924)
  - density: no code change — Flutter's default is compact on desktop (the 40dp
    button minimum becomes 32); add one sentence to D.
- [x] **A12 — Content max width: the app is right.** D:1760-1773 freezes the
  trailing edge "at the position it reached at the top of Large"; 1600 − 2×24 =
  1552 is exactly that. Only the DS token `--content-max: 1599px` is ambiguous —
  relabel it (B21). No app change.

### Resolved by Material 3

Checked against the M3 token data shipped in the Flutter SDK
(`dev/tools/gen_defaults/data/*.json`, v6_1_0) and Flutter's `_*DefaultsM3`
classes; where M3 has a rule, it settles the question.

- [x] **A7 — Detail drawer look → the DS look, which is M3's modal side sheet.**
  Flutter's M3 drawer defaults: `surfaceContainerLow`, 16dp radius on the leading
  edge, elevation 1 with a *transparent* shadow colour (nothing is drawn). M3's
  optional divider sits between body and actions, not on the leading edge. The
  app's `surfaceContainerHigh` + elevation 3 + left hairline (SC:6857-6870) is not
  M3 and breaks D:219. Width (46%, 420–640) stays orlin's own call (B13). → C28.
- [x] **A10 — Title weight → use bundled Roboto Medium; no new asset.** M3's
  typeface tokens give *display, headline and title-large* the **brand** typeface
  (weight 400) and *title-medium, title-small, body and label* the **plain**
  typeface (title-medium/small and label = 500, body = 400); both references
  default to Roboto. So Roboto Flex is only needed at weight 400 — the bundled
  static Regular already covers it — and `titleMedium`/`titleSmall` belong in
  Roboto, where the bundled Medium (500) is a true 500. No variable font, no
  licence question. DS tokens already updated (B22). → C29.
- [x] **A11b — Layout numbers.** Gutter 10 and header→chips 18 are off the 4dp
  grid and outside D's spacing scale (4·8·12·16·20·24·32·48) → **12** and
  **16** (C30). Title row stays **40**: an M3 icon button is a 40dp container
  (`minimumSize 40×40`) inside a 48dp target (`kMinInteractiveDimension`), so a
  36dp row can't hold it — the DS is the side that changes (B23). Lists pane: M3
  has no verified number for it, so keep **420** (on-grid, no DS token — the
  kit's 380 is an illustration) and update the kit (B23).
- [x] **Confirm — `Icons.brightness_6`.** `Icons.*` is the legacy Material Icons
  font; Material Symbols is M3's icon set and the one this project uses. → move
  it to Material Symbols (C1).
- [x] **Verified while checking** (no change from earlier items): M3 filled
  text-field indicator is `onSurfaceVariant` / focus `primary` / error `error`
  (C6); M3 outlined segmented button's *unselected* label is `onSurface` (C27);
  M3 checkbox is an 18dp box with a 40dp state layer, inside a 48dp target —
  which settles the 40-vs-48 inconsistency D has between D:256 and D:388.

### Resolved by your decisions (second round, 2026-10-10)

- [x] **A8 — Hairline between selected rows → M3-compliant: always draw it.**
  M3's divider (`outlineVariant`, 1dp) is a list-level element and M3 has no
  rule that a selected or hovered item removes it. The app already behaves this
  way (SC:15430-15435) and so does D v9.17's own first sentence ("a fill never
  deletes a divider in any state"). What changes is the stale v9.13 wording at
  D:924-929 ("two adjacent filled rows need no line"). **DS done:**
  `Today.jsx` no longer hides the divider between filled rows; `TaskItem.prompt.md`
  says always drawn. App: no code change; tests already fine.
- [x] **A13 — Menus/popovers → M3 elevation level 2.** M3 menu container is
  `surfaceContainer` at level 2 (3dp in Flutter); the DS already draws it. The app
  has been overriding it to none (`elevation: 0`, SC:16570, 16610; popover
  SC:14032-14033) — that reverses the old TT:344-349 / `80e550c` decision, as
  agreed. Same rule applied to the neighbours: **FAB** is M3 level 3 (6dp) but the
  theme overrides it to 3 (TH:166); **snackbar** is level 3 (DS `.o-snackbar` now
  carries it — done); dialogs are level 3 with a transparent shadow in Flutter's
  M3 defaults, and bottom sheet / side sheet are level 1 with a transparent shadow
  — leave those at Flutter's defaults (no override in the app). → C31.
- [x] **A9 — Brand art: the DS owns the artwork; apps render it from the files'
  numbers.** Findings that decided it:
  1. **Mark and icon are two circles.** `_OrlinMarkPainter` (SC:19153) uses the
     same numbers as `orlin-mark.svg` / `orlin-icon.svg` (r 328 / stroke 18 and
     r 224 / stroke 102 on a 1024 grid) with theme roles — it *is* the brand
     file, as code: three draw calls, no decode, crisp at any DPI, light/dark
     aware. The DS's own `BrandMark.jsx` does the same. Keep it; the DS rule was
     "never redraw", which now reads "render from the numbers" (done).
  2. **The wordmark files were the problem, not the approach.**
     `orlin-wordmark.svg` held live `<text>` (needs Roboto Flex 800; no SVG
     renderer in Flutter would draw it), and the PNG was rasterised with a
     fallback face: its "orlin" is ≈185 units wide where Roboto Flex 800 is ≈153
     (measured from the font file), with the light-mode palette baked in — which
     is why the app flattens it with `srcIn` in dark mode. **DS done:** both
     wordmark SVGs regenerated with the text outlined (Roboto Flex wght 800,
     opsz 78, −2.5 tracking; 1.4 KB of path data, rendered and checked) — no
     font needed anywhere.
  3. **History:** the beta review asked for live text in Roboto Flex 800
     (AR/beta/first-run-splash.md:58-60); the PNG arrived the next day (`d2e1f60`)
     because the 800 face isn't bundled — a workaround for the same gap as A10,
     not a fidelity decision. `bootstrap_guard_test.dart:51-53` forbids a
     `_OrlinWordmarkPainter` class; that guard is about *font-dependent text* at
     startup (Windows splash, `60d2450`). A path painter has no font dependency —
     update the guard rather than work around it.
  4. **No `flutter_svg`.** It can't draw `<text>`, the mark is three draw calls,
     and AGENTS.md says no dependency without need.
  5. **Onboarding illustration stays a themed painter.** The SVG is a dark-only
     artwork (hard-coded hexes, gradient, dashes); the app's painter maps it to
     theme roles — a deliberate port, not drift.
  6. **PNGs remain for bitmap-only uses:** Windows toast icon
     (`flutter_local_task_notification_gateway.dart:709`), OS launcher icons,
     the pre-theme splash (`main.dart:83`).
  **Cost:** the PNG set is ≈200 KB across 1×/2×/3× (icon 14/30/48 KB, mark
  13/28/44 KB, wordmark 4/9/14 KB), decoded and cached as images; the painter
  route is 0 KB of assets, ~1.4 KB of path data and 2-4 draw ops. → C32, B24.
- [x] **A14 — Icon style → Outlined (revised; done).** M3 does **not** prescribe a
  Material Symbols style — a web check found no default, only "pick one and be
  consistent" — so I withdraw my earlier "M3's default is Outlined". The call was
  made on practical grounds, with your OK to change it: Outlined is what the app is
  built with (63 of its 65 glyphs), it is the lightest (Flutter's `font-subset`
  over the glyphs in use: Outlined 119 KB, Rounded 172 KB, today's mix ≈ 124 KB),
  it ships one family instead of two or three, and it needs **6 refs moved** instead
  of ~179 refs and ~49 tests. What it gives up: Rounded echoes the circular mark.
  Reversible — the change is mechanical either way. **Done:** app (C1), `DESIGN.md`
  §iconography (v9.20), DS tokens/readme/Icon docs.

### Open

- Nothing is open apart from confirming the A14 reading above.

---

## B. Decided in the app → update the design system

These are recorded decisions the DS failed to capture. Change the DS (and the
stale D line where noted), not the app.

- [x] **B1 — Re-sync the spec copy — done.** `DS/guidelines/orlin-tasks-DESIGN.md`
  is now `docs/DESIGN.md` v9.20 (includes `2aec813`'s list-picker tile). Branding
  (A2): readme "Naming" and the About kit (`Settings.jsx`) now say "by Sindorin".
- [x] **B2 — Scrim covers the rail.** TT:1112-1116 "Confirmed… 32% across
  both the content and rail"; W:7412-7469 asserts the scrim rect equals the rail
  rect. DS `.o-scrim` sits inside the content area (`App.jsx:114-120`).
- [x] **B3 — Menu/popover shadow: no DS change.** A13 settled it on M3 level 2,
  which the DS already draws (`--elevation-menu`, `.o-menu`); the app moves to
  it (C31).
- [x] **B4 — Light tokens are generated, never hand-pinned** (D:142,
  AR/beta/theme-code.md:8). The DS light block claims some roles are "pinned to
  the build's rendered values"; 13 of 36 differ from what the app renders
  (`ColorScheme.fromSeed` / `SchemeTonalSpot`, `material_color_utilities`
  0.13.0, the version the Flutter SDK pins). Replace these in
  `DS/tokens/colors.css` and drop the "pinned" comment:

  | role | app (generated) | DS |
  |------|-----------------|----|
  | primary / surface-tint | `#2A6A47` | `#2A6040` |
  | on-primary-container | `#0A5131` | `#002110` |
  | secondary-container | `#D1E8D5` | `#CDE5D0` |
  | on-secondary-container | `#374B3E` | `#0C1F14` |
  | on-tertiary-container | `#224C58` | `#001F27` |
  | on-error-container | `#93000A` | `#410002` |
  | on-warning-container | `#594400` | `#251A00` |
  | surface / surface-bright | `#F6FBF4` | `#F5FAF2` |
  | surface-container-low | `#F0F5EE` | `#EEF3EC` |
  | surface-container | `#EAEFE8` | `#E8EDE5` |
  | outline-variant | `#C0C9C0` | `#B9C3B9` |

  The other 23 roles (including warning/on-warning/warning-container) match.
  Note for D:117: the current utilities generate `on*Container` at tone 30, not
  10, so the light `onWarningContainer` is `#594400`, not the "tone 10" D
  describes — update the sentence (and re-verify AA) rather than hand-pin.
  Dark tokens match TH exactly.
- [x] **B5 — Active nav label is `onSecondaryContainer`** (D:1782;
  AR/beta/theme-code.md:50-53 [x]; AT:73-76, 137-140). DS `.o-dest.is-selected`
  uses `onSurface` (`components.css:177`).
- [x] **B6 — Sync glyph spin uses `Easing.standard`** per turn (`5aadb34`,
  D:2028). DS `.o-spin` is linear. Update the DS — or raise it as a decision if
  the per-turn ease reads as a stutter.
- [x] **B7 — Checkbox overlay is `primary`** in every state (D:254;
  W:6218-6233). DS `.o-check` uses `onSurface` when unchecked. Also remove
  `.o-check.is-error` (`components.css:63`): the border never encodes state
  (W:6236 "today overdue checkbox border stays neutral", W:6530; the DS prompt
  says the same).
- [x] **B8 — 12-hour time is a shipped preference** (v1 TODO archive:113
  [x]; AR/beta/cross-cutting.md:39-40 [x]). Readme "Numbers & time: 24-hour
  times" → "the user's time format (24-hour default)".
- [x] **B9 — Sync glance tap target is 48dp** (D:2012; changelog 7.2
  "44 → 48dp"; W:2215, W:3432). DS IconButton/SyncGlance show a 40 target; show
  a 40dp layer inside a 48 target.
- [x] **B10 — Chips follow the app (A1).** Update DS `FilterChip` /
  `ChipRow` prompts and `.o-chip` / `.o-chiprow` to the built look: chip set
  is context-derived (replace "every non-hidden list gets one"); padding 16, gap
  9, row 40; edge fade 56 with a solid stop (`stops [0, 0.35, 1]`) — made
  deliberately legible after TT:322-325, inside D:745's 48-56, W:4461-4463; keep
  the selected-empty dot at 0.4 and the dashed/badge treatment (colours become
  role-based per C2, dark look unchanged).
- [x] **B11 — Filtered-empty "Clear filter" is a tonal action**
  (TT:1677-1679 ✅ "Exactly the v9.9 shape"). DS EmptyState uses a text button.
- [x] **B12 — Lists section label inset: withdrawn, no DS change.** The doc's "14"
  came from an older TT note. The code today uses a 10px inset for both the
  section label (SC:9625) and the unframed row's inner padding (SC:10133), and the
  DS uses 16 for both — so the *alignment rule* (label sits on the row's content
  inset) already holds on both sides; only the number differs. That number is a
  layout value like A11b, not a defect.
- [x] **B13 — Detail drawer width is 46% of the window, clamped 420–640**
  (`f9e99bc`); D's "≈580" (D:1691, TT:1067) describes a typical result, not a
  fixed width. DS `DetailDrawer` / `--detail-drawer-width: 580px`. Keep the
  leading inset so the `close` state layer isn't clipped (TT:967-970).
- [x] **B14 — Read-only Server URL padding 20** aligns its text column with
  the filled fields (`d87df04`, TT:161-164, verified TT:118-119). DS flat
  TextField should state the rule (flat and filled share one text column), not
  a padding number.
- [x] **B15 — Quick-add geometry: the DS is right, the app was off (resolved from
  your Lists screenshot, 2026-10-10; fixed).** Measured against the task rows
  below it: checkbox centre x≈614 but the `+` centre x≈599 (15px left); task
  titles start x≈652 but "Add a task…" started x≈620 (32px left); task hairlines
  end x≈1698 but the quick-add's ended x≈1683 (the `right: 14` inset the call
  sites added), and its hairline curved up at the ends because it was the bottom
  border of a rounded box. The DS geometry (14 pad + 48dp glyph slot + 14 gap →
  text at +76, full width, separate straight divider) lands exactly on the task
  rows' columns, which also matches D:606-608. The older TT:745 "alignment looks
  right" note predates this layout. **App fix:** glyph centred in a 48dp slot,
  text at +76, row height 48 (was 52), separate `Divider` outside the fill,
  `right: 14` removed at the four call sites. Test now asserts the glyph is in
  the checkbox column and the row spans the task row's left and right edges.
- [x] **B16 — Menu header rows** are 36 tall, non-interactive
  `labelSmall`, followed by a divider (TT:339-343, 501-506; W:2274-2291). Add to
  DS Menu/MenuSection.
- [x] **B17 — Iconography list (DS readme):** add `refresh` (Retry, D:2158),
  `link` (Reconnect, D:2159), `add_link` (onboarding CTA, changelog 7.5),
  `alarm`, `wb_sunny`, `bedtime`, `brightness_medium`; state that `sync` is only
  for sync state / Sync now. Flag is filled (D:526) — and fix D:2174, which says
  filled is "active nav and the brand mark only". Pin the due-date glyph from A5.
- [x] **B18 — Model (or mark app-only) app patterns the DS lacks:**
  - quick-set row: tooltip on the trailing cluster, whole row is the press
    target (TT:25-31); failing-band validation outline (TT:13-38)
  - Overdue rows: whole timestamp in `error`, incl. same-day time (TT:45-47)
  - sync popover offline / failed / reconnect states (D:2073-2084)
  - trailing `link` glyph for URL titles; account name in row meta
  - Today column drag/drop (feedback, ghost, drop fill, invalid border) and
    sticky column header
  - time picker, repeat-end and weekday pickers, custom-colour hue slider, AM/PM
  - Privacy policy and App logs dialogs
  - snackbar catalogue ("Due X." + Undo, "Saved.", "<name> enabled/paused/removed.",
    "Logs copied/cleared.", "Sync completed with warnings…")
  - "Select all" in the bulk overflow; account filter chips above the chip row;
    compact View-options sheet; floating Add-account sheet
- [x] **B19 — Fonts section** of the readme follows A10 — done (B22).
- [x] **B22 — Material 3 reference added to the DS (2026-10-10).** `readme.md`:
  new "Material 3 baseline" section (component → M3 map and a deliberate-deviations
  table) and the Type/Fonts wording; `SKILL.md`: M3 is the baseline; all 31
  component prompts that lacked one now end with an `**M3:**` line;
  `tokens/typography.css` + `fonts.css` + `guidelines/type-title.html`:
  `titleMedium`/`titleSmall` use the plain typeface (Roboto 500), Roboto Flex stays
  brand/400 (A10). Follow-up batch: see B27.
- [x] **B25 — DS brand-art and divider changes (2026-10-10, A8/A9/A13).**
  `assets/branding/orlin-wordmark.svg` and `orlin-wordmark-stacked.svg`: text
  outlined from Roboto Flex 800 (no font needed); `readme.md`: "Brand art is
  geometry — render from the files' numbers" replaces "use the files; never
  redraw"; `ui_kits/.../Today.jsx` + `TaskItem.prompt.md`: divider always drawn;
  `tokens/shape.css` + `components.css`: snackbar carries its M3 level-3 shadow.
- [x] **B27 — Design-system batch 1 applied (2026-10-10).** B2, B4–B11, B13, B14,
  B16–B18, B20, B21, B23 (B12 withdrawn; **B15 left open** — it needs a
  measurement of the Lists quick-add row against a task row). Highlights: light
  tokens regenerated from `fromSeed` (11 roles; Flutter 3.47.7 uses the same
  generator and `material_color_utilities` 0.13.0); `--list-red-container` light
  `#FFDAD6`; nav label `onSecondaryContainer`; spin eases per turn; checkbox
  layer `primary` and no error state; chips as built (16 padding, 9 gap, 40 row,
  56 solid-stop fade, 0.4 dot); Clear filter is a tonal button with the filter
  glyph; `MenuSection header` (36dp status rows); sync glance 40dp layer in a 48dp
  target; drawer 46% clamped 420–640 with the scrim over the rail (kit
  `App.jsx`); header title row 40; lists pane 420; `--content-max` 1552; readme
  time-format, icon-concept list and an "app behaviour the kit does not model"
  section. **Generated files:** `_ds_bundle.js` and `_ds_manifest.json` were
  patched by hand to mirror these source edits so the kit stays consistent;
  regenerate them in the design tool when convenient (the sources and CSS are the
  truth).
- [x] **B24 — Wordmark bitmaps retired; store wordmark exported — done
  (2026-10-12).** `orlin-wordmark.png` (1× / 2× / 3×) is deleted from both repos
  and from `pubspec.yaml`; the app paints the wordmark (C32). The only wordmark
  bitmap now is `assets/store/orlin-wordmark-on-dark@2x.png` — on-dark, opaque on
  `#0F1512`, 1200×320 — for listings. No on-light variant (none is needed).
- [x] **B26 — Store asset set — done (2026-10-12).** `assets/store/` in the
  design system, generated by `tools/export-icons.mjs` (Edge headless + a small
  dependency-free PNG writer): `app-store-icon-1024.png` (RGB, no alpha),
  `play-icon-512.png` (32-bit PNG, fully opaque — satisfies both readings of the
  Play spec), `play-feature-graphic-1024x500.png` (RGB; the lockup is centred on
  its visible bounds, not the SVG box), `macos-icon-1024.png` (squircle + margin),
  the full-bleed and macOS SVG masters, and the wordmark on dark. Microsoft Store
  logos are not produced — the Windows route is winget (`docs/WINGET.md`).
  **Before submitting:** re-check each store's current icon / graphic spec and
  upload the files from `assets/store/` (the Play feature graphic is the one
  with real design latitude — look at it).
- [x] **B23 — DS kit/prompt follow-ups from A11b.** `PageHeader` title row
  → 40 (`.o-header__row` min-height; M3 icon-button container) and header→chips 16;
  `Lists.jsx` list pane 380 → 420.
- [x] **B20 — DS `--list-red-container` (light) is `#FED5D2`**; the DS's
  own rule (chroma 16, tone 90, hue 25) and the app give `#FFDAD6` (A1). Every
  other list token (dark and light) already matches the app.
- [x] **B21 — Relabel `--content-max: 1599px`** in `tokens/spacing.css`:
  it is the window width at which the trailing edge freezes, not a content width;
  content max is 1600 − 2×24 = 1552 (A12).

---

## C. App fixes

D and the DS agree and no record says otherwise.

### P1

- [x] **[P1] C1 — One icon family: Material Symbols Outlined — done.** Moved the
  6 `_rounded` refs (`loop` ×4, `filter_alt_off` ×2) and the legacy
  `Icons.brightness_6` → `Symbols.brightness_medium`; first-run screen axes
  300 / opsz 20 → 400 / 24 (AS, 7 sites). **Left alone on purpose:** `weight: 500`
  on the 14px check inside the menu checkbox (SC:16932) — a small-glyph legibility
  choice, not list drift. Tests: 6 lines in `widget_test.dart`; `flutter analyze`
  clean and the full suite passes (203).
- [x] **C2 — Hard-coded dark-theme colours break light mode.** Replace with
  roles: selected count `0xFFD4E8D8` (SC:10172, 10307 → `onSecondaryContainer`);
  selected-empty chip dash `#5A655C` (SC:17981 → `outline`), count badge
  `#222824` / `#8A938A` (SC:18101-18120); priority selected fill `#14311F`
  (SC:6314); no-selection pane `#3E4A40` / `#8A938A` (SC:17909-17947).
  Tests: W:5094, 5111, 5116, 7015, 7221.
- [x] **C3 — Clear logs has no confirm** (SC:12589). D:1290-1296 requires
  the destructive confirm. Tests: —.
- [x] **C4 — Delete task dialog** (SC:2641-2660): body "Delete "…"? This will
  sync to CalDAV." leaks implementation (D:2250) → "This can't be undone."
  (D:2242, D:1951); use the centred destructive composition (D:1307-1313), as
  Remove account already does. Tests: —.
- [x] **C5 — Snackbars.** Plain `SnackBar(content: …)` calls (SC:551, 1474,
  2389, 12586, 12596, 13509, …) render full-width because the theme sets no
  width/margin (TH:318-327); D:2123-2129 says never edge-to-edge. The home helper
  (SC:2973-2996) starts at x=16 — over the 80px rail (TT:700-702 says it must
  clear the rail). Move the 480 cap and the rail-clearing inset from
  `_showSettingsSavedSnackBar` (SC:11401) into one shared helper/theme. "Synced."
  (SC:2924-2941) gets the close button (D:2134; A11).
  Tests: W:9352 pins `left == 16`.
- [x] **C6 — Text-field resting indicator** is `outline` (TH:112); D:1521
  says `onSurfaceVariant` — verified against the M3 filled-text-field tokens
  (indicator `onSurfaceVariant`, focus `primary`, error `error`). Tests: AT:191-193, AS test:102, W:9586, 9973,
  10033 (older AR/beta reviews said `outline`; superseded by D).
- [x] **C7 — Pickers and New task use a bottom sheet on compact — done
  (2026-10-12).** Every picker (Schedule, Reminder, Repeat, Priority, List) and
  the New / Edit task dialog is launched through `_showPickerSurface`: a
  `Dialog` on medium and wider, a modal bottom sheet below 600dp. The six
  widgets render through `_PickerSurface`, which draws the standard dialog, or —
  inside the sheet scope — a `surfaceContainerLow` XL-radius sheet with the drag
  handle that lifts above the keyboard and scrolls when the content is taller
  than the screen. The Schedule picker stacks calendar over time controls on
  compact (the side-by-side row was cramped at <600). Bulk Schedule / Move /
  Priority use the same path (13 launch sites).
  - **Known limitation:** a very tall picker (Repeat with its details open)
    scrolls as a whole in the sheet, so its Cancel / Save row is below the fold
    until scrolled to; a pinned footer would need each dialog split into body and
    actions.
  - Tests: the compact task-detail test asserts the Reminder picker is a
    `picker-sheet` with a drag handle and no `Dialog` (and waits for the sheet
    reveal with `pumpAndSettle`; `pump(500ms)` doesn't advance a sheet's first
    frame).
- [x] **C8 — FAB.** Stays visible during bulk selection (SC:3152, 14220);
  D:943 hides it. Tooltip is "Add" (SC:3154, 14221); D:1741 says "Add task".
  Tests: W:8372, 9565 tap `find.byTooltip('Add')`.
- [x] **C9 — Completed checkbox border** stays `onSurfaceVariant`
  (SC:15138-15141) around a `primary` fill; D:386/833 → `primary`. Tests: — (W:6508
  checks only the fill).
- [x] **C10 — Recurrence glyph on date-only due dates — done.** `_addDueMetadata`
  returned before `addRecurrenceIcon`, so a repeating task with a date-only due
  date showed no `loop`. It now sits before the date. (The earlier note that the
  glyph is "misplaced between date and time" for relative dates was wrong: D says
  it sits *before the time*, which "Tomorrow · ↻ 10:00" satisfies, and W:5790+
  pins that.) Test: a date-only repeating task added to the markers test.
- [x] **C11 — Header icon targets: 48dp on touch platforms — done
  (2026-10-12).** `_headerTrailingIconButtonStyle(context)` now passes the
  theme's `materialTapTargetSize` through (Flutter's M3 default: `padded` on
  Android / iOS, `shrinkWrap` on desktop) instead of forcing `shrinkWrap`; the
  layer stays 40dp inside the 48dp target.
  - `_PageHeader` absorbs the extra 4dp so nothing visible moves: on touch it
    lifts the header row 4dp (and drops the title block / leading by 4) so the
    48dp target centres on the same line, and nudges the trailing group 4dp so
    the glyph stays on the content margin (the target overhangs it, as D says).
    Today's view-options box and both active-dots follow (`48` box, dot +4).
  - **Not applied to** the task-detail drawer header, which overlays its own
    fixed 40dp action box (`overlayTrailingActions`).
  - **Honest limit:** the 4dp overhang past the content margin is outside the
    parent's bounds, so that strip isn't hit-testable (≈44dp wide in practice;
    48 tall). Full 48 needs the pane margins to give the group room — left as is.
  - Tests: the suite runs as Android, so the geometry assertions that compared a
    button *box* to the margin / divider now go through `_headerTargetOverhang()`
    (4 on touch, 0 on desktop); a new test pumps the Lists header with
    `padded` and `shrinkWrap` and asserts 48 / 40 boxes and glyph alignment in
    both.
- [x] **C12 — Tooltip width cap truncates status.** `_plainTooltipWidthFor`
  (SC:13889-13891) caps at 220 with an ellipsis, so "Sync failed. Check your
  server connection." is cut; D:2053 requires a single-line tooltip. Remove the
  cap. Tests: —.

### P2

- [x] **C13 — Glyph misuse — done (2026-10-11).** One test pin changed (below).
  - Onboarding CTA `cloud` → `add_link`; Reconnect `sync` → `link` (done with
    C21); Periodic refresh `autorenew` → `sync`; paused `cloud_off` →
    `pause_circle` (`cloud_off` stays for offline); quick-set and Schedule-dialog
    `light_mode`/`dark_mode` → `wb_sunny`/`bedtime` (the Theme segments keep
    `light_mode`/`dark_mode`); Default reminder `schedule` → `alarm`; Task reminders
    `notifications` / test notification `notifications_active` (were swapped);
    "Retry sync" button `sync` → `refresh` (the spinning `sync` glyph means
    "syncing"); due date `calendar_today` → `event` (A5).
  - First run: the glyph-drawn checkbox in the preview task card is now a real,
    non-interactive `Checkbox`; "Connection verified" uses `cloud_done`; the
    reminders row uses `notifications`.
  - The two filled 48dp tiles behind the first-run step glyphs are gone: no
    exceptions to the card-header rule (decided 2026-10-11). Both steps use a
    bare `primary` glyph in a 32dp box on the 16dp title gap, anchored to the
    top like the Settings headers (`_StepGlyph`). This supersedes the earlier
    "tile is correct" note in `beta/first-run-account-setup.md:42-44`; the
    filled `cloud_done` tile for the connected state is an entity row, so it
    stays. Test `uses neutral section icon tiles` → `uses bare role-tinted
    step glyphs`.
  - Kept `sync` where it means *sync*: the onboarding "Two-way sync" feature,
    the add-account progress glyph, the first-run refresh step, and the per-task
    "waiting to sync" whisper.
- [x] **C14 — Copy — done (2026-10-11).**
  - `...` → `…` in every user-facing string (Verifying connection…, Connecting…,
    Checking…, Syncing…).
  - Implementation leaks removed: "cached" / "local cache" / "queued" in error and
    status copy (SC, `startup_screen.dart`, `sqlite_task_repository.dart`,
    `task_sync_service.dart`); "Pushed N change(s), refreshed M task(s)." →
    "N changes sent, M tasks refreshed."; "CalDAV" dropped from Settings and the
    privacy dialog (it stays on the connect screens and Accounts, where it names
    the protocol the user is choosing); the notification platform copy no longer
    says "registered… Your OS".
  - "Unexpected sync error." → "Sync failed unexpectedly. Try again in a moment."
  - "No overdue tasks." → "Nothing overdue."; Today empty → "No tasks. Add one
    when you're ready."; mute copy → the DS wording; About already says
    "by Sindorin".
  - Quick add inside a single list now reads "Add to <list name>…" (new
    assertion in the quick-add test); smart lists keep "Add a task…".
  - Offline status → "Offline · N changes queued" (plain "Offline" at zero).
  - Brand casing: notification title / Windows app name / toast alt text and
    `MaterialApp.title` are "orlin tasks".
  - Notification-gateway user messages are OS-neutral (log lines keep "Windows").
  - First run now matches Add account: Server URL → Email or username →
    Password (with the app-specific-password helper) → Display name (optional,
    still prefilled "Default"); the refresh step is titled "Periodic refresh".
  - Tests updated: W:198 (Email or username), W:1708 + the notification copy
    block, the two Today-empty assertions, the first-run name/username finders
    and the "Periodic refresh" absence check in `account_setup_screen_test.dart`.
- [x] **C15 — Today chips: dropped.** Chips stay as built (A1); the DS follows
  the app (B10). Only the hard-coded light-mode colours remain (C2).
- [x] **C16 — Task row — done.** Detail-selected radius 16 (a stale value from
  `52bb1d4`) → 12 in every state (D:367). Rows wider than ~400px now cross-fade the
  flat state layer instead of rippling: a small `_TaskRowInkWell` (LayoutBuilder +
  `NoSplash` + `_stateLayer`), the same pattern the settings rows already use.
  Test: W:2869 now expects `OrlinRadii.md`.
- [ ] **[P2] C17 — Section header / completed disclosure (mostly done).**
  **Done:** `labelSmall` tracking is the token's +0.5 (the four 0.4 overrides are
  gone; test pins updated); the COMPLETED disclosure label sits on the same 14dp
  inset as the section headers (it was 12, so 2px off the "ACTIVE" label); a list
  with 0 active and ≥1 completed shows `ACTIVE · 0` + "No active tasks in this
  list." (new test). **Left:** header top padding 8 and the 18 group gap vs the
  DS's 16 — the Today columns pin a 32dp column header (W:3071), so changing the
  padding means reworking that height; Today looked right in the 2026-10-11
  screenshot, so I'd leave it.

- [x] **C18 — Empty states — done (2026-10-11).** All three now share the
  hero: 32dp outlined glyph, 12dp gap, one `bodyLarge` `onSurfaceVariant` line.
  - Filtered empty: glyph 40 → 32, text `onSurface` → `onSurfaceVariant`, gaps
    18/22 → 12; the tonal "Clear filter" action stays.
  - Empty list: glyph/gap 14 → 12 (it was already 32 / `onSurfaceVariant`).
  - Detail pane (`_EmptyDetailPane`): 48dp `outlineVariant` glyph + `titleLarge`
    + `outline` message → 32dp `onSurfaceVariant` glyph + one line, centred in
    the pane (was biased up). The copy is D's single line, "Nothing selected ·
    Choose a task from the list…" / "Select a list · Choose a list to see its
    tasks."
  - Note: the "Nothing selected" default isn't reachable today — Today and list
    task views use the closed drawer for "no selection", so only "Select a list"
    renders. The design system's `EmptyState` uses `checklist` for "empty"; the
    app (and D, which is silent) use `task_alt` — align the DS component when
    next regenerating the bundle.
  - Tests: W:5099 (filtered-empty glyph 32, text colour); the `Nothing selected`
    / `Select a list` absence checks became `textContaining` so they still bite
    now the copy is one string.
- [x] **C19 — Detail tiles — done (2026-10-11).** Now the DS `DetailTile`:
  `surfaceContainer` surface, 12dp radius, **padding 16/18 and a 14dp gap**
  (14/16 while focused, so the 2dp focus border doesn't move the content), a
  24dp `primary` glyph, `bodySmall` label and a **single-line `titleSmall`
  value** (an empty value falls back to `bodyMedium` `onSurfaceVariant`).
  - The **List tile leads with the list's own 32dp colour tile** (`list_alt`,
    container/accent from `tileColorsForStoredColor` — the same pair the list
    picker and Lists screen draw). `_TaskDetailPane` is now a
    `ConsumerStatefulWidget` so it can read the mute-to-theme preference.
  - The **priority tile** is a 32dp filled tile on the picker's container
    mapping, glyph 18dp (was 20), outlined flag for "none".
  - The grid is **one column below 600dp** and two columns otherwise; gaps are
    12 (were 16), matching the DS kit.
  - Empty values read "None" / "Does not repeat", notes "Add notes" (A6).
  - Tests: the compact detail test now asserts the single column, the List
    tile's 32dp colour tile, and the `titleSmall` / `bodyMedium` value styles.
- [x] **C20 — Priority picker rows — done (2026-10-11).** The row is a neutral
  `surfaceContainer` box with **no border at rest and a 2px `primary` border
  when selected** — the old `primaryContainer`-tinted fill and 1px outline are
  gone (`_pickerSelectedBackground` deleted), so selecting High is a green
  selection, never a red or tinted row. Metrics follow the DS `OptionRow boxed`
  `PriorityTile`: padding 12, gap 12, 40dp tile, 20dp flag (were 14 / 16 / 48 /
  22); title `onSurface` and subtitle `onSurfaceVariant` in every state. The
  row stays well over v9.16's 48dp minimum and the radio sits ≥12dp inside the
  row edge. Tests: W:9004-9120 (background, 2px selected border, unselected
  `BorderSide.none`, 40dp tile, 20dp flag).
  **Not changed:** the *list* picker rows (`_TaskListOption`) are still boxed
  cards with a `primaryContainer` selected fill; the DS draws list-picker rows as
  plain (unboxed) option rows, so that is a separate mismatch — folded into C25
  (Dialogs).
- [x] **C21 — Settings — done (2026-10-12; first pass checked against the
  2026-10-11 Accounts screenshot).** **First pass:** card radius 16 → 12 (panel and account header);
  Periodic refresh / Theme / Date and time / Mute supporting text is `bodySmall`
  with a 4dp gap and a 16dp icon gap (also the Task reminders tile, so the
  notification titles still align); dependent-control dim 0.45 → 0.38; account name
  `titleLarge` (it was a smaller title than "Periodic refresh" on the same page)
  and account / About / empty-state tiles 52 → 48; Hidden lists title
  `titleSmall` and dot 12 → 9; "View logs" is a tonal button without the count;
  Remove account and Reconnect share one right-aligned row with Reconnect last
  (and Reconnect uses `link`, part of C13). **Second pass (2026-10-12):**
  - **Spacing is the DS's two numbers.** Cards stack at **16** (was 22 / 18) and
    a card's header → body and body-group gaps are **20** (were 18 / 22 / 24):
    Accounts, Tasks (Default list, Quick-set times), Notifications, Appearance
    (Theme, Date & time) and About / Legal. No layout test moved.
  - **A disabled card dims its controls, not its header.** `_DependentSettingsPanel`
    now takes `heading` + `child`; the header block stays at full opacity and
    only the controls fade to 0.38 (Default reminder time, Permission and
    platform behaviour). The platform card's heading → button gap went 12 → 20.
  - "CalDAV" now appears in Settings only where the user is adding or managing a
    server (Accounts, Add account) — the C14 sweep removed the rest.
  - Tests: the notification-settings test asserts the controls' opacity (0.38 /
    1) and that the headers have no `AnimatedOpacity` ancestor.
- [x] **C22 — Nav list rows — done (2026-10-12).** The Lists screen's smart-list
  and collection rows now follow the same navigation-drawer-item rule the
  Settings sub-nav already did (D §navigation list rows): **selected = FILL 1
  glyph and an `onSecondaryContainer` label**; unselected = outlined glyph and an
  `onSurface` label. Previously `fill: 0` and the label colour were identical
  in both states (both ternary branches returned `onSurface`).
  - Smart rows: neutral glyph `onSecondaryContainer` when selected.
    **Overdue keeps its `error` glyph colour when selected** (the filled
    `error` glyph is still the row's only overdue cue — a recorded app decision,
    not undone).
  - Collection rows: the 32dp colour tile's glyph fills when selected
    (`_CollectionIconTile.fill`); the tile colours themselves don't change.
  - The 14 inset grid (B16) is untouched. **Glyph sizes left as built** (smart
    rows 24, glyph inside the 32dp colour tile 18, Settings sub-nav 20); the DS
    `NavRow` draws 24 throughout — noted, not changed.
  - Tests: the few-list smart-row test asserts FILL 1, the `error` /
    `onSecondaryContainer` glyph colours and the selected label colour.
- [x] **C23 — Selection bar — done (2026-10-12).**
  - The close glyph is `onSurface` (it inherited the icon-button default).
  - The overflow is no longer a Material `PopupMenuButton`: it is the shared
    `_AppMenu` (`_BulkSelectionMoreMenu`, a `MenuAnchor` like the list and task
    overflows) — same surface, shape, item rows and state layers, anchored
    below the trigger and aligned to the header's trailing glyph inset
    (`kHeaderTrailingGlyphOpticalInset`; the old hard-coded 17px translate is
    gone).
  - **Mark complete / Mark incomplete:** the item reads "Mark incomplete"
    (`remove_done`) when everything selected is already completed, otherwise
    "Mark complete" (`task_alt`); a new `_bulkIncompleteTasks` mirrors
    `_bulkCompleteTasks`, wired through `_BulkSelectionScope.onMarkIncomplete`.
    "Select all" uses `select_all`. Mark complete stays in the overflow (D:
    settled).
  - Tests: the bulk-select test asserts the `onSurface` close glyph, no
    `PopupMenuButton`, the menu's two items (and no "Mark incomplete" while the
    selection is open), and that Mark complete from the menu completes the task
    and ends selection. The existing trailing-glyph alignment check still holds.
  - Not covered by a test: the "Mark incomplete" path (needs completed rows shown
    in selection mode); it is the mirror of the covered completion path.
- [x] **C24 — Menus — done (2026-10-12).**
  - Every menu row label is `labelLarge` (14 · 500, the M3 menu-item type); it
    was `bodyLarge`. `_AppMenuRow` and `_AppMenuActionItem` gained `enabled`
    (label and glyph at 38% `onSurface`, no tap, semantics disabled) so the
    shared rows can express a disabled action.
  - **The sync popover is the shared `_AppMenu` shell now** (it was a forked
    surface: radius 12, 14dp insets, 44dp rows, 18dp glyphs, `bodyMedium`
    labels). Radius 12 → 4, rows 44 → 48 on the 12 / 24dp-slot / 14 / label
    axes, 20dp glyphs, `labelLarge` labels, the standard 12dp divider. The
    status header stays a 36dp non-interactive `labelSmall` row (B17) and its
    glyph sits on the same leading slot as the rows (20dp, was 16). Anchoring
    (rail glance opens right, 16dp window-edge margin, compact below) is
    unchanged — only the surface moved. `_SyncPopoverRow` and the four
    `_menu*` metric constants it used are deleted.
  - D's shared-menu paragraph now states the `labelLarge` row label and that the
    sync popover is the same shell (both spec copies).
  - Tests: the sync-popover test asserts the shell's surface colour, elevation 3,
    radius 4, 48dp rows and a 14 / w500 label; the popover row key is the
    generated `app-menu-row-sync-now`. The compact placement test (8dp gap,
    right-aligned, 16dp edge) is unchanged and passes.
- [x] **C25 — Dialogs — done (2026-10-12).**
  - **Pickers (Schedule, Time, Repeat, Priority, List):** no trailing close X
    (`_PickerHeader.showClose` is gone — Cancel is the dismiss), no footer
    divider (it belongs to scrolling content; these fit), **padding 24 on every
    side** (was 32/28), header → body 16 (was 22–24), body → actions 24, Cancel
    and Save 8 apart (was 12–14).
  - **New task / Edit task:** leading `add_task` (`edit` when editing) glyph in
    `primary`, no close X, padding 24, **Save disabled until the title is
    non-empty** (the validator still guards Enter).
  - **Option rows:** the list picker rows are now plain `_DialogOptionRow`s —
    radio, the list's 32dp colour tile, then the name — with the shape-matched
    state layer; no box, no border, no `primaryContainer` fill (`_TaskListOption`
    rewritten, the 10dp gaps between cards removed). The priority rows keep
    the boxed variant but the selection control now **leads** in a 40dp target
    inside a 12dp inset, then the 40dp tile, then the label (it trailed).
  - D's §pickers states all of this (both spec copies).
  - Tests: the priority test asserts no divider and no Close (the old
    `priorityDivider` colour pin is gone); the New task test asserts the
    `add_task` glyph, no Close, Save disabled → enabled after a title; the list
    picker is asserted to have no Close/Divider and to use the shared option-row
    state layer. W:8893 (repeat has no Close) was already in place.
- [x] **C26 — Motion and sheets — done (2026-10-12).**
  - **Drawer:** 300ms (`OrlinMotion.screen`) with `OrlinMotion.screenCurve`
    (`emphasizedDecelerate`) — it was `Durations.medium2` + `Easing.standard`.
    The scrim fades on the same curve.
  - **Sheets:** all three modal bottom sheets (Today view options, Edit list,
    Add account) pass `OrlinMotion.sheetAnimation` (250ms
    `emphasizedDecelerate`), so `OrlinMotion.sheet` / `sheetCurve` are no longer
    dead.
  - **Drag handle:** a shared `_SheetDragHandle` (32 × 4 pill, 40%
    `onSurfaceVariant`, 16 above / 8 below, decorative) leads each sheet. The
    sheets are custom containers, so it is inserted into their own columns rather
    than via `showDragHandle` (which would float above a transparent sheet).
  - **No literals:** new `OrlinMotion.spin` (1.2s sync turn) and
    `OrlinMotion.snackbar` (4s) replace the inline durations; the menu checkbox
    (was 120ms, the P3 "120 → 150") and the dependent-card fade (150) use
    `complete`, the 200ms literal uses `state`.
  - **Not found:** the "100ms press fade" the earlier note listed has no literal
    left in the code (the state layers are already theme-driven), so no token was
    added.
  - Tests: a new motion-token test in `app_theme_test.dart`; a compact test
    asserts the handle on the view-options and Edit-list sheets.
- [x] **C27 — Segmented button** unselected label `onSurfaceVariant`
  (TH:208) → `onSurface` (M3 token
  `outlined-segmented-button.unselected.label-text.color`; D silent). Tests: —.
- [x] **C28 — Detail drawer look (A7) — done.** `surfaceContainerLow`, 16dp
  radius on the leading edge, no left hairline, elevation 3 → 0. The 40dp leading
  inset and the 46% / 420–640 width are unchanged. The keyed `DecoratedBox` became
  a `KeyedSubtree`; the test now asserts colour, elevation and shape on the
  surface `Material` instead of the hairline.
- [x] **C29 — Title typeface (A10).** `titleMedium` / `titleSmall` →
  `_roboto(..., FontWeight.w500, ...)` (TH:93-94) so they use the bundled
  `OrlinRoboto` Medium; `displayX`, `headlineX` and `titleLarge` stay Roboto Flex
  400 (their `FontVariation` can go). Update D:156-161 to the brand/plain
  wording. Tests: check `app_theme_test.dart` text-theme assertions.
- [x] **C30 — Layout numbers (A11b) — done (2026-10-12); legibility rule reverted
  2026-10-16.** Today column gutter 10 → **12** (`kTodayColumnGutter`, both sides
  of each divider); header → chips 18 → **16** in both Today layouts; the title
  row stays 40. The first pass also made the 320dp rule count the gutters
  (content ≥ 320), which raised the window width needed for side-by-side columns
  (5 groups: 1732 → 1852; 3 groups: 1090 → 1162). That tightened a threshold you
  had already accepted, so it is **reverted: 320 is the column *cell*, gutters
  included**, exactly as before — the same window shows the same layout. D's
  Today text says so. Tests: the breakpoint test steps 1089 → 1090 again and
  expects a 320dp cell; the drag test's second drag now uses a **mouse** pointer.
- [x] **C31 — Elevation: M3 levels, no overrides (A13).** Menus: drop
  `elevation: 0` (SC:16570, 16610) so `MenuAnchor`/popup menus take M3's level 2
  with the scheme shadow colour; the sync popover (SC:14032-14033) gets level 2 —
  or becomes an AppMenu (C24). FAB: remove the `elevation: 3` override (TH:166) →
  M3's level 3. Leave dialogs, bottom sheets and the side sheet on Flutter's M3
  defaults. Amend D:219 / D:2066. Tests: W:9210 (`moreActionsMenu.elevation, 0`),
  W:2281 (`boxShadow, isNull`).
- [x] **C32 — Brand art from the files' numbers (A9) — done (2026-10-12).**
  - **One brand library:** `lib/app/brand/orlin_brand.dart` holds the geometry
    (`OrlinBrand`: 328 / 18, 224 / 102, 1024, rx 238; the wordmark's 600 × 160
    box and ring), `OrlinMarkPainter`, `OrlinWordmarkPainter`, and the `OrlinMark`
    / `OrlinWordmark` widgets. The ~90 lines of mark painter left
    `startup_content.dart`.
  - **Tile radius is `size × 238 / 1024`** (10.2 at 44px; it was a fixed 12) —
    and a test draws the tile at 440px and checks the corner pixels.
  - **About identity tile** and the licence page icon paint the mark on
    `surfaceContainerLow` with `secondaryContainer` / `primary` rings (DS tile);
    no more `#9FD3AD` PNG that vanished on the light `primaryContainer`.
  - **Wordmark** is ring + the outlined "orlin" as a `Path` parsed once from the
    SVG's M / L / Q / Z data (`orlin_wordmark_path.dart`, generated). No decode,
    no font, no `srcIn` — so the **two-tone ring is preserved in dark mode** (the
    bitmap was flattened to one colour) and the letters are `onSurface` in both
    themes. The parser throws on any other command so a re-export can't render
    wrong silently.
  - **Splash** (Windows warm-up, `main.dart`) paints the same wordmark with the
    fixed dark palette: the mark PNG + Roboto Flex **400** text is gone, so the
    first thing a user sees is the 800-weight outlined brand.
  - **Parity test** (`test/app/brand/orlin_brand_test.dart`) reads
    `assets/branding/orlin-{mark,icon,wordmark}.svg` (copies of the DS masters,
    deliberately not bundled) and asserts every constant and that the embedded path
    equals the SVG's `d`.
  - **Assets:** `orlin-wordmark.png` and `orlin-mark.png` (1× / 2× / 3×) deleted
    and unlisted in `pubspec.yaml`; `orlin-icon.png` stays for the Windows toast.
  - Tests updated: onboarding wordmark (painted, no `Image`; dark-mode ring
    roles), retired-asset checks, `bootstrap_guard_test` ("no bitmap, no
    font-dependent text" for onboarding and the splash).
  - **Windows run (2026-10-12):** the splash renders, but the lockup sat left of
    the progress bar's centre — the 600-wide box has empty space right of the
    letters. `OrlinWordmarkPainter.centerContent` now centres the visible bounds
    (ring edge to last letter; a test counts the margins) and the splash uses it
    at 300 wide. The first-frame behaviour is still worth a second look.
- [x] **C33 — Keep the SDK and dependencies current (done 2026-10-10).** The
  committed `pubspec.lock` was resolved on Flutter 3.47 (`meta ^1.18.3`,
  `vector_math ^2.4.0`), but this machine had 3.44.4, whose SDK pins silently
  downgraded 11 packages on every `pub get`. `pubspec.yaml` now requires
  `sdk: ^3.13.0` / `flutter: ">=3.47.0"` (Flutter 3.47.0 ships Dart 3.13.0; latest
  stable is 3.47.7), so an older SDK stops with a clear message. Both dev scripts
  gained an opt-in `--upgrade` / `-Upgrade` that runs `flutter upgrade` and
  `flutter pub upgrade --major-versions` in place of `pub get`; README, BUILD.md
  and AGENTS.md describe it; two tests pin it. **Needs doing once:** run a script
  with `--upgrade` on this machine, review the `pubspec.yaml` / `pubspec.lock`
  diff and commit it.

- [x] **C34 — Store-readiness of the platform icons — done (2026-10-12).**
  Generated by `orlin-design-system/tools/export-icons.mjs` and written into this
  repo: **iOS** — all 15 icons re-rendered full-bleed on `#171D19` and saved
  **RGB** (colour type 2; no alpha channel — verified over the whole set).
  **macOS** — all seven sizes are now the 824 squircle with the 100px margin and
  a soft shadow (transparent corners). **Android** — an adaptive icon:
  `mipmap-anydpi-v26/ic_launcher.xml` with a vector foreground (rings inside the
  66dp safe zone), a `#171D19` background colour and a monochrome layer for
  themed icons; the five legacy PNG densities are re-rendered rounded tiles.
  Windows `app_icon.ico` and the web icons are unchanged. **Still to check on a
  device:** the adaptive icon under the OS mask shapes, and the macOS icon next to
  other Dock icons (the squircle is an `rx` rounded rect, not Apple's exact
  continuous curve).
- [x] **C35 — App batch 2 applied (2026-10-10); 206 tests pass on Flutter 3.47.7.**
  C2, C3, C4, C5, C6, C8, C9, C10, C12, C27, C29, C31 (C11 deferred, above).
  What a person will see:
  - **Colours:** no literal dark-theme hexes left in chips, counts, picker, empty
    pane or sidebar; dark mode shifts by a few levels where a role is not an exact
    match — dashed empty chip `#5A655C` → `outline` @62%, count badge `#222824` →
    `surfaceContainerHigh`, picker selected fill `#14311F` → `primaryContainer`
    @32% over `surfaceContainerLow`, sidebar divider `#1F2621` →
    `outlineVariant` (slightly more visible), detail `more_vert` `#DFE4DC` →
    `onSurface`.
  - **Type and fields:** `titleMedium` / `titleSmall` are Roboto 500; text-field
    underline is `onSurfaceVariant`; unselected segmented labels are `onSurface`.
  - **Dialogs:** Delete task and Clear logs use one shared centred destructive
    confirm (`_showDestructiveConfirm`): hero `delete`, "Delete task?" / "Clear
    logs?", consequence line, Cancel + filled `error` that restates the verb.
    Delete no longer says "sync to CalDAV".
  - **Snackbars:** one shared placement (`_snackBarMargin` / `_showPlainSnackBar`,
    22 call sites): clear of the rail at Expanded+, 16 from edges, ≤ 480 wide;
    "Synced." has its close button.
  - **FAB:** tooltip "Add task"; hidden while selecting (the rail keeps its slot);
    M3 level-3 elevation (the 3dp override is gone).
  - **Menus and the sync popover** carry M3 level-2 elevation (3dp).
  - **Tooltips** measure their text and are never ellipsised.
  - **Rows:** the completed checkbox ring is `primary`; repeating date-only tasks
    show their `loop`.
  Tests added/updated: Clear logs cancel + confirm, FAB hides/returns, popover
  and menu elevation, date-only recurrence, snackbar clears the rail, title
  typeface roles, field indicator.

- [x] **C37 — Task-detail drawer is a standard (coplanar) side sheet — done
  (2026-10-15; found in use, option 3 of the review).** A checkbox in the list
  beside the open drawer did nothing: the drawer was a *hybrid* — the content
  re-fitted beside it (coplanar) but sat under a modal scrim, so the click only
  dismissed the sheet. M3 keeps the two forms separate (standard: no scrim,
  content interactive; modal: scrim, small windows), so at Expanded+:
  - the drawer's `ModalBarrier` and the **rail scrim** are gone, along with the
    `ExcludeFocus` on the rail / list, `BlockSemantics` and the focus-scope trap;
    `_HomeScaffold` lost `isTaskDetailOpen` / `onTaskDetailDismiss`;
  - the list, chips, row checkboxes, header menus and the rail are all live with
    the sheet open: a row checkbox completes that task and the sheet stays; another
    row swaps the sheet's task; a rail destination navigates and clears the
    selection;
  - dismissal is the `close` control or **Esc**; opening the sheet moves focus
    into it (a plain focus node, not a scope — Tab still travels the whole
    window); a click on blank list space does **not** dismiss it;
  - compact / medium are unchanged (full-screen route);
  - D v9.21 (both spec copies) rewrites "the drawer is modal" and supersedes the
    "scrim covers the rail" decision (B2 / TT §1); the DS `DetailDrawer` defaults
    to `scrim={false}` and `role="complementary"`, and the kit no longer draws a
    scrim over the rail.
  - Tests: the wide-shell and Lists tests assert no barrier / scrim, row swap,
    Esc, close button, blank-space click, and that focus starts in the sheet and
    Tab can leave it (the old test asserted 12 Tabs stayed inside); a new test
    completes another row's checkbox with the sheet open and navigates via the
    rail.
  - Also: `dart format` was applied to `startup_content.dart`, so the diff
    carries ~400 lines of formatter-only changes.
  - **Audit of other modal overlays (2026-10-16):** nothing else changes. Pickers,
    Add account, Edit list and the destructive confirms are dialogs / bottom sheets
    (modal by M3's definition); the sync popover is a transient menu with
    light-dismiss whose backdrop is translucent (an outside click still reaches
    the control beneath, like `MenuAnchor`); the compact / medium detail is a
    full-screen route; the Lists and Settings two-pane layouts are panes, not
    overlays.
  - **Drawer spacing (2026-10-16, measured at 1280 × 900):** the content inset was
    **40 leading / 24 trailing / 40 bottom**, the header reserved a 24dp
    supporting row plus 6dp (54dp of air between title and tiles against 12
    between tiles), the notes card was on a 20dp inset against the tiles' 18, and
    28dp sat before the notes. Now **24 / 24 / 24**, no reserved supporting row
    (`_PageHeader.supportingRowHeight`, 0 for detail), 12 between tiles, **16**
    before the notes, notes on the tiles' **18**. Test: the non-modal test asserts
    every one of those gaps. Applies to the compact full-screen detail too.

- [x] **C38 — Today: "Later" until the morning cut-off — done (2026-10-16).**
  With Overdue, Morning, Afternoon, Evening and Anytime all populated, Today needs
  five 320dp columns (≈1732px) and otherwise falls back to the stacked list.
  `TodayGroup.later` merges Afternoon + Evening **before 12:00**; from 12:00 it
  splits back (`todayMorningCutoffHour` / `todayEveningStartHour` in
  `today_grouping.dart`; the split follows the clock via the existing minute
  tick). At most **four** columns result (≈1411px). The stacked list uses the same
  groups, so both layouts agree. A drop into Later takes the **Afternoon**
  quick-set time; Later is a valid drop target. Tests: the grouping unit tests
  cover both sides of the cut-off (11:59 → Later, 12:00 → Afternoon / Evening),
  the Today widget tests branch on the clock (`Later` before noon, `Evening`
  after), and the drag test uses Later as the target between 11:00 and 12:00.
  D's §today grouping / §today layout / drag rules (both copies) describe it.
  **Not done:** the design-system kit's static Today mock still shows
  Morning / Afternoon / Evening.

- [x] **C39 — Drag feedback, "hang" on drop / bulk update, checkbox layer — done
  (2026-10-16; from use).**
  - **Hairline travelled with the drag:** the feedback was a full `_TaskRow`,
    divider included. `_TaskRow.showDivider` is off for the feedback.
  - **"Hang":** not the database (3,000 tasks: load 32ms, a 33-row update ~29ms)
    but the work waiting on the **network**. `_toggleTaskCompletion` awaited a
    CalDAV push before returning, and bulk Mark complete ran the tasks **one
    after another** (~0.5s of animation plus a round trip each) before clearing
    the selection. Now the push runs in the background (`_pushPendingChanges`,
    which coalesces concurrent calls) and the rows animate **together**; bulk
    Schedule / Move / Priority push in the background too. A drop used **two**
    writes (every row of the target column, then the moved task) with a
    preferences write and extra rebuilds between; it is now **one** batch — the
    moved task plus only the siblings whose order changed — one reload, push in
    the background. Same for undo (`_bulkIncompleteTasks`).
  - **Checkbox state layer:** was a 48dp disc; M3's is a **40dp circle inside the
    48dp target**. `InkResponse(radius: 20)` keeps the 48dp hit area. D's two
    contradictory lines (40 vs 48) now agree on 40 (both spec copies).
  - **Not changed (your call):** the hairline under a hovered / selected row. It
    follows the recorded A8 rule — drawn at every row boundary, spanning the
    fill's width — so at the rounded bottom corners of the fill the straight line
    shows past the curve. If it reads as a wart, the options are an inset hairline
    or ending the fill's radius at the line; both reopen A8.
  - Tests: no second divider while dragging; checkbox ink radius 20 / circle /
    48dp surface; a new test marks three tasks complete against a server that
    never answers — the selection clears and nothing waits.
  - **Not profiled on your machine.** If a drop still hitches in a debug build,
    run `flutter run --profile` and send the DevTools timeline: debug mode makes
    the Today view (≈60 rows rebuilt per reload) much slower than release.

- [x] **C40 — Dropping on a column that cannot take it — done (2026-10-16).**
  Overdue (derived), Anytime (untimed) and Completed (a checkbox action) reject a
  dragged row. The only signal was a red outline, which says "no" but not why.
  The hovered column now also shows the **not-allowed cursor** and a **reason**
  over the top of its list — an overlay, so nothing shifts under the drag. First
  built as an `errorContainer` pill with an icon; in dark that rendered as a loud
  red banner unlike the app's other transient messages, so it uses the **snackbar
  recipe** (`inverseSurface` / `inverseOnSurface` `bodyMedium`, extra-small radius,
  level-3 elevation, no icon), read from the theme's `snackBarTheme` so the two
  cannot drift. The outline, the snap-back and "nothing is saved" are unchanged. D's drag rule (both copies) lists the
  messages. Test: hovering Overdue shows the notice and a `forbidden` cursor,
  and both go on release.
  **Padding fix:** the notice sat flush with the column edge (left) and 12 from
  the right; it is now on the row inset grid — its left edge is the section
  label's, its right edge 14 inside the column gutter (tested).

- [x] **C41 — A8 amended: the row hairline is an M3 inset divider — done
  (2026-10-16; your call after the M3 check).** A8 stays "always drawn", but the
  line is now **indented by the row's 14dp padding on both sides** (the section
  label / row text edge), because M3 uses full-width dividers between unrelated
  sections and inset dividers between related items. It no longer runs under the
  rounded bottom corners of a hover or selected fill. The `Divider`'s box is still
  the row's full width, so tests that use it as a row-box proxy are unchanged; the
  one pinned `indent == null` expectation now asserts 14 / 14. D (both copies)
  gets an "inset divider" bullet in §bulk selection and a reworded margin line.

- [x] **C42 — Reminders: "N before" picker, and a reminder follows its due date —
  done (2026-10-20; your call, option 1).** Editing a task's due date left its
  reminder on the old day. Now (`task_reminder.dart`, pure Dart): a reminder at or
  before the old due time keeps its lead and moves by the same amount; one after
  the due time stays put; with a date-only due it follows the due day and keeps its
  time of day. Applied in the detail Schedule picker, bulk Schedule, Today column
  drops and the New / Edit task editor. The existing `Due …` snackbar (now also
  shown when only the reminder moved) says "Reminder moved with it" and Undo
  restores due and reminder together; drops stay silent. M3 has no banner or
  inline-warning component for this, so the snackbar is the right surface. The
  Reminder picker is one `Remind me` dropdown of leads (No reminder, At due time,
  5 / 15 / 30 min, 1 / 2 / 12 h, 1 / 2 days, 1 week, Custom date and time) in place
  of the time boxes and quick-set. Follow-up to your M3 question: a 12-row radio
  list is beyond what M3 radio dialogs are for, and "Custom…" had stacked a second
  dialog on the first — so it is now a dropdown (like Repeat → Ends), Custom shows
  its date and time inline, and the last "before" choice is remembered
  (`tasks_last_reminder_lead_minutes`) as the starting suggestion for a task with
  no reminder. With no due time only No reminder / Custom are offered. New tasks are unchanged (due set, no automatic reminder). The detail tile uses
  the same wording ("15 minutes before", "At due time"). D (both copies) gets two
  §pickers bullets and v9.22. Tests: lead / label / follow-the-due unit tests
  (incl. date-only and UTC / local), picker presets + No reminder, due change moves
  the reminder and Undo restores it, an after-due reminder stays, and the no-due
  state.

- [x] **C43 — Quick-set moves a past date to today — done (2026-10-21; your
  call).** In the Schedule picker on an overdue task, Afternoon changed the time
  but left the date on its old day, so the task stayed overdue. Quick-set now also
  moves a date before today to today (a future date is kept) — the same result as
  dropping the task into a Today column, which already behaved this way. The rule
  is in the picker, not the view, so it also holds from Lists. D (both copies):
  §pickers bullet + v9.23. Tests: overdue task → Afternoon → saved due is today
  13:00; the New task editor test now expects day 1 to become today.

- [x] **C44 — A drop into Later asks which time — done (2026-10-27; your
  call).** Later (before 12:00) is Afternoon + Evening folded together, and a drop
  into it silently took the Afternoon quick-set. It now opens a small M3 menu at
  the drop point — `Set time` · Afternoon / Evening, each with its quick-set
  time — and applies the choice (the same value the Schedule dialog uses). A
  menu fits M3's "short choice out of a gesture"; a dialog would interrupt the
  drag for a two-way pick. It is a popup route, so clicking away or Escape
  cancels and the task stays put; reordering inside Later (already there) never
  asks. Supersedes the "Later takes the Afternoon value" line in the drag rule.
  D (both copies): §today layout + §drag-and-drop bullets, v9.24. Tests: the drop
  shows the menu with both times, clicking away changes nothing, choosing Evening
  sets today 18:00, and a reorder inside Later does not ask (the existing drag
  tests pick Afternoon when they drop into Later).

- [x] **C45 — Later menu: trailing times, animation, anchor; no row hover mid-drag
  — done (2026-10-27; your call after seeing it, twice).** Faults in the first
  cut of C44, fixed in turn:
  - **Times wrapped** onto two lines: the menu row's fixed 24dp trailing slot is
    for marks, not text. `_AppMenuRow` gains M3's **trailing supporting text** (one
    line, the slot widens, used on every row of that menu).
  - **No animation:** the shared `_AppMenu` shell now reveals with a **150ms fade +
    slight expand** (`OrlinMotion.menu`, instant under reduce-motion). It sits in
    the shell so every menu animates the same way; the popup route's own
    animation is turned off for the Later menu so only this one plays.
  - **Position looked random.** A zero-width popup anchor right-aligned it (~280dp
    left of the drop); anchoring to the pointer (tried, `_kDragPointerAnchor`) then
    left it floating mid-row wherever the cursor let go. It now **hangs from the
    Later column header**, left-aligned with the label and growing right (left only
    when there is no room) — the DS anchoring rule, the same place every time.
  - **Rows lit up under a drag** as well as the column. While a drag is over a
    column its list now ignores the pointer, so only the drop surface reacts.
  D (both copies): §motion table row + paragraph, §menus trailing-text bullet, drop
  text and a "column is the target" bullet, v9.25. Tests: menu top-left is the
  header label's left / the header's bottom, rows ignore the pointer mid-drag,
  opacity is between 0 and 1 mid-reveal, times stay under one line of height.

- [x] **C46 — A list removed on the server; the sync popover's position — done
  (2026-10-29; your call).** From the app log: a task created in a list the server
  no longer accepts failed with HTTP 405 on every sync from 09:08, and because any
  push failure other than a conflict aborted the whole sync, **nothing else
  refreshed either** — while the dead list stayed in the app forever (a list that
  disappears from the server was never detected). Fixes: a 404 / 405 / 410 on a
  write is its own error and the task is set aside (`syncError`, kept, retried by
  a manual sync) instead of aborting; a list the server no longer returns is
  reported on the sync summary and the person is asked — **Move the tasks to
  another list** (re-created there as pending creates; default) or **Delete the
  list and its tasks from this device** (second confirmation); *Decide later*
  changes nothing; no server contact either way; the app log appends one write at
  a time (interleaved appends were cutting lines, including the server's error
  text). The sync popover is placed from its measured height, edge-aligned to its
  trigger (top-aligned beside a rail glyph, bottom-aligned and growing upward when
  short of room, 16dp margin) — the old `centre − 72` clamp left it 2dp from the
  window edge. D (both copies): §sync popover placement bullet, "a list the server
  no longer has" section, v9.26; ARCHITECTURE: conflict / rejection / removed-list
  behaviour. Tests: rejected create set aside and sync continues; a timeout still
  stops it; removed list reported with counts and nothing deleted; empty discovery
  ignored; manual sync retries set-aside tasks; move re-creates every task with
  its fields and drops the list; same-list move refused; discard; the dialog
  (explained, decide later, move, delete behind confirm, no other list); popover
  margin and alignment.

- [x] **C47 — "List removed" dialog polish — done (2026-10-29; your call after
  seeing it).** The delete confirm's layout matches the DS destructive dialog (hero
  `delete`, `headlineSmall` question, `onSurfaceVariant` body, centered Cancel +
  filled `error`); the fault was its content — an *empty* list ("0 tasks")
  offered "Move the tasks" and then warned "can't be undone". Now an empty list
  gets a calm one-step dialog (no options, no confirm); the confirm for a
  non-empty list says the list is already gone from the server (the DS "server
  isn't affected" line would be false here); and with several removed lists each
  dialog is counted "1 of 2" and opens after a short pause, because the second
  dialog appearing at once after the first read as nothing having happened. D
  (both copies): §sync "a list the server no longer has" + v9.27. Tests: empty
  list one step, "1 of 2" then "2 of 2", delete confirm wording.

- [x] **C48 — Header menu tooltips: alignment and overlap — done (2026-11-02;
  your call).** On the detail header the "More actions" tooltip showed centred
  under the button and clamped at the window edge (so it sat off the button) and,
  because the menu opens in the same place, over the menu's first rows. Now the
  three header menu buttons (More actions, List actions, More selection actions)
  use one `_TrailingTooltip`: below the button with its right edge on the
  button's right edge (the way View options already behaved), flipping above only
  when short of room, and switched off while that button's menu is open. D (both
  copies): two §tooltips bullets, v9.28. Tests: tooltip right edge / below the
  button, and gone once the menu opens; two tests that found the button by
  tooltip while its menu was open now use keys.

- [x] **C49 — Header menu button: hover circle concentric with its glyph — done
  (2026-11-03; your call).** The trailing `more_vert` buttons (More actions, List
  actions, More selection actions, Today's View options) pushed the glyph 5dp
  toward the content margin inside a fixed 40dp circle, so the hover / press /
  open-menu circle sat lopsided with the dots against its right rim. Decided:
  circle's right edge on the margin, glyph centred (M3), glyph box 8dp inside
  (`kHeaderTrailingGlyphInset`). Supersedes the glyph nudge in C11; the 48dp touch
  target and the 4dp `_PageHeader` shift on touch are unchanged. D (both copies):
  §header trailing-group rule rewritten, v9.29. Tests: the shared
  `_expectTrailingGlyphAligned` now asserts glyph box 8dp inside the margin and
  button centre = glyph centre; the detail drawer's glyph position follows.
  - **Open:** the *leading* control (`close` / `arrow_back`) is still pulled out
    12dp so its glyph lands on the margin (D §header), i.e. its circle overhangs
    while the trailing one no longer does. Not changed — say if you want the two
    treated the same.

### P3

- [x] **[P3]** Chip gap 9 → 8 — done (2026-10-12): the Today chip row and the
  account filter chips (`spacing` / `runSpacing` too). Test: Kids → Personal
  chips sit 8dp apart.
- [x] **[P3]** Sync glance — done: `fixedSize` 40 with `tapTargetSize.padded`, so
  the state layer is **40dp inside the 48dp target** on every platform (layout
  stays 48); error dot 5 → 6; the Accounts status-line glyph is 16 with a 6dp gap
  (was 18 / 8). Test: button 48, surface 40.
- [x] **[P3]** Menu checkbox animation 120ms → 150ms — done with C26 (`OrlinMotion.complete`).
- [x] **[P3]** Header active-dot positions — done: the list-actions dot is now
  8 / 8 like Today's (it was 9 / 9); both add the 4dp when the target is padded.
- [x] **[P3]** Onboarding illustration card — done: no border, the
  `surfaceContainer` fill alone separates it. Test now asserts `border` is null.
- [x] **[P3]** Settings cog `GRAD -25` when filled — done in the rail
  (`_RailDestination.selectedGrade`) and the compact bottom bar; same size, same
  weight, only the grade. Test: selected cog is fill 1, grade −25, size 24.

---

## D. Spec and doc housekeeping (this repo)

**Done (2026-10-10) as `DESIGN.md` v9.20** — see its changelog row:

- [x] §today layout drawer width (was "340"); §elevation (M3 levels as-is, menus
  level 2); menu anchoring (below the trigger); §iconography (Outlined, `flag`
  filled, due date `event`); light `warning` generated, not tone-pinned; §chips
  (context-derived; v9.10 row marked superseded); §branding ("Sindorin", brand
  art is geometry); selection-bar glyph `event`; mute copy; account name
  `titleLarge`; density sentence; §typography brand / plain; §bulk selection
  hairline always drawn; content width 1552.
- [x] `AGENTS.md` — fonts paragraph no longer mentions `google_fonts`.

Still open here:

- [ ] `TODO/TODO.md:589` ("every non-hidden list… (v9.10)") is superseded by A1;
  left as written because it is a historical decision log. TT:770 can stay.
