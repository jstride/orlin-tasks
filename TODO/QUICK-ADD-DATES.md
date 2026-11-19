# Quick add — dates and times in the title

Type `Call Ada tomorrow 9am` in the quick-add row and the task is created with a
due date and time. Spec lives in `docs/DESIGN.md` §quick add (to be updated in
step 6).

## Decisions (agreed 2026-11-18)

- A time that has already passed today (typing `9am` at 2pm) rolls to
  **tomorrow**. An explicit date (`today 9am`) never rolls.
- **Trailing phrases only** — the date/time must end the text, optionally after
  `at` / `on` / `by` / `due`. `9am call Ada` is not parsed.
- A **preview chip with an ×** shows the interpretation while typing; × keeps the
  text as the title and ignores the date. No silent parse, no Undo snackbar.
- Timed dues are built exactly like the Schedule picker's:
  `DateTime(y, m, d, h, min).toUtc()` (device zone). Date-only dues are
  `DateTime.utc(y, m, d)`. The picker's zone quirk under the UTC time-zone
  preference is **not** fixed here.
- English only. Pure Dart, no package, fully offline. No reminder is ever created
  from a parsed due date (changelog 9.22).
- A due time of exactly 00:00 cannot be stored as *timed* (the app reads any
  00:00 display time as date-only), so `12am`, `0:00`, `00:00` and `midnight`
  are **not parsed** and stay in the title.

## Grammar

| Input | Result |
| --- | --- |
| `9am`, `9:30pm`, `9.30am`, `9 am`, `21:00`, `noon` | Time only: today if still ahead, otherwise tomorrow |
| `today`, `tomorrow`, `tmrw` | Date-only |
| `mon` … `sunday`, `next mon` | Next occurrence strictly after today |
| `tomorrow 9am`, `tomorrow at 9am`, `9am friday`, `9am on friday` | Timed |
| `tonight`, `this morning` | Today at that quick-set time |
| `tomorrow morning`, `friday afternoon` | That day at the quick-set time (a day-part word alone is not read) |
| `in 2 hours`, `in 90 minutes`, `in an hour` | Timed, to the minute from now |
| `in 3 days`, `in 2 weeks` | Date-only (combines with a time) |
| `20 nov`, `nov 20`, `20th november` | The next time that date comes round (today counts); `30 feb` is not read |

A bare `9` never parses. `25:00` and `13pm` stay in the title.

## Steps

- [x] 1. Parser (`lib/features/tasks/domain/quick_add_parser.dart`) + table-driven
      unit tests
- [x] 2. `QuickAddDue.toStored()` matching the picker's date-only / timed shapes,
      with tests
- [x] 3. Replace `onSubmit(String)` with a typed `({String title, DateTime? dueAt})`
      (`QuickAddSubmission`) and update the wrapper layers in
      `startup_content.dart`; the interpreter (`quick_add_interpreter.dart`) is
      built where `now` and the formatter exist
- [x] 4. Preview chip (`quick_add_due_chip.dart`): an `InputChip` — polite
      live region, keyboard-reachable (chip and × both dismiss), selected-chip
      tokens
- [x] 5. Tests: interpreter unit tests (Today default, dismissal, UTC zone) and
      widget tests (chip appears, Enter saves timed / date-only, × keeps the text,
      chip returns after the field is emptied, a lone phrase stays a title)
- [x] 6. DESIGN.md: §quick add rewritten (grammar, chip, Today), changelog 9.31
- [x] 6b. Automated accessibility checks: Tab reaches the chip and Enter keeps
      the text; the chip has a "Due …" semantic label and a dismiss tooltip; at
      840dp and 1280dp, 1x and 2x text, the chip stays inside the row and the
      field keeps room to type (found and fixed: at 840dp / 2x the field shrank
      to 72dp — the field now gets 3/5 of the free width and the chip label
      ellipsizes)
- [ ] 6c. By hand on a real device: Tab to the chip and press Enter on Windows;
      screen reader announces "Due …"; check the chip at a large font scale
- [x] 7. Phase 2: `in N minutes/hours/days/weeks`, `20 Nov` / `Nov 20`, and
      `morning` / `afternoon` / `evening` / `this …` words from the quick-set
      settings (DESIGN.md changelog 9.32)

## Found while checking (not part of quick add — decide separately)

- [ ] **Lists grid cards overflow at 2x text.** `_LargeCollectionCard`
      (`startup_content.dart`) is a fixed `height: 170`; at a 200% text scale its
      content is 4px too tall (`RenderFlex overflowed by 4.0 pixels on the
      bottom`). AGENTS.md makes dynamic font scaling mandatory. The quick-add
      layout test clears this once so it can judge only what typing adds — remove
      that line when the card is fixed.
- [ ] **Date-only dues may show the previous day west of UTC (unverified).**
      A date-only due is stored as UTC midnight (the picker, sync and quick add
      all do this) but displayed through `formatHumanDate`, which converts with
      `toLocal()` under the "System" time-zone setting. In UTC−5, UTC midnight on
      the 19th is 19:00 on the 18th, so the row, chip and Overdue check would use
      the 18th. Read from the code only: it needs a run with the device zone set
      to a west-of-UTC zone (or a test that can fake the local zone) to confirm.
