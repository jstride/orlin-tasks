# CalDAV compliance

**Review baseline — 15 December 2026, `19d6589`.** Orlin Tasks v1 reads and
writes VTODO resources across multiple CalDAV accounts. This review covered
the client, its offline cache and the changes it sends back to the server.
176 targeted tests passed locally. Live servers and other clients still need
verification.

The [RFC checklist](#rfc-checklist) has 23 findings. The separate
[data-loss and interoperability checklist](#data-loss-and-interoperability)
has 19 risks. P0 covers credential exposure and potential data loss, P1 covers
incorrect behaviour, and P2 covers remaining features and compatibility.
Priority reflects the impact on users, independently of the RFC requirement.

## Work order

| Phase | Work | Items |
| --- | --- | --- |
| 1 | Protect credentials, server data and pending edits | C01–C05, R01–R07 |
| 2 | Preserve VTODO data through edits and uploads | C06–C12, R08–R11, R16 |
| 3 | Correct reminders and time zones | C13–C18 |
| 4 | Improve WebDAV, discovery and recovery | C19–C22, R12–R15, R19 |
| 5 | Complete attachment support and client checks | C23, R17–R18 |

Start with C01. For each change, reproduce the case in a regression test,
verify the fix and record the test or evidence beside the item before ticking
it. Keep the existing server identifiers and queued edits through upgrades.
Server-only requirements, calendar creation, scheduling and optional
`sync-collection` support are outside this review.

## RFC checklist

Line numbers refer to the [CalDAV service](../lib/infrastructure/caldav/caldav_discovery_service.dart)
at the review baseline unless a different file is named.

### P0 — Security and data integrity

- [ ] **C01 — Protect credentials on every request.** Setup checks HTTPS,
      but later requests trust resolved and cached URLs. Validate the scheme,
      origin and absence of embedded credentials before saving or using a URL.
      Test a different host or port, an HTTPS downgrade and a stale cached URL.
      No unauthorised destination should receive credentials. Lines 133, 1072–1076,
      1228–1234, 1282–1342. [CalDAV §11](https://www.rfc-editor.org/rfc/rfc4791.html#section-11),
      [HTTP §4.2.4](https://www.rfc-editor.org/rfc/rfc9110.html#section-4.2.4)
      and [§11.5](https://www.rfc-editor.org/rfc/rfc9110.html#section-11.5).
- [ ] **C02 — Read each result in a Multi-Status response.** Match namespaces
      and parent elements, check resource and property statuses and ignore
      unrelated extensions. A failed REPORT entry must leave the cached list,
      tasks and sync token intact. Test a mixed success/failure response, a
      missing optional property and a genuinely empty result. Lines 114–194,
      1282–1441. [WebDAV §13](https://www.rfc-editor.org/rfc/rfc4918.html#section-13)
      and [§17](https://www.rfc-editor.org/rfc/rfc4918.html#section-17).
- [ ] **C03 — Verify list edits before marking them synced.** A PROPPATCH
      returning HTTP 207 can contain a 403 and a dependent 424. Check every
      requested property. Keep the edit pending on failure or malformed XML.
      Lines 1021–1045, 1885–1932. [WebDAV §9.2](https://www.rfc-editor.org/rfc/rfc4918.html#section-9.2)
      and [§8.2](https://www.rfc-editor.org/rfc/rfc4918.html#section-8.2).
- [ ] **C04 — Keep nested component fields separate.** A child `VLOCATION`
      can replace the task's UID and description. Parse each component in its
      own scope. Edit the parent title and verify both UIDs and the entire
      child survive. Lines 196–258, 1699–1738.
      [CalDAV §5.3.2.1](https://www.rfc-editor.org/rfc/rfc4791.html#section-5.3.2.1),
      [RFC 9073 §7.2](https://www.rfc-editor.org/rfc/rfc9073.html#section-7.2).
- [ ] **C05 — Create tasks under the selected collection.** Resolving a
      filename against a URL without a trailing slash replaces the last path
      segment. Verify both `/home/tasks` and `/home/tasks/` produce a child of
      `/home/tasks/`, including encoded paths. Lines 840–842.
      [CalDAV §5.3.2](https://www.rfc-editor.org/rfc/rfc4791.html#section-5.3.2).

### P1 — VTODO properties and recurrence

- [ ] **C06 — Require a start for a repeat.** The writer logs a warning and
      sends an `RRULE` when both dates are missing. Stop that upload and let
      the user supply a start. A repeating task with only `DTSTART` is valid
      and must remain without a due date. Lines 1521–1528.
      [RFC 5545 §3.8.2.4](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.2.4).
- [ ] **C07 — Require DUE to follow DTSTART strictly.** The writer copies
      `DUE` into `DTSTART` for new repeats and incompatible starts. Preserve
      valid starts, enforce matching value types and UTC/local forms, and
      compare instants across time zones. Test equal, reversed and mixed-type
      values locally even if a server accepts them. Lines 1530–1542.
      [RFC 5545 §3.8.2.3](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.2.3).
- [ ] **C08 — Derive recurrence rules from the actual start.** The writer
      uses the due date for `UNTIL`. Test start-only tasks and all four forms.
      A DATE start needs a DATE end, floating needs floating, and UTC or zoned
      needs UTC. Read any rule-part order, write `FREQ` first and exclude
      `BYHOUR`, `BYMINUTE` and `BYSECOND` for DATE starts. Lines 1546–1556 and
      [normalisation](../lib/infrastructure/caldav/icalendar_rules.dart#L111).
      [RFC 5545 §3.3.10](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.10),
      [verified erratum 4414](https://www.rfc-editor.org/rfc/inline-errata/rfc5545.html).
- [ ] **C09 — Write task properties before child components.** Round-trip
      `CATEGORIES`, `SEQUENCE` and an extension property alongside a reminder.
      Verify all properties precede the first `BEGIN:VALARM`. Lines 1491–1496.
      [RFC 5545 §3.6.2](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.6.2).
- [ ] **C10 — Parse quoted parameters and escaped text correctly.** Test
      `DESCRIPTION;ALTREP="cid:notes@example.org":Notes`, quoted semicolons,
      caret escapes in parameters, literal backslashes followed by `n`,
      and CRLF pasted into notes. Decode TEXT escapes once and prevent raw
      control characters in output. Lines 225–272, 1741–1747.
      [RFC 5545 §3.1](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.1),
      [§3.3.11](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.11)
      and [RFC 6868 §3](https://www.rfc-editor.org/rfc/rfc6868.html#section-3).
- [ ] **C11 — Separate task identity from resource naming.** New tasks and
      duplicates use account and timestamp values ending in `@local`. Create
      random UUIDs and independently generated opaque filenames. Verify a
      retry after restart reuses both values, the filename reveals no task
      data and existing UIDs and hrefs remain unchanged. Lines 840–849, 1475
      and [task creation](../lib/app/startup/startup_content.dart#L1472)
      at lines 1472, 1569 and 2286.
      [RFC 7986 §5.3](https://www.rfc-editor.org/rfc/rfc7986.html#section-5.3),
      [CalDAV §11](https://www.rfc-editor.org/rfc/rfc4791.html#section-11).
- [ ] **C12 — Keep revision timestamps consistent.** For stored tasks without
      `METHOD`, use the revision time for both `DTSTAMP` and `LAST-MODIFIED`.
      Verify a delayed upload retains the edit time. When reading a task with
      `CREATED` and `DTSTAMP` only, use the latter for the revision.
      Lines 140–145, 1476–1478.
      [RFC 5545 §3.8.7.2](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.7.2).

### P1 — Reminders and time zones

- [ ] **C13 — Respect alarm actions.** The last trigger wins regardless of
      `ACTION`. Test a DISPLAY alarm followed by EMAIL and an unknown action.
      Only the supported reminder should be scheduled and editable. Preserve
      the other alarms through an edit and sync. Lines 216–255, 1565–1587.
      [RFC 5545 §3.8.6.1](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.6.1),
      [CalDAV §8.6](https://www.rfc-editor.org/rfc/rfc4791.html#section-8.6).
- [ ] **C14 — Keep every relative alarm valid when dates change.** Clear a
      due date on a task with multiple alarms. START requires `DTSTART`, and
      END requires `DUE` or both `DTSTART` and `DURATION`. Preserve the intended
      instant where possible and surface any unresolved alarm before upload.
      Lines 371–394, 1565–1587.
      [RFC 5545 §3.8.6.3](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.6.3).
- [ ] **C15 — Anchor date-only alarms at configured midnight.** The parser
      uses UTC midnight. In Perth, `PT0S` relative to 16 December 2026 should
      fire at 16:00 UTC on 15 December. Test daylight-saving boundaries and
      UTC fallback when no zone is configured. Lines 296–303, 371–394.
      [RFC 5545 §3.8.6.3](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.6.3).
- [ ] **C16 — Write valid durations with zero minutes.** For 3,605 seconds,
      emit `PT1H0M5S` or `PT3605S`. The current `PT1H5S` omits the required
      intermediate minutes. Cover both signs, zero and the existing
      `PT80172S` import. Lines 1626–1635.
      [RFC 5545 §3.3.6](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.6).
- [ ] **C17 — Use embedded VTIMEZONE definitions.** Unknown zone IDs currently
      fall back to the device clock. Read a custom zone with a different
      offset, test ambiguous and missing local times across a transition and
      verify the original instant on a second client. Lines 325–339, 491–520.
      [RFC 5545 §3.2.19](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.2.19)
      and [§3.3.5](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.5).
- [ ] **C18 — Cover the full recurrence lifetime.** The
      [zone writer](../lib/infrastructure/caldav/icalendar_timezone.dart#L41)
      stops transitions in 2037. Verify summer and winter offsets after 2037
      for long and indefinite repeats, including continuing observance rules.
      [RFC 5545 §3.6.5](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.6.5).

### P1 and P2 — WebDAV and client capabilities

- [ ] **C19 · P1 — Decode XML from bytes.** The HTTP library can interpret
      XML without a charset as Latin-1. Test UTF-8 without a charset and
      UTF-16 with a byte order mark. Check list names, task text and UIDs
      containing accents and emoji. Lines 627, 691, 726, 800, 1200.
      [WebDAV §19](https://www.rfc-editor.org/rfc/rfc4918.html#section-19).
- [ ] **C20 · P1 — Suspend automatic retries after HTTP 507.** For a request
      prompted by a user action, keep the failed operation intact across
      startup and periodic sync until the user requests it again. Test a
      pending delete as well as an edit. Lines 1905–1910 and
      [retry handling](../lib/features/tasks/application/task_sync_service.dart#L307).
      [WebDAV §11.5](https://www.rfc-editor.org/rfc/rfc4918.html#section-11.5).
- [ ] **C21 · P1 — Support Digest authentication and validate Basic input.**
      Test a Digest-only challenge and a rejected password over HTTPS. For
      Basic, reject colons in usernames and control characters in either
      credential. A colon in a password remains valid. Lines 586–593, 1265–1268.
      [WebDAV §20.1](https://www.rfc-editor.org/rfc/rfc4918.html#section-20.1),
      [RFC 7617 §2](https://www.rfc-editor.org/rfc/rfc7617.html#section-2).
- [ ] **C22 · P1 — Follow discovery redirects safely.** Test an explicit
      `/.well-known/caldav` URL returning 301, 303 or 307. Discover the
      principal at the resulting endpoint. Stop loops and apply C01 at
      every hop. Lines 580–629, 1228–1235.
      [RFC 6764 §§5–6](https://www.rfc-editor.org/rfc/rfc6764.html#section-5).
- [ ] **C23 · P2 — Support task attachments.** Orlin retains opaque `ATTACH`
      lines. Test reading inline binary data and user-initiated downloads of
      HTTP and HTTPS references. Preserve both on edit, never fetch on sync
      and never forward account credentials to unrelated origins.
      Lines 151–174, 1672–1738.
      [CalDAV §8.5](https://www.rfc-editor.org/rfc/rfc4791.html#section-8.5).

## Data-loss and interoperability

These items track behaviour that can affect users even when the wire format
is valid. RFC links here explain the relevant data model or recommendation.

### P0 — Protect server and local changes

- [ ] **R01 — Retain recurring task overrides.** Only the first VTODO is read
      and written. Edit a series title and compare the entire resource before
      and after. Keep every `RECURRENCE-ID`, including an override preceding
      the master. Handle an override-only resource without fabricating a master.
      See [component parsing](../lib/infrastructure/caldav/icalendar_rules.dart#L173)
      and [CalDAV §4.1](https://www.rfc-editor.org/rfc/rfc4791.html#section-4.1).
- [ ] **R02 — Keep the calendar data and strong ETag together.** After PUT,
      Orlin can retain old source data with a new tag, or lose the tag entirely.
      Store the exact submitted body with a strong response tag. Otherwise
      reconcile the complete server copy and its tag before further edits.
      Test server normalisation, weak or missing tags, a concurrent edit and
      failed retrieval. Never fall back to an unguarded update or delete.
      See [PUT handling](../lib/infrastructure/caldav/caldav_discovery_service.dart#L929)
      and [CalDAV §5.3.4](https://www.rfc-editor.org/rfc/rfc4791.html#section-5.3.4).
- [ ] **R03 — Refresh a clean task when its ETag changes.** An older or
      omitted server modification time can hide a real change. Test clock skew,
      a missing `LAST-MODIFIED` and the next sync with an unchanged collection
      token. Protect local pending changes.
      See [snapshot comparison](../lib/features/tasks/data/sqlite_task_repository.dart#L520)
      and [CalDAV §8.2.1.3](https://www.rfc-editor.org/rfc/rfc4791.html#section-8.2.1.3).
- [ ] **R04 — Move the server resource when changing lists.** Both
      [bulk moves](../lib/app/startup/startup_content.dart#L1663) and
      [detail edits](../lib/app/startup/startup_content.dart#L4152) retain
      the original URL. Verify a same-account move from another client, refresh
      the destination URL and ETag, and protect the source on a collision or
      failed move. Test an offline move and a task still awaiting creation.
      [WebDAV §9.9](https://www.rfc-editor.org/rfc/rfc4918.html#section-9.9).
- [ ] **R05 — Retain both versions of a conflict.** The
      [conflict handler](../lib/features/tasks/application/task_sync_service.dart#L666)
      removes the pending local version before saving the refreshed copy.
      Simulate a 412, restart and verify that both versions remain available
      until the user resolves the conflict. Include a failed snapshot save.
- [ ] **R06 — Keep edits made during an upload.** Pause a create or update,
      edit the same task, then complete the older request. Apply the returned
      identity and tag without replacing the newer edit. Test interruption
      during [local ID replacement](../lib/features/tasks/application/task_sync_service.dart#L783)
      and verify the replacement is atomic and retrying creates no duplicate.
- [ ] **R07 — Isolate accounts sharing a URL.** Collection and task URLs
      currently act as global [database keys](../lib/infrastructure/local_database/app_database.dart#L53).
      Test two accounts with identical hrefs. Syncing, editing or removing one
      must leave the other's data intact. Verify existing caches and queues
      survive the key migration.

### P1 — Preserve information and recover safely

- [ ] **R08 — Change only the fields the user edited.** In a title-only
      [update](../lib/infrastructure/caldav/caldav_discovery_service.dart#L1444),
      preserve partial progress, `LANGUAGE`, `ALTREP`, calendar metadata and
      extensions. Completing a task without a summary must leave `SUMMARY`
      absent instead of storing the UI placeholder.
- [ ] **R09 — Preserve time semantics through unrelated edits.** Test a
      floating due time, a different server zone and a UTC series on a Perth
      device. Preserve the original `DTSTART` even when `EXDATE` excludes it.
      See [date writing](../lib/infrastructure/caldav/caldav_discovery_service.dart#L1447)
      and [RFC 5545 §3.8.5.1](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.5.1).
- [ ] **R10 — Protect advanced repeat rules.** Open and save the
      [repeat picker](../lib/app/startup/startup_content.dart#L5533) with
      `BYMONTHDAY`, ordinal `BYDAY` and `BYSETPOS` rules. Keep their meaning
      or clearly flag an unsupported edit before replacing the original rule.
- [ ] **R11 — Carry source data through removed-list recovery.** Recover a
      task with extensions, multiple alarms and recurrence overrides into a
      surviving list. Compare the uploaded object with the original and test
      a failed [recovery](../lib/features/tasks/application/task_list_removal_service.dart#L60).
- [ ] **R12 — Classify server failures accurately.** The
      [response handler](../lib/infrastructure/caldav/caldav_discovery_service.dart#L1856)
      treats all 403s as bad credentials and all 409s as stale edits. Test a
      denied write, invalid calendar data, a UID collision, a size limit and a
      stale ETag. Keep rejected work recoverable and show the appropriate action.
      [CalDAV §5.3.2.1](https://www.rfc-editor.org/rfc/rfc4791.html#section-5.3.2.1).
- [ ] **R13 — Keep delete intent through retries.** A rejected delete with
      a URL becomes an update on [retry](../lib/features/tasks/application/task_sync_service.dart#L307).
      Test a rejected delete across restart and a 202 response followed by a
      resource still present. Confirm deletion before dropping the queue entry.
      [HTTP §9.3.5](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.3.5).
- [ ] **R14 — Detect an unauthenticated principal.** A 207 with
      `DAV:unauthenticated` must fail setup and [reconnection](../lib/app/startup/startup_content.dart#L2577)
      without replacing working credentials. Test a missing optional principal
      property separately. [RFC 5397 §3](https://www.rfc-editor.org/rfc/rfc5397.html#section-3).
- [ ] **R15 — Discover all task collections.** The
      [home lookup](../lib/infrastructure/caldav/caldav_discovery_service.dart#L1305)
      takes the first href and skips the home itself. Test multiple homes, a
      home that is a calendar and nested ordinary collections. Avoid cycles,
      duplicate lists and spurious removal prompts.
      [CalDAV §6.2.1](https://www.rfc-editor.org/rfc/rfc4791.html#section-6.2.1).
- [ ] **R16 — Preserve updated VTODO values.** The
      [status parser](../lib/infrastructure/caldav/caldav_discovery_service.dart#L538)
      maps `PENDING` and `FAILED` to `NEEDS-ACTION`. Round-trip both through
      a notes edit. Keep a standalone `DURATION` without inventing dates.
      Continue to exclude `DURATION` when writing `DUE`.
      [RFC 10051 §§11.1–11.2](https://www.rfc-editor.org/rfc/rfc10051.html#section-11).
- [ ] **R19 — Keep sensitive data out of logs.** Review
      [HTTP error snippets](../lib/infrastructure/caldav/caldav_discovery_service.dart#L1242),
      [sync logs](../lib/features/tasks/application/task_sync_service.dart#L571)
      and [redaction](../lib/core/logging/app_logger.dart#L155). Inject synthetic
      private values into paths, UIDs, ETags, XML and calendar bodies. Verify
      logs retain method, status and timing without exposing those values.

### P2 — Cross-client behaviour

- [ ] **R17 — Distinguish a start from a deadline.** A task with only
      `DTSTART` currently shows “Due: None”. Review how to surface the start
      and a deadline derived from `DTSTART` plus `DURATION`. Test all-day and
      timed examples without adding a synthetic `DUE` on upload.
- [ ] **R18 — Check reminder labels and inferred zone names.** Compare
      Betterbird's “Custom” label with Apple Reminders for `RELATED=END`.
      Verify actual firing times separately from labels. Check a device
      reporting `GMT+8` where [zone inference](../lib/infrastructure/caldav/device_time_zone.dart)
      could choose Hong Kong for Perth. Keep valid dates even if a client
      prefers equal start and due values.

## Verification

- [ ] Update [fake server](../test/support/fake_caldav_server.dart) and
      [discovery fixtures](../test/infrastructure/caldav/caldav_discovery_service_test.dart)
      with realistic hrefs, property statuses, partial failures and redirects.
      Use a test transport or local TLS for authenticated requests.
- [ ] Replace [date expectations](../test/infrastructure/caldav/caldav_compliance_test.dart#L308)
      that accept equal starts and dues, URL assertions based on UIDs and the
      [cache expectation](../test/infrastructure/local_database/sqlite_repositories_test.dart#L579)
      that favours a stale synced row despite a changed ETag.
- [ ] Extend [sync integration tests](../test/features/tasks/application/task_sync_service_integration_test.dart)
      with interrupted uploads, concurrent edits, rejected deletes, offline
      restarts and server-normalised data. Check the server copy and SQLite.
- [ ] Round-trip sanitised fixtures from Betterbird, Thunderbird, Apple
      Reminders and Nextcloud. Compare the original data, the PUT and the
      reloaded copy after a single edit.
- [ ] Verify discovery, create, edit, complete, reopen, move and delete in
      isolated Radicale, Baïkal and Nextcloud accounts. Record server versions
      and results separately from the existing read-only smoke test.
- [ ] At each phase boundary run `flutter analyze` and `flutter test`. Update
      the [architecture notes](../docs/ARCHITECTURE.md#caldav-serialization-rules)
      as behaviour changes and record which live checks remain outstanding.

## Done

Earlier write-side review, retained as implementation history. The open
checklists above cover remaining cases, especially C06–C08, C13–C18 and
R01, R09 and R18. The last entry supersedes the earlier UTC-only policy.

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

## Checked, not a bug

- **A task made all-day in Betterbird vanishes from Betterbird (and iOS
  Reminders).** Concluded to be a Betterbird bug: adding a task there and then
  making it all day (tomorrow) makes it disappear. Orlin never wrote to the task;
  its cached copy was `synced` with the server's own etag and Betterbird's
  `LAST-MODIFIED`, containing `DTSTART;VALUE=DATE` and no `DUE`. Orlin shows it
  (as "Due: None") because it models `DUE` only. Not an Orlin issue; nothing to
  fix here. If it matters later, the related decision is whether Orlin should
  show start dates (see R17).
