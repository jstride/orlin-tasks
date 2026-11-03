# orlin — M3 compliance implementation checklist

Source of truth: `docs/design_system/DESIGN.md` (v7.6).
Stages 1–2 (theme tokens, navigation chrome) verified done via screenshot
review. This file tracks what remains.

---

## Remaining fixes (verified non-compliant in review)

- [x] **Today grouping v7.8**: group by Overdue → Morning (<12:00) →
      Afternoon (12:00–17:59) → Evening (≥18:00) → Anytime (untimed) →
      Completed. Hide empty groups entirely, header included.
- [x] **Overdue red = two cues only** (v7.8): `error` on the OVERDUE section
      header and the late timestamp; checkbox border always `onSurfaceVariant`
      at rest; drop the "Today ·" prefix inside Overdue (show "06:05" /
      "Yesterday"); list name stays neutral.
- [ ] **Smart lists: active only** (v7.6). Remove the COMPLETED · N disclosure
      and the "· N completed" meta segment from Overdue / Upcoming / Flagged.
      Meta line = "6 active". Completed history stays in user-list views only.
- [ ] **Inline recurrence marker before the time** (v7.6): `↻ 07:30 · Personal`,
      not `07:30 ↻`. Same 14–16px `onSurfaceVariant` loop glyph.
- [ ] **Glance tooltip anchor**: prefer **right of the icon, vertically
      centred**; above only as fallback. (Currently above by default.)
- [ ] **Chip row overflow**: pinned All + horizontally scrolling strip;
      ~48–56px `surface`→transparent fade at the clipped edge; wheel→horizontal
      + mouse click-drag scrolling (`PointerDeviceKind.mouse` in drag devices);
      arrow-key traversal; never a half-clipped resting chip.
- [ ] **Empty-list state** (0 active · 0 completed): pane-centered hero —
      outlined glyph ~32px + one `bodyLarge` `onSurfaceVariant` line
      ("No tasks in this list yet."), not a top-anchored caption.
- [ ] **Task ⋮ menu**: remove **Share** (excluded from v1). Menu = Duplicate ·
      Move to… · divider · Delete (`error`).
- [ ] **Menu shape/surface**: extra-small radius (4) on `surfaceContainer`
      `#1B211D`, 8dp top/bottom list padding — audit all menus (task ⋮,
      list ⋮, filter menu, sync popover).

## Not yet verified (send screenshots to close)

- [ ] Settings: Switch off-state = `surfaceContainerHighest` `#313731` track +
      `outline` `#8A938A` border; group cards radius 12; segmented buttons
      (`secondaryContainer` selected + leading check, `outline` border);
      dependent cards dim when master off; destructive confirm dialog.
- [ ] Add-task dialog + date/time/recurrence/priority pickers: surface
      `surfaceContainerHigh` `#262C27`, shape XL (28), footer Cancel left /
      filled Save right; time fields radius 8 on `surfaceContainerHighest`;
      time seed = next :05 rounded up.
- [ ] Compact (<600dp): `NavigationBar` (default `surfaceContainer`, 64×32
      indicator), bottom sheet on `surfaceContainerLow` `#171D19`.
- [ ] Chip border colour = `outline` `#8A938A` (verify hex landed).
- [ ] 48dp minimum tap targets (checkboxes, glance, icon buttons).
- [ ] Motion tokens: `Easing.standard` / `Easing.emphasizedDecelerate` +
      `Durations.*`; reduce-motion honoured (`disableAnimations`).
- [ ] Fonts bundled as assets — no cold-start fallback flash.

## Done (verified in review)

- [x] Stage 1 theme tokens: outline `#8A938A` / outlineVariant `#404942`,
      nav backgrounds at M3 defaults, overdue `error` metadata, dialog/field
      surfaces (as far as visible), `loop` recurrence glyph, `task_alt` empty
      state, list-dot rules (multi-list only), flat rows + state layers,
      selected-row treatment, plain right-aligned counts.
- [x] Stage 2 navigation: rail 80dp on `surface`, icon-only 56×32 stadium
      state layers (hover stacks on active pill), Settings bottom-pinned with
      matching pill, sync glance = circular icon button + single M3 tooltip,
      FAB hover tooltip, OS-neutral window chrome.
