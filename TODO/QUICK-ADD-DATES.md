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
|---|---|
| `9am`, `9:30pm`, `9.30am`, `9 am`, `21:00`, `noon` | Time only: today if still ahead, otherwise tomorrow |
| `today`, `tomorrow`, `tmrw` | Date-only |
| `mon` … `sunday`, `next mon` | Next occurrence strictly after today |
| `tomorrow 9am`, `tomorrow at 9am`, `9am friday`, `9am on friday` | Timed |
| `tonight` | Today at the Evening quick-set time |

A bare `9` never parses. `25:00` and `13pm` stay in the title.

## Steps

- [x] 1. Parser (`lib/features/tasks/domain/quick_add_parser.dart`) + table-driven
      unit tests
- [x] 2. `QuickAddDue.toStored()` matching the picker's date-only / timed shapes,
      with tests
- [ ] 3. Replace `onSubmit(String)` with a typed `({String title, DateTime? dueAt})`
      and update the wrapper layers in `startup_content.dart`; supply the parse
      callback where `now` and the formatter exist
- [ ] 4. Preview chip (own file): semantics + polite live-region announcement,
      keyboard-reachable ×, large-font layout, DESIGN.md chip tokens
- [ ] 5. Widget tests: chip appears, Enter creates a timed task, × keeps the text
      literal, Today view behaviour, existing quick-add unchanged
- [ ] 6. DESIGN.md: rewrite the "full-sheet-only" bullet in §quick add, add the
      grammar + chip spec, changelog 9.31
- [ ] 7. Phase 2: `in N minutes/hours/days/weeks`, `20 Nov` / `Nov 20`,
      `morning` / `afternoon` words from the quick-set settings
