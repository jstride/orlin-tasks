# CalDAV compliance

Orlin must read and write valid iCalendar (RFC 5545) over CalDAV (RFC 4791) so
that any client — Thunderbird/Betterbird, Apple Reminders, Nextcloud — sees the
same tasks. This is the audit of what Orlin *writes*, found while checking the
due-date flag change. The rules that now hold are in ARCHITECTURE.md
§CalDAV serialization rules.

## Done

- [x] **`DUE;TZID=…` was written with no `VTIMEZONE`** (RFC 5545 §3.2.19
      requires one). The server used for testing added it
      itself; stricter servers may not. Timed dues are now written in UTC
      (`DUE:…Z`); only a repeating task keeps a zone and then ships a generated
      `VTIMEZONE` (`icalendar_timezone.dart`).
- [x] **`TRIGGER;TZID=…;VALUE=DATE-TIME:`** is not allowed (§3.8.6.3: an absolute
      trigger is UTC). Now `TRIGGER;VALUE=DATE-TIME:…Z`.
- [x] **Invalid `TZID` for most zones.** Production never passes a zone id, so
      the service used `DateTime.timeZoneName`, which is an abbreviation (`AEDT`,
      `PST`) outside Perth's hard-coded alias, and wrote `DUE;TZID=AEDT:…`.
      Unresolvable zones now fall back to UTC instead.
- [x] A date-only due is written as a `DATE` value, never a midnight date-time
      (see the due-date flag change).
- [x] **`DUE` beside a `DTSTART` of another kind or later than it** (RFC 5545
      §3.8.2.3). Orlin re-sent the server's `DTSTART` untouched, so an all-day
      start from Betterbird plus a timed due set in Orlin was invalid. The
      `DTSTART` is now kept only while consistent with the due, else replaced by
      it. `DURATION` is dropped when a due is written.
- [x] **A repeating task was written without `DTSTART`** (required with `RRULE`,
      §3.8.2.4). It now gets one, equal to the due.
- [x] **`UNTIL` of the wrong kind** (§3.3.10). The repeat picker writes a UTC
      `UNTIL`, invalid beside a date-only due; it is now matched to the start.
- [x] **Reminders showed as "Custom" in Betterbird.** Orlin wrote every reminder
      as an absolute date and time. With a timed due it now writes an offset
      from the due (`TRIGGER;RELATED=END:-PT15M`), so other apps name it ("at
      due time", "15 minutes before") and it follows each occurrence of a
      repeat. No due or a date-only due stays absolute. A reminder already on
      the server is only rewritten when it is changed.
- [x] **Repeat end date came out a day late in other apps.** The picker wrote
      the chosen day as `23:59:59Z` (UTC), which is the next morning east of
      UTC (25 Dec in Perth showed as 26 Dec in iOS Reminders). It now stores a
      bare date and sync writes the end of that local day in UTC. A task saved
      by an earlier build keeps its old rule until its repeat is saved again.
- [x] **Updates dropped the server's alarms and `VTIMEZONE`.** Other clients'
      alarms are kept, an unchanged reminder is sent back as received, and every
      `VTIMEZONE` is kept so a preserved `TZID` stays valid. An alarm trigger
      written earlier with a `TZID` is repaired to UTC on the next push.
- [x] **Line folding split characters** (§3.1): by UTF-16 unit, so an emoji in a
      long title could be cut in half and corrupted. Now whole characters, 75
      octets.
- [x] **`SEQUENCE`**: deliberately left as received (no organizer, §3.8.7.4).

- [x] **Timed dues showed as "GMT" in Apple Reminders.** Orlin wrote non-repeating
      timed dues in UTC, which Reminders labels "05:00 GMT" instead of the local
      time. Every timed due now carries the device's IANA zone and a
      `VTIMEZONE`. The zone is inferred in pure Dart from the device's UTC
      offsets (`device_time_zone.dart`), with a Windows-name table as a hint to
      pick the right city, so every device resolves, not only Perth; UTC remains
      the fallback.

## Open

- [ ] **Reminders show as "Custom" in Betterbird.** Betterbird only names
      reminders measured from the start (`TRIGGER:PT0S` beside a `DTSTART`); an
      end-related offset or an absolute time is "Custom… The moment the task
      ends". Decide: write `DTSTART` equal to the due with a start-related
      trigger (what Betterbird writes itself), or accept the label. iOS handling
      of an end-related trigger is untested.
- [ ] **A zone the device reports with no distinguishing name** (an iOS device
      that says `GMT+8`) picks a well-known zone among those with the same
      offsets, so a Perth device could be written as `Asia/Hong_Kong`. The times
      are right; only the city name is.
- [ ] **A repeating task with no due date** is written with an `RRULE` and no
      `DTSTART` (there is no date to give it). Decide: require a due date for a
      repeat, or start it from the creation date.
- [ ] **`DTSTART` equal to `DUE`** is a deliberate deviation from §3.8.2.3
      ("later"). Check Radicale, Baikal and Nextcloud accept it.
- [ ] **Only the first VTODO of an object is kept.** A repeating task's
      per-occurrence overrides (extra VTODOs with `RECURRENCE-ID`) from another
      client are dropped on update.
- [ ] **Tasks that only have a start date show "Due: None".** A VTODO with
      `DTSTART` and no `DUE` (what Thunderbird/Betterbird writes when only
      *Start* is set) is read correctly, but Orlin models `DUE` only, so the date
      is invisible. Decide: show start dates, or document that v1 reads `DUE`
      only. The start date is preserved on update.
- [ ] **Test against strict servers** (Radicale, Baikal, Nextcloud) — only
      one CalDAV server has been tested manually.

## Checked, not a bug

- **A task made all-day in Betterbird vanishes from Betterbird (and iOS
  Reminders).** Concluded to be a Betterbird bug: adding a task there and then
  making it all day (tomorrow) makes it disappear. Orlin never wrote to the task;
  its cached copy was `synced` with the server's own etag and Betterbird's
  `LAST-MODIFIED`, containing `DTSTART;VALUE=DATE` and no `DUE`. Orlin shows it
  (as "Due: None") because it models `DUE` only. Not an Orlin issue; nothing to
  fix here. If it matters later, the related decision is whether Orlin should
  show start dates (see Open).
