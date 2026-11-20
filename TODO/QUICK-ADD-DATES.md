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
- `12am`, `0:00`, `00:00` and `midnight` are **not parsed** and stay in the
  title. This began as a storage limit (a 00:00 due was read as date-only); that
  limit is gone now that `Task.dueIsDateOnly` is stored, so it is only a choice
  (see the follow-ups below).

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

## Found while checking (not part of quick add)

- [x] **Lists grid cards overflowed at 2x text.** `_LargeCollectionCard` and
      `_NewListCard` were a fixed `height: 170`. Both now use
      `_collectionCardHeight`, which grows with the text scale; the quick-add
      layout test asserts the grid lays out at 2x with no overflow.
- [x] **A timed due at exactly 00:00 UTC was read as date-only — confirmed in
      Perth (UTC+8), where it is 08:00 AWST. Fixed by storing the flag.**
      Date-only was *inferred* from the stored value being UTC midnight, so a
      real 08:00 AWST task looked like "all day": quick-adding `tomorrow 8am`
      showed just "Tomorrow", and a push wrote it back as `DUE;VALUE=DATE`,
      dropping the time on the server. West of UTC an all-day due also showed
      the previous day (it was displayed through `toLocal()`).
      Now `Task.dueIsDateOnly` is stored (`tasks.due_is_date_only`, with a
      one-time backfill that uses the cached server copy to correct rows the old
      guess got wrong). CalDAV sets it from `VALUE=DATE` and writes `VALUE=DATE`
      only when it is set; the Schedule picker, the task editor and quick add set
      it explicitly; display, overdue, Today grouping, sorting and notifications
      read the flag. A date-only due is a zone-less day (`DateTime.utc(y, m, d)`)
      read by its own year, month and day (`AppDateTimeFormatter.dueInstant`).
      Related fix in the same area: a date-only due notified at 09:00 **UTC**
      (5pm in Perth); it is now 09:00 device-local. See ARCHITECTURE.md §Task and
      DESIGN.md changelog 9.33.
- [ ] Follow-ups this unlocks (not done): a timed 00:00 is storable now, so the
      parser could read `12am` / `midnight`, if that is wanted.
- [x] By hand with a real CalDAV server in Perth: `tomorrow 8am` created in
      Orlin shows "Tomorrow, 08:00" and syncs to another device as 8am tomorrow
      (not all-day).
- [ ] Still by hand: change an all-day task from another client and confirm it
      stays all-day here (the read side of `VALUE=DATE` is covered by tests, but
      not yet seen against a real server).
