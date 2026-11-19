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
- [ ] 6b. Check the chip at large font scale and on a real device; try it by hand
      on Windows (Tab to the chip, Enter dismisses)
- [x] 7. Phase 2: `in N minutes/hours/days/weeks`, `20 Nov` / `Nov 20`, and
      `morning` / `afternoon` / `evening` / `this …` words from the quick-set
      settings (DESIGN.md changelog 9.32)
