# CalDAV compliance

**Review baseline — 15 December 2026, `19d6589`.** Orlin Tasks v1 reads and
writes VTODO resources across multiple CalDAV accounts. This review covered
the client, its offline cache and the changes it sends back to the server.
176 targeted tests passed locally. Live servers and other clients still need
verification.

The [RFC checklist](#rfc-checklist) has 23 findings. The separate
[data-loss and interoperability checklist](#data-loss-and-interoperability)
has 20 risks. P0 covers credential exposure and potential data loss, P1 covers
incorrect behaviour, and P2 covers remaining features and compatibility.
Priority reflects the impact on users, independently of the RFC requirement.

## Work order

| Phase | Work | Items |
| --- | --- | --- |
| 1 | Protect credentials, server data and pending edits | C01–C05, R01–R07 |
| 2 | Preserve VTODO data through edits and uploads | C06–C12, R08–R11, R16, R20 |
| 3 | Correct reminders and time zones | C13–C18 |
| 4 | Improve WebDAV, discovery and recovery | C19–C22, R12–R15, R19 |
| 5 | Complete attachment support and client checks | C23, R17–R18 |
| 6 | Verify cross-client behaviour and remaining compliance gaps | [6A recurring tasks](#batch-6a-recurring-tasks), [6B time zones](#batch-6b-time-zones), [6C Reminders comparison](#batch-6c-reminders-comparison), [6D Reminders completion](#batch-6d-reminders-completion), [6E editing the returned series](#batch-6e-editing-the-returned-series), [6F verifying a repaired repeat](#batch-6f-verifying-a-repaired-repeat), [6G recovering a blocked rename](#batch-6g-recovering-a-blocked-rename), [6H recovering repeat details](#batch-6h-recovering-repeat-details), [6I reverting blocked details](#batch-6i-reverting-blocked-details), [6J UTC timed exceptions](#batch-6j-utc-timed-exceptions), [6K local timed exceptions](#batch-6k-local-timed-exceptions), [6L additional dates](#batch-6l-additional-dates), [6M monthly weekdays](#batch-6m-monthly-weekdays), [6N multiple monthly weekdays](#batch-6n-multiple-monthly-weekdays), [6O monthly calendar days](#batch-6o-monthly-calendar-days), [6P–6R selected months and yearly repeats](#batches-6p-to-6r-selected-months-and-yearly-repeats), [6S–6U daily and weekly filters](#batches-6s-to-6u-daily-and-weekly-filters), [6V–6X times and week numbers](#batches-6v-to-6x-missing-times-multiple-times-and-week-numbers), [6Y–6AA time positions and filtered weeks](#batches-6y-to-6aa-time-positions-and-filtered-weeks), R18, R20 |

Phase 1 also covered C09, C19, C22 and R14. Batch 2A completed the local
checks for C06–C08 and Batch 2B covered C10 and R08. Batch 2C addresses
R20 following the [completion checks](#repeat-compatibility). Batch 2D
covers C11 and C12. Batch 2E covers R09–R11 and R16. Batch 3A covers
C13 and C14. Batch 3B covers C15 and C16. Batch 3C covers C17 and C18.
Batch 4A covers C20, 4B covers R13, 4C covers R12, 4D covers C21,
4E covers R15 and 4F covers R19. Batch 5A covers reading and preserving
attachments. Batch 5B continues C23 with downloads and saving files.
Batch 5C covers R17 and Batch 5D covers zone selection and local alarm
checks for R18. [Test these together](#phase-5-device-checks).
Batch 6A revisits D02 and D05 with [two focused checks](#batch-6a-recurring-tasks).
Batch 6B checks [time zones and offline travel](#batch-6b-time-zones).
Batch 6C compares [how clients handle a completed first occurrence](#batch-6c-reminders-comparison).
Batch 6D checks [which occurrence Reminders completes](#batch-6d-reminders-completion).
Batch 6E checks [which returned series Orlin can safely edit](#batch-6e-editing-the-returned-series).
Batch 6F checks [what the server saved after a rename](#batch-6f-verifying-a-repaired-repeat).
Batch 6G checks [how a blocked rename recovers after a server correction](#batch-6g-recovering-a-blocked-rename).
Batch 6H checks [notes, priority and further server edits during recovery](#batch-6h-recovering-repeat-details).
Batch 6I checks [undoing all blocked edits](#batch-6i-reverting-blocked-details).
Batch 6J checks [UTC repeats with exclusions and completed overrides](#batch-6j-utc-timed-exceptions).
Batch 6K checks [floating and named-zone repeats across daylight saving and travel](#batch-6k-local-timed-exceptions).
Batch 6L checks [extra dates on repeating tasks](#batch-6l-additional-dates).
Batch 6M checks [monthly repeats such as the third Monday](#batch-6m-monthly-weekdays).
Batch 6N checks [several weekdays in one month](#batch-6n-multiple-monthly-weekdays).
Batch 6O checks [monthly calendar days](#batch-6o-monthly-calendar-days).
Batches 6P to 6R check [selected months and yearly repeats](#batches-6p-to-6r-selected-months-and-yearly-repeats).
Batches 6S to 6U check [daily and weekly filters](#batches-6s-to-6u-daily-and-weekly-filters).
Batches 6V to 6X check [missing times, multiple times and week numbers](#batches-6v-to-6x-missing-times-multiple-times-and-week-numbers).
Batches 6Y to 6AA check [time positions and filtered weeks](#batches-6y-to-6aa-time-positions-and-filtered-weeks).

For each remaining change, reproduce the case in a regression test,
verify the fix and record the test or evidence beside the item before ticking
it. Keep the existing server identifiers and queued edits through upgrades.
Server-only requirements, calendar creation, scheduling and optional
`sync-collection` support are outside this review.

## RFC checklist

Line numbers refer to the [CalDAV service](../lib/infrastructure/caldav/caldav_discovery_service.dart)
at the review baseline unless a different file is named.

### P0 — Security and data integrity

- [x] **C01 — Protect credentials on every request.** Validate the HTTPS
      origin and reject embedded credentials on both newly resolved and
      cached URLs before attaching credentials. Lines 133, 1072–1076,
      1228–1234, 1282–1342. [CalDAV §11](https://www.rfc-editor.org/rfc/rfc4791.html#section-11),
      [HTTP §4.2.4](https://www.rfc-editor.org/rfc/rfc9110.html#section-4.2.4)
      and [§11.5](https://www.rfc-editor.org/rfc/rfc9110.html#section-11.5).
      **Verified** [Request tests][request] rejected HTTP, changed hosts or ports,
      URL credentials and stale cached targets before sending.
- [x] **C02 — Read each result in a Multi-Status response.** Match namespaces
      and parent elements, check resource and property statuses and ignore
      unrelated extensions. A failed REPORT entry must leave the cached list,
      tasks and sync token intact. Test a mixed success/failure response, a
      missing optional property and a genuinely empty result. Lines 114–194,
      1282–1441. [WebDAV §13](https://www.rfc-editor.org/rfc/rfc4918.html#section-13)
      and [§17](https://www.rfc-editor.org/rfc/rfc4918.html#section-17).
      **Verified** [Parser tests][dav] and [SQLite sync tests][sync] cover empty
      and mixed reports, optional 404s, unrelated namespaces and unchanged cache
      markers on error.
- [x] **C03 — Verify list edits before marking them synced.** A PROPPATCH
      returning HTTP 207 can contain a 403 and a dependent 424. Check every
      requested property. Keep the edit pending on failure or malformed XML.
      Lines 1021–1045, 1885–1932. [WebDAV §9.2](https://www.rfc-editor.org/rfc/rfc4918.html#section-9.2)
      and [§8.2](https://www.rfc-editor.org/rfc/rfc4918.html#section-8.2).
      **Verified** [List sync tests][sync] keep rejected, incomplete and malformed
      updates queued. A successful retry clears the pending flag.
- [x] **C04 — Keep nested component fields separate.** Read the task's UID
      and description independently of any child `VLOCATION`. Preserve both
      UIDs and the entire child on edits. Lines 196–258, 1699–1738.
      [CalDAV §5.3.2.1](https://www.rfc-editor.org/rfc/rfc4791.html#section-5.3.2.1),
      [RFC 9073 §7.2](https://www.rfc-editor.org/rfc/rfc9073.html#section-7.2).
      **Verified** [Component tests][components] round-trip nested locations and
      alarms and block malformed data or a mismatched cached UID.
- [x] **C05 — Create tasks under the selected collection.** Resolving a
      filename against a URL without a trailing slash replaces the last path
      segment. Verify both `/home/tasks` and `/home/tasks/` produce a child of
      `/home/tasks/`, including encoded paths. Lines 840–842.
      [CalDAV §5.3.2](https://www.rfc-editor.org/rfc/rfc4791.html#section-5.3.2).
      **Verified** [Create tests][request] verify the encoded destination and
      `If-None-Match` for both URL forms.

### P1 — VTODO properties and recurrence

- [x] **C06 — Require a start for a repeat.** The writer refuses an
      unanchored rule, keeps valid start-only tasks without a deadline and
      lets other tasks sync. The picker proposes a deadline for new repeats
      for [client compatibility](#repeat-compatibility). The writer derives
      an earlier start when needed.
      [Serialization tests](../test/infrastructure/caldav/caldav_compliance_test.dart),
      [sync tests][sync] and [picker tests][widget] cover first save and repair.
      [RFC 5545 §3.8.2.4](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.2.4).
- [x] **C07 — Require DUE to follow DTSTART strictly.** The
      [writer](../lib/infrastructure/caldav/icalendar_schedule.dart) preserves
      compatible starts and keeps the deadline fixed. [Calendar tests](../test/infrastructure/caldav/caldav_compliance_test.dart)
      cover equal, reversed and mixed values, leap days, different zones and
      clock changes. [Upload tests](../test/infrastructure/caldav/caldav_etag_test.dart)
      check that a repair cannot silently move a start-relative alarm or exception.
      [RFC 5545 §3.8.2.3](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.2.3).
- [x] **C08 — Derive recurrence rules from the actual start.** The
      [rule tests](../test/infrastructure/caldav/recurrence_rule_test.dart)
      cover reordered parts, `FREQ` first, removal of clock selectors from
      DATE rules and all four start forms for `UNTIL`. [Picker tests][widget]
      check weekday defaults and end dates in the start zone. Adding a deadline
      or changing weekly days also checks the start against the chosen days.
      [Sync tests][sync]
      check that a rejected rule leaves other queued tasks free to upload.
      [RFC 5545 §3.3.10](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.10),
      [verified erratum 4414](https://www.rfc-editor.org/rfc/inline-errata/rfc5545.html).
- [x] **C09 — Write task properties before child components.** Round-trip
      `CATEGORIES`, `SEQUENCE` and an extension property alongside a reminder.
      Verify all properties precede the first `BEGIN:VALARM`. Lines 1491–1496.
      [RFC 5545 §3.6.2](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.6.2).
      **Verified** [Component tests][components] retain categories, sequence and
      extension properties ahead of the first child.
- [x] **C10 — Parse quoted parameters and escaped text correctly.**
      [Text tests](../test/infrastructure/caldav/icalendar_text_test.dart)
      cover quoted delimiters, caret escapes, literal backslashes followed
      by `n`, mixed line endings and control characters. [Component tests][components]
      check the uploaded text and cached values after a Betterbird edit.
      [Upload tests](../test/infrastructure/caldav/caldav_etag_test.dart)
      verify that unsupported controls cannot reach the server.
      [RFC 5545 §3.1](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.1),
      [§3.3.11](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.11)
      and [RFC 6868 §3](https://www.rfc-editor.org/rfc/rfc6868.html#section-3).
- [x] **C11 — Separate task identity from resource naming.** New tasks and
      duplicates use [random UUIDs](../lib/features/tasks/domain/task_identity.dart)
      and independent opaque filenames. Existing UIDs and hrefs stay intact.
      [Filename tests](../test/infrastructure/caldav/caldav_resource_id_test.dart)
      cover legacy queues and shared occurrence history. [Retry tests](../test/features/tasks/application/task_sync_service_integration_test.dart)
      check both sides of an interrupted create across a SQLite restart.
      [RFC 7986 §5.3](https://www.rfc-editor.org/rfc/rfc7986.html#section-5.3),
      [CalDAV §11](https://www.rfc-editor.org/rfc/rfc4791.html#section-11).
- [x] **C12 — Keep revision timestamps consistent.** Stored tasks without
      `METHOD` use the saved edit time for both `DTSTAMP` and `LAST-MODIFIED`.
      [Revision tests](../test/infrastructure/caldav/caldav_revision_test.dart)
      cover delayed writes, original creation time and the fallback to
      `DTSTAMP` before `CREATED`. [Cache tests][cache] verify a stale
      REPORT cannot immediately remove a newly uploaded task.
      [RFC 5545 §3.8.7.2](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.7.2).

### P1 — Reminders and time zones

- [x] **C13 — Respect alarm actions.** Only a direct DISPLAY alarm can
      supply Orlin's editable reminder. [Round-trip tests](../test/infrastructure/caldav/icalendar_alarm_action_test.dart)
      retain EMAIL, AUDIO and unknown actions across edits and removal.
      [Cache tests](../test/infrastructure/local_database/caldav_description_repair_test.dart)
      and [notification tests](../test/features/tasks/application/caldav_account_isolation_test.dart)
      cover existing tasks, conflict drafts and pending device alerts.
      [RFC 5545 §3.8.6.1](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.6.1),
      [CalDAV §8.6](https://www.rfc-editor.org/rfc/rfc4791.html#section-8.6).
- [x] **C14 — Keep every relative alarm valid when dates change.**
      [Write tests](../test/infrastructure/caldav/caldav_etag_test.dart)
      check START against `DTSTART` and END against `DUE` or `DTSTART` plus
      `DURATION`. Clearing a one-off deadline preserves each affected alarm
      at its original instant where possible. [Sync tests][sync] verify an
      unresolved alarm blocks its own move before the server changes, leaves
      the edit available for retry and allows another task to sync.
      [RFC 5545 §3.8.6.3](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.6.3).
- [x] **C15 — Anchor date-only alarms at configured midnight.** A `PT0S`
      alarm for 16 December 2026 in Perth resolves to 16:00 UTC on
      15 December. [Schedule tests](../test/infrastructure/caldav/icalendar_schedule_preservation_test.dart)
      cover UTC fallback, daylight saving, exclusions and repeat completion.
      [Cache tests](../test/infrastructure/local_database/caldav_description_repair_test.dart)
      cover upgrades, device zone changes and pending edits.
      [RFC 5545 §3.8.6.3](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.6.3).
- [x] **C16 — Write valid durations with zero minutes.** For 3,605 seconds
      the writer emits `PT1H0M5S` or `-PT1H0M5S` according to the sign.
      [Write tests](../test/infrastructure/caldav/caldav_compliance_test.dart)
      cover both signs and zero. [Import tests](../test/infrastructure/caldav/caldav_discovery_service_test.dart)
      retain support for `PT80172S`.
      [RFC 5545 §3.3.6](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.6).
- [x] **C17 — Use embedded VTIMEZONE definitions.** The
      [calendar resolver](../lib/infrastructure/caldav/icalendar_observances.dart)
      uses the resource's own offsets and transition rules. A missing or
      unsupported zone no longer silently takes the device offset.
      [Loopback tests](../test/infrastructure/caldav/icalendar_embedded_zone_test.dart)
      cover a second Orlin client, offset overrides, missing and repeated
      hours, RDATE, finite observances and reminders across clock changes.
      [Cache tests](../test/infrastructure/local_database/caldav_description_repair_test.dart)
      cover existing deadlines, reminders and pending edits. E06 remains
      open for an independent client.
      [RFC 5545 §3.2.19](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.2.19)
      and [§3.3.5](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.5).
- [x] **C18 — Cover the full recurrence lifetime.** The
      [zone writer](../lib/infrastructure/caldav/icalendar_timezone.dart)
      adds annual observances after the explicit transitions for stable
      seasonal patterns. [Write tests](../test/infrastructure/caldav/caldav_compliance_test.dart)
      cover both long and indefinite repeats. [Read-back tests](../test/infrastructure/caldav/icalendar_future_zone_test.dart)
      verify summer and winter offsets under an unfamiliar ID through 2400.
      Future offsets assume present seasonal rules continue. E07 remains
      open for independent verification.
      [RFC 5545 §3.6.5](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.6.5).

### P1 and P2 — WebDAV and client capabilities

- [x] **C19 · P1 — Decode XML from bytes.** The HTTP library can interpret
      XML without a charset as Latin-1. Test UTF-8 without a charset and
      UTF-16 with a byte order mark. Check list names, task text and UIDs
      containing accents and emoji. Lines 627, 691, 726, 800, 1200.
      [WebDAV §19](https://www.rfc-editor.org/rfc/rfc4918.html#section-19).
      **Verified** [XML tests][dav] cover UTF-8, both UTF-16 byte orders, declared
      charsets, emoji and invalid input.
- [x] **C20 · P1 — Suspend automatic retries after HTTP 507.** Batch 4A
      keeps the original task or list operation in SQLite. Startup,
      periodic refresh and automatic pushes skip it until **Sync now** or
      **Retry**. Unrelated changes can still sync. [Request tests][request]
      cover direct and nested storage failures. [Sync tests][sync] cover
      edits, creates, deletes, moves, list metadata and restart.
      [Widget tests][widget] cover retry intent and hidden deletes.
      [WebDAV §11.5](https://www.rfc-editor.org/rfc/rfc4918.html#section-11.5).
- [x] **C21 · P1 — Support Digest authentication and validate Basic input.**
      Batch 4D [authentication tests](../test/infrastructure/caldav/caldav_authentication_test.dart)
      cover a Digest-only challenge, a rejected password, conditional PUT
      bytes, redirects and a late challenge after timeout. Reject username
      colons and control characters in either credential before sending.
      Preserve colons in passwords.
      [WebDAV §20.1](https://www.rfc-editor.org/rfc/rfc4918.html#section-20.1),
      [RFC 7616 §3.4](https://www.rfc-editor.org/rfc/rfc7616.html#section-3.4),
      [RFC 7617 §2](https://www.rfc-editor.org/rfc/rfc7617.html#section-2).
- [x] **C22 · P1 — Follow discovery redirects safely.** Test an explicit
      `/.well-known/caldav` URL returning 301, 303 or 307. Discover the
      principal at the resulting endpoint. Stop loops and apply C01 at
      every hop. Lines 580–629, 1228–1235.
      [RFC 6764 §§5–6](https://www.rfc-editor.org/rfc/rfc6764.html#section-5).
      **Verified** [Discovery tests][request] cover 301, 302, 303, 307 and 308,
      rejected origins, loops and the five-redirect limit.
- [ ] **C23 · P2 — Support task attachments.**
      [CalDAV §8.5](https://www.rfc-editor.org/rfc/rfc4791.html#section-8.5)
      and [iCalendar §3.8.1.1](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.1.1).
  - [x] **5A** Read [inline binary and linked files](../test/infrastructure/caldav/icalendar_attachments_test.dart)
        from the selected VTODO. List files and preview small UTF-8 plain
        text offline. Keep [repeated properties, alarms and exceptions][components]
        through edits. Detect attachments missing from a [verification GET][etag]
        and retain the [local copy for review after restart][sync].
  - [x] **5B** [Save inline files](../lib/features/tasks/application/attachment_transfer.dart)
        and explicitly [download HTTP and HTTPS references](../lib/infrastructure/attachments/http_attachment_downloader.dart).
        No automatic requests. Tests cover transfer limits, cancellation,
        unsafe filenames, redirects and credential isolation.
  - [ ] Verify the [system save dialog](#phase-5-device-checks) on each
        supported platform.

## Data-loss and interoperability

These items track behaviour that can affect users even when the wire format
is valid. RFC links here explain the relevant data model or recommendation.

### P0 — Protect server and local changes

- [x] **R01 — Retain recurring task overrides.** Preserve every
      `RECURRENCE-ID`, including an override preceding the master.
      Handle an override-only resource without fabricating a master.
      See [component parsing](../lib/infrastructure/caldav/icalendar_rules.dart)
      and [CalDAV §4.1](https://www.rfc-editor.org/rfc/rfc4791.html#section-4.1).
      **Verified** [Round-trip tests][components] and [cache upgrades][cache]
      cover both master positions, override-only data and edits queued by the old
      parser.
- [x] **R02 — Keep the calendar data and strong ETag together.** After PUT,
      store the exact submitted body with a strong response tag. Otherwise
      reconcile the complete server copy and its tag before further edits.
      Test server normalisation, weak or missing tags, a concurrent edit and
      failed retrieval. Never fall back to an unguarded update or delete.
      See [PUT handling](../lib/infrastructure/caldav/caldav_discovery_service.dart)
      and [CalDAV §5.3.4](https://www.rfc-editor.org/rfc/rfc4791.html#section-5.3.4).
      **Verified** [Validator tests][etag] check the uploaded bytes, full GET
      reconciliation, concurrent changes and refused unconditional writes.
- [x] **R03 — Refresh a clean task when its ETag changes.** An older or
      omitted server modification time can hide a real change. Test clock skew,
      a missing `LAST-MODIFIED` and the next sync with an unchanged collection
      token. Protect local pending changes.
      See [snapshot comparison](../lib/features/tasks/data/sqlite_task_repository.dart)
      and [CalDAV §8.2.1.3](https://www.rfc-editor.org/rfc/rfc4791.html#section-8.2.1.3).
      **Verified** [Sync tests][sync] and [snapshot tests][cache] cover changed
      tags with older or missing timestamps, unchanged tokens and queued changes.
- [x] **R04 — Move the server resource when changing lists.** Both bulk
      and detail edits queue a same-account MOVE. Verify the destination URL
      and ETag, and protect the source on a collision or failed move.
      [WebDAV §9.9](https://www.rfc-editor.org/rfc/rfc4918.html#section-9.9).
      **Verified** [Move tests][sync] verify a second client sees the destination,
      check the new ETag and cover collisions, aliases, offline creation,
      failed requests and interruption after the server accepted the move.
      The same suite now covers persistent MOVE 404/405, conditional copies,
      concurrent edits and interrupted deletes. [Calendar comparison tests](../test/infrastructure/caldav/icalendar_move_test.dart)
      and [SQLite tests][cache] cover content verification and resuming a copy.
- [x] **R05 — Retain both versions of a conflict.** Store the unsent local
      draft and server copy in the same [snapshot transaction](../lib/features/tasks/data/sqlite_task_repository.dart).
      Retain the draft through subsequent refreshes until the user chooses
      or a fresh server copy confirms the full pending update.
      **Verified** [Conflict tests][sync] simulate a failed snapshot, restart and
      both resolution choices. [Matching updates](../test/infrastructure/caldav/caldav_task_match_test.dart)
      cover empty notes, completion timestamps and recurrence identity.
      The [detail test][widget] checks comparison and
      deferral.
- [x] **R06 — Keep edits made during an upload.** Pause a create or update,
      edit the same task, then complete the older request. Apply the returned
      identity and tag without replacing the newer edit. Test interruption
      during [local ID replacement](../lib/features/tasks/data/sqlite_task_repository.dart)
      and verify the replacement is atomic and retrying creates no duplicate.
      **Verified** [Upload tests][sync] edit a draft and an existing task during
      PUT, interrupt the SQLite ID replacement and retry without creating a second
      object.
- [x] **R07 — Isolate accounts sharing a URL.** Include the account in the
      [database keys](../lib/infrastructure/local_database/app_database.dart).
      Test two accounts with identical hrefs. Syncing, editing or removing one
      must leave the other's data intact. Verify existing caches and queues
      survive the key migration.
      **Verified** [Account tests][scope] cover identical URLs and UIDs,
      independent edits, removal, key migration, pending reminders and offline queues.
      [Mixed cache tests](../test/infrastructure/local_database/caldav_identity_repair_test.dart)
      cover older clients repopulating the same cache, recovery of pending work,
      repeat opens and rollback when the two copies cannot be merged safely.

### P1 — Preserve information and recover safely

- [x] **R08 — Change only the fields the user edited.** [Sync tests][sync]
      verify that a rename and a later notes edit preserve partial progress,
      language, calendar metadata and extensions in SQLite and on the fake
      server. Completing an untitled task leaves `SUMMARY` absent.
      [Component tests][components] cover blank titles, alternate text,
      parameter preservation, reopening and ambiguous edits.
      [Legacy update tests](../test/infrastructure/caldav/caldav_discovery_service_test.dart)
      check that a missing source is fetched before uploading. The UID and
      strong ETag must match, and the target VTODO must be unambiguous.
      [Cache tests](../test/infrastructure/local_database/caldav_description_repair_test.dart)
      cover the one-time repair of confirmed damaged descriptions.
- [x] **R09 — Preserve time semantics through unrelated edits.** The
      [schedule tests](../test/infrastructure/caldav/icalendar_schedule_preservation_test.dart)
      check floating, UTC, Sydney and all-day series with Perth configured.
      Notes edits retain the original start even when excluded, including
      a Sydney start or deadline in the missing daylight-saving hour.
      See [RFC 5545 §3.3.5](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.5)
      and [§3.8.5.1](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.5.1).
- [x] **R10 — Protect advanced repeat rules.** [Picker tests][widget]
      verify that saving **Custom repeat** keeps imported `BYMONTHDAY`,
      ordinal `BYDAY` and `BYSETPOS` rules. Replacing or removing one needs
      explicit confirmation. An unchanged end day keeps its timed cutoff.
- [x] **R11 — Carry source data through removed-list recovery.**
      [Recovery tests](../test/features/tasks/application/task_list_removal_service_test.dart)
      cover rollback, UID collisions, pending moves and reminders.
      [Sync tests][sync] verify the recovered master, override, time zone,
      alarms, exclusions and extensions after a failed PUT, restart and
      retry. If a server strips data, both copies stay available for review.
- [x] **R12 — Classify server failures accurately.** Batch 4C
      [request tests][etag] distinguish failed authentication, denied access,
      invalid data, UID collisions, size limits, locked resources, generic
      refusals and stale ETags. [Sync tests][sync] cover restart, manual
      retry, unrelated edits and late list acknowledgements. The
      [task detail test][widget] checks the saved reason and retry action.
      [CalDAV §5.3.2.1](https://www.rfc-editor.org/rfc/rfc4791.html#section-5.3.2.1).
      [Transport tests][request] cover HTTP 408, 429, transient
      5xx responses, insufficient storage (C20) and stalled requests.
      [Batch 6BA](#6ba--server-verification) distinguishes a denied PUT
      or DELETE reported as 404 from a missing resource.
      A disconnect before the first PROPFIND or REPORT response headers
      allows one retry within the original deadline. A [TLS handshake
      failure](#6ba--server-verification) stops discovery without a retry.
      Transport failures never trigger an immediate replay of a write.
      On 26 December 2026, two Windows launches followed by **Sync now**
      completed across all three accounts with zero warnings. Neither run
      needed a retry. The transport tests cover the disconnect itself.
- [x] **R13 — Keep delete intent through retries.** [Sync tests][sync]
      cover HTTP 405, 507 and 202 across restart and manual retry, including
      server edits that require review. The original conditional DELETE
      stays queued until confirmed. [Request tests][etag] cover the one
      verification GET after 202 or 404 and [cache tests][cache] protect a newer
      local row from a delayed acknowledgement.
      [Batch 6AR](#batch-6ar-single-task-deletion) also checks which
      revision the person confirmed before queuing a deletion.
      Batch 6AT also checks for unfinished moves before sending a queued
      deletion, including a retry of a deletion saved by an older version.
      [HTTP §9.3.5](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.3.5).
- [x] **R14 — Detect an unauthenticated principal.** A 207 with
      `DAV:unauthenticated` must fail setup and [reconnection](../lib/app/startup/startup_content.dart#L2577)
      without replacing working credentials. Test a missing optional principal
      property separately. [RFC 5397 §3](https://www.rfc-editor.org/rfc/rfc5397.html#section-3).
      **Verified** [Setup][setup] and [reconnect][widget] tests protect
      credentials on an unauthenticated 207. [Discovery tests][request] allow a
      missing optional principal.
- [x] **R15 — Discover all task collections.** Batch 4E
      [discovery tests](../test/infrastructure/caldav/caldav_home_discovery_test.dart)
      cover multiple and overlapping homes, a calendar at the home URL,
      nested ordinary folders, cycles, unsafe URLs and the 64-request limit.
      Failure on a second home preserves the previous snapshot.
      [CalDAV §6.2.1](https://www.rfc-editor.org/rfc/rfc4791.html#section-6.2.1).
      [Sync tests](../test/features/tasks/application/task_sync_service_test.dart)
      and [UI tests][widget] cover inconsistent IDs, missing lists, direct
      verification and suppression of cleanup during partial or background sync.
- [x] **R16 — Preserve updated VTODO values.** [Sync tests][sync]
      round-trip `PENDING`, `FAILED` and standalone `DURATION` through
      a notes edit and restart. Adding `DUE` removes `DURATION`.
      [Upgrade tests](../test/infrastructure/local_database/caldav_description_repair_test.dart)
      check existing rows, queued edits and both sides of a saved conflict.
      [RFC 10051 §§11.1–11.2](https://www.rfc-editor.org/rfc/rfc10051.html#section-11).
- [x] **R19 — Keep sensitive data out of logs.** Batch 4F
      [sync tests][sync] inspect the original log records and copied text.
      [Redaction tests](../test/core/logging/app_logger_test.dart) cover
      credentials, paths, UIDs, ETags, XML, folded calendar data and errors.
      Keep method, status and timing. Clear older on-device files with
      **Settings → About → Clear logs**.
- [ ] **R20 — Complete one occurrence of a repeating task.** Batch 2C
      [advances the series](../lib/features/tasks/application/task_completion.dart)
      and saves completed history in one local transaction. The
      [reader and writer](../lib/infrastructure/caldav/icalendar_occurrences.dart)
      preserve exclusions and completed overrides for all-day, UTC, floating
      and named-zone repeats with matching time bases. See
      [schedule tests](../test/features/tasks/domain/recurrence_step_test.dart),
      [offline checks](../test/features/tasks/application/task_completion_test.dart)
      and [sync retries](../test/features/tasks/application/task_sync_service_integration_test.dart).
      The [device checks](#repeat-compatibility) confirmed the count limit
      and weekly, monthly and yearly advances. [Batch 6A](#batch-6a-recurring-tasks)
      covers D02 and D05 locally. [Batch 6C](#batch-6c-reminders-comparison)
      verifies H01 locally. Orlin and Betterbird agreed on all four first
      open deadlines. Reminders showed the original deadline for H06–H08.
      [Batch 6D](#batch-6d-reminders-completion) confirmed that Reminders
      recorded an excluded deadline as completed on H10.
      [Batch 6E](#batch-6e-editing-the-returned-series) verified that Orlin
      can finish the returned H10 locally. [Batch 6F](#batch-6f-verifying-a-repaired-repeat)
      covers a server reverting the corrected start. [Batch 6G](#batch-6g-recovering-a-blocked-rename)
      covers a later correction by another client.
      [Batch 6H](#batch-6h-recovering-repeat-details) preserves other edits
      during review and retry. [Batch 6I](#batch-6i-reverting-blocked-details)
      clears a fully reverted edit after a fresh read.
      [Batch 6J](#batch-6j-utc-timed-exceptions) covers timed UTC exceptions.
      [Batch 6K](#batch-6k-local-timed-exceptions) covers floating and named-zone
      exceptions locally. [Batch 6L](#batch-6l-additional-dates) covers
      additional starts supplied by `RDATE` alongside a supported rule.
      [Batch 6M](#batch-6m-monthly-weekdays) covers monthly rules that
      choose one weekday by position and preserves one-time UTC alarms.
      [Batch 6N](#batch-6n-multiple-monthly-weekdays) covers multiple
      matching weekdays, including more than one position per month.
      [Batch 6O](#batch-6o-monthly-calendar-days) covers signed lists
      of month days, including intersections with weekday rules.
      [Batches 6P to 6R](#batches-6p-to-6r-selected-months-and-yearly-repeats)
      cover selected months, positions across a year and numbered year days.
      [Batches 6S to 6U](#batches-6s-to-6u-daily-and-weekly-filters)
      cover filtered daily and weekly repeats and positions within a week.
      [Batches 6V to 6X](#batches-6v-to-6x-missing-times-multiple-times-and-week-numbers)
      cover daylight saving gaps, clock selectors and numbered weeks.
      [Batches 6Y to 6AA](#batches-6y-to-6aa-time-positions-and-filtered-weeks)
      rank individual starts across dates and filter numbered weeks by
      month and month day.
      [Batches 6AB to 6AD](#batches-6ab-to-6ad) cover rechecking missing
      uploads, explicit repeat dates and positions across a clock change.
      [Batches 6AE to 6AG](#batches-6ae-to-6ag) cover repeated local times,
      reminder triggers and task details returned after an edit.
      [Batches 6AH to 6AJ](#batches-6ah-to-6aj) check alarm details,
      explicit starts and the time basis of recurring deadlines.
      [Batches 6AN and 6AO](#batches-6an-and-6ao) check a repeat whose
      start and deadline use different time zones.
      [Batches 6AP and 6AQ](#batches-6ap-and-6aq) also cover UTC paired
      with a named zone and a first occurrence excluded by `EXDATE`.
      [Batch 6AS](#batch-6as-start-relative-reminders) preserves a timed
      start-relative alarm. [Batch 6AU](#batch-6au-all-day-start-reminders)
      extends this to all-day repeats with the same span in calendar days.
      [Batch 6AW](#batch-6aw-offline-sync-checks) verifies replay after a
      SQLite restart.
      [Batch 6AX](#6ax--recurrence-completion) reproduces H07's changed
      deadline locally. Which client changed the dates remains unknown.

### P2 — Cross-client behaviour

- [x] **R17 — Distinguish a start from a deadline.** Batch 5C shows
      [imported starts and calculated deadlines](../lib/infrastructure/caldav/icalendar_task_schedule.dart)
      in details and comparison. [All-day and timed tests](../test/infrastructure/caldav/icalendar_task_schedule_test.dart)
      retain `DTSTART` and `DURATION` through a rename and verification GET.
      G03–G05 cover the [manual round trip](#phase-5-device-checks).
- [ ] **R18 — Check reminder labels and inferred zone names.** Compare
      Betterbird's “Custom” label with Apple Reminders for `RELATED=END`.
      Verify actual firing times separately from labels. Batch 5D
      [matches full identifiers and fixed offsets](../lib/infrastructure/caldav/device_time_zone.dart).
      Local tests cover `GMT+8`, Windows and seasonal names, and a timed
      repeat with an alert 15 minutes before its due time.
      [DR01](#6ay--reminders-and-attachments) confirms delivery in Apple
      Reminders and an unchanged schedule in Orlin after the rename.
      The [device comparison](#phase-5-device-checks) remains open.

[request]: ../test/infrastructure/caldav/caldav_request_safety_test.dart
[dav]: ../test/infrastructure/caldav/dav_multistatus_test.dart
[components]: ../test/infrastructure/caldav/icalendar_component_preservation_test.dart
[etag]: ../test/infrastructure/caldav/caldav_etag_test.dart
[sync]: ../test/features/tasks/application/task_sync_service_integration_test.dart
[cache]: ../test/infrastructure/local_database/sqlite_repositories_test.dart
[scope]: ../test/features/tasks/application/caldav_account_isolation_test.dart
[setup]: ../test/features/account_setup/application/account_setup_controller_test.dart
[widget]: ../test/widget_test.dart

## Verification

**Phase 1 · 15 December 2026** — `flutter analyze --no-pub` found no issues.
`flutter test --no-pub` passed 633 tests and skipped the opt-in live CalDAV
smoke test. The suite used synthetic calendars, temporary SQLite databases
and a local WebDAV test server. No live accounts were changed.

**Batches 2A, 2B and the repeat picker · 17 December 2026** —
`flutter analyze --no-pub` found no issues. `flutter test --no-pub` passed
804 tests with the live CalDAV smoke test disabled. Coverage includes
calendar output, start-only imports, offline edits, bulk clearing and the
compact picker at 200% text size. The [device checks](#repeat-compatibility)
remain open for the revised picker.

**Batch 2C · 17 December 2026** — `flutter analyze --no-pub` found no issues.
`flutter test --no-pub` passed 846 tests. The opt-in live CalDAV test was
skipped. Synthetic C01–C03 cases cover separate history, a completed
override with an exclusion, and completing a daily repeat in Orlin.
The local server tests include lost replies to both uploads and a real
edit between retries. SQLite and widget tests cover restart, rollback,
stale clicks, the list and detail checkboxes, and stopping at the last
occurrence. The updated build still needs the device checks below.

**Batch 2C follow-up · 18 December 2026** — `flutter analyze --no-pub`
found no issues. `flutter test --no-pub` passed 858 tests with the live
CalDAV check disabled.

- [D02 rename](../test/infrastructure/caldav/icalendar_component_preservation_test.dart)
  retained the original master, exclusion and completed override in both
  component orders. Orlin still showed the first open deadline of
  18 December after the save and two further reads. The test cannot
  establish how Reminders displays that resource.
- [D05 concurrent completion](../test/features/tasks/application/task_sync_service_integration_test.dart)
  used two independent Orlin caches and a loopback server. Completing the
  same occurrence 25 seconds apart left one active series and one completed
  copy without a conflict. With simulated Reminders writes in either order,
  two distinct history UIDs stayed separate. Repeated syncs created no more
  copies. Reopening a standalone copy left the series intact.
- [D05 alarm checks](../test/infrastructure/caldav/caldav_etag_test.dart)
  cover a client returning identical timed starts and deadlines. A rename
  and the next completion keep the 09:00 deadline, 08:45 reminder and alarm
  metadata. An independent reschedule or a switch to a one-off alarm
  requires review even when the visible deadline is unchanged.

**Batch 2D · 23 December 2026** — `flutter analyze --no-pub` found no
issues. `flutter test --no-pub` passed 872 tests and skipped the opt-in
live CalDAV check. [Widget tests][widget] exercised the editor, quick add
and Duplicate. A loopback server returned a timeout both before and after
storing a create. In each case, restarting from SQLite and retrying left
one synced task and one remote resource. A different body or weak ETag
could not confirm the previous write. Delayed create and update tests
retained the edit time. The [combined device run](#repeat-compatibility)
remains open.

**Batch 2E · 23 December 2026** — `flutter analyze --no-pub` found no
issues. `flutter test --no-pub` passed 902 tests and skipped the opt-in
live CalDAV check. Local tests covered excluded starts, daylight-saving
transitions, custom repeat protection and the cache upgrade. Recovery
after a failed upload and restart produced one complete destination copy.
When the loopback server stripped an extension twice, the draft remained
available for review on both attempts. All three D05 completion scenarios
passed. The [combined device run](#repeat-compatibility) remains open.

**Batch 3A · 23 December 2026** — `flutter analyze --no-pub` found no
issues. `flutter test --no-pub` passed 922 tests and skipped the opt-in
live CalDAV check. Local checks cover mixed alarm actions,
missing anchors, a fixed reminder when a deadline moves, cache upgrades
and the recovery of older edits without source data. Widget tests cover
concurrent reminder changes while Schedule is open and before Undo.
Device delivery remains open in the [combined run](#repeat-compatibility).

**Batch 3B · 23 December 2026** — `flutter analyze --no-pub` found no
issues. `flutter test --no-pub` passed 940 tests and skipped the opt-in
live CalDAV check. Local checks cover Perth midnight, both Sydney clock
changes, cached reminders after a restart, offline completion and duration
formatting. E05 remains open for device delivery.

**Batch 3C · 23 December 2026** — `flutter analyze --no-pub` found no
issues. `flutter test --no-pub` passed 968 tests and skipped the opt-in
live CalDAV check. Local checks cover embedded definitions, concurrent
advances, nominal day alarms, the repeat end day, cache version 7 and
outgoing transitions beyond 2037. E06 and E07 remain open for external
clients.

**Batch 4A · 23 December 2026** — `flutter analyze --no-pub` found no
issues. `flutter test --no-pub` passed 984 tests and skipped the opt-in
live CalDAV check. The local server simulated HTTP 507, including a
failed retry followed by a restart. Tests verified the original method,
destination and conditional headers, continued sync of unrelated tasks
and the Retry action for hidden deletes. There is no need to fill a live
account to test C20.

**Batch 4B · 24 December 2026** — `flutter analyze --no-pub` found no
issues. `flutter test --no-pub` passed 1,030 tests and skipped the opt-in
live CalDAV check. Local server and SQLite tests verified that a refused
or delayed DELETE survives a restart without turning into a PUT. They
also covered a failed retry, an unrelated upload and both conflict choices
after a server edit. A widget test checked that a hidden deletion still
offers **Retry** after an otherwise successful refresh.

**Batches 4C–4F · 24 December 2026** — `flutter analyze --no-pub` found no
issues. `flutter test --no-pub` passed 1,076 tests and skipped the opt-in
live CalDAV check. Local tests covered refused edits and moves, a rename
while retrying a list update, Digest challenges, partial discovery and
private data in diagnostics. The isolated server and device checks remain
open.

**Windows reconnect check · 24 December 2026** — F06–F09 passed. After
reconnecting and restarting, Orlin and Betterbird agreed on both active
lists. The deletion, rename, move and creation cleared the queue without
duplicates. The server returned 404 for MOVE and the copy/delete fallback
succeeded. The reconnect logs showed status and timing without visible
task names, URLs or credentials. The competing-edit case remains open.

- [x] Update [fake server](../test/support/fake_caldav_server.dart) and
      [discovery fixtures](../test/infrastructure/caldav/caldav_discovery_service_test.dart)
      with realistic hrefs, property statuses, partial failures and redirects.
      The test transport maps one HTTPS origin to loopback. [Request tests][request]
      exercise the redirect policy without contacting a live server.
- [x] Replace [date expectations](../test/infrastructure/caldav/caldav_compliance_test.dart)
      that accepted equal starts and deadlines.
- [x] Replace URL assertions based on UIDs. Create tests check the actual
      request path and verify later writes use the confirmed address.
      [Cache tests][cache] expect the changed ETag to win on clean rows.
- [x] Exercise rejected and delayed deletes across restarts in the
      [sync integration tests][sync]. Check the server copy and SQLite.
- [x] Extend [sync integration tests][sync] with an interrupted write
      verification, a concurrent edit, reopening SQLite and a normalised
      server copy. Verify the retry uses the reviewed ETag, preserves the
      attachment and leaves no work for the next sync.
- [ ] Round-trip sanitised fixtures from Betterbird, Thunderbird, Apple
      Reminders and Nextcloud. Compare the original data, the PUT and the
      reloaded copy after a single edit. [Batch 6AV](#batch-6av-client-examples)
      covers synthetic examples. [Batch 6AZ](#6az--client-exports)
      adds the Betterbird H44 export.
- [x] Verify discovery, create, edit, complete, reopen, move and delete in
      isolated Radicale, Baïkal and Nextcloud accounts. Record server versions
      and results [separately](#6ba--server-verification) from the existing
      read-only smoke test.
- [x] During the isolated server run, check a read-only list alongside a
      writable list. Confirm an edit refused on one survives restart, the
      other syncs and **Retry** succeeds once write access is restored.
      [Batch 6BA](#6ba--server-verification) covers all three servers,
      including Digest-only sign-in on Baïkal.
- [ ] Complete the [live server checks](#6ba--server-verification) for
      HTTPS, multiple calendar homes and in-app diagnostics.
- [ ] At each phase boundary run `flutter analyze` and `flutter test`. Update
      the [architecture notes](../docs/ARCHITECTURE.md#caldav-serialization-rules)
      as behaviour changes and record which live checks remain outstanding.

### Task attachments

**Batch 5A · 24 December 2026** — `flutter analyze --no-pub` found no
issues. `flutter test --no-pub` passed 1,089 tests and skipped the opt-in
live CalDAV test. Local checks included the G01 fixture, phone and desktop
layouts, malformed files, repeated properties, and restoring a missing
attachment after a restart.

- [x] Import [G01](../test/fixtures/phase5a-attachments.ics) once into a
      disposable CalDAV task list using Betterbird. Check the stored task
      still has three `ATTACH` properties if the importing client rewrites it.
      Sync Orlin, disconnect and open **G01 Attachment check → Attachments**.
      Expect **3 files**. Preview **Notes.txt** to see “Orlin can read this
      offline.” Check that **Sample.bin** shows 3 bytes. The link should
      show only `files.example.invalid`. It deliberately has no live target.
- [x] Rename G01 offline, restart the existing build, reconnect and sync
      twice. Confirm a single renamed task with the same three attachments
      in Orlin and check the stored calendar object.

On 24 December 2026, Betterbird's editor showed only the link before and
after the rename. Orlin displayed all three files and previewed the text.
Read-only checks of both local caches found one **G01 Renamed** task each.
Both inline payloads and the full link matched the fixture exactly in both
caches. Orlin reported the task as synced with no conflict.

### Phase 5 device checks

**Batches 5B–5D · 24 December 2026** — `flutter analyze --no-pub` found
no issues. `flutter test --no-pub` passed 1,135 tests and skipped the
opt-in live CalDAV test. The Windows x64 debug build succeeded. Tests
used fake pickers, mock servers and a local HTTP listener. Native file
dialogs, alert delivery and live client behaviour require device checks.

**Windows · 25 December 2026** — The tester reported running G01–G06.
Explorer showed Notes.txt (28 bytes) and Sample.bin (3 bytes). The
attachment dialog moved the Save label during a transfer. The follow-up
[layout tests](../test/app/startup/task_attachment_list_test.dart) cover
button positions, feedback and wrapping. After the fix, Flutter analysis
found no issues and 1,137 tests passed. Only the live CalDAV test was
skipped. The desktop and compact previews used a simulated file picker.

The extra rename left two titles starting with G05. A read-only check
of Orlin's cache found one synced task per fixture UID and no conflicts
for G03–G05. **G05 Start only** retained the G03 UID and its start alone.
**G05 All-day duration** retained the G05 UID and `DURATION:P2D`. G04 kept
`DURATION:PT1H30M`. All three retained their original `DTSTART` with no
added `DUE`. The G06 list row showed a repeat at 10:30. Per-client alert
times and zone labels remain unrecorded.

Use a fresh debug build, a disposable task list and new filenames. Keep
**G01 Renamed**. Start with G01 offline. Once reconnected, set up G06
first so Reminders can sync while you check the other tasks.

- [x] **G01, offline** — Save Notes.txt and check the 28-byte text matches
      the preview. Cancel the save of Sample.bin, then save it again and
      check the three bytes are `00 01 02`. Neither action edits the task.
- [ ] **G06, online** — Create a daily task in Orlin due at least 30
      minutes ahead with a reminder 15 minutes before. Let Betterbird and
      Reminders sync before the alert. If a client has not synced in time,
      repeat only this check. Record the due time, zone, reminder label
      and actual alert time separately for each client. A device reporting
      `GMT+8` should use UTC+8 without naming an unrelated city. Perth on
      Windows should retain its regional name.
      [DR01](#6ay--reminders-and-attachments) covers the E03 rename.
- [x] **Import [G02–G05](../test/fixtures/phase5-followup.ics)** once
      through Betterbird and sync Orlin. Find all four tasks in **Lists**.
      An importer can rewrite an attachment or convert a duration to a
      deadline. If a check differs, compare an export before editing the
      task in Orlin.
- [x] **G01 and G02, online** — G01's invalid link should fail cleanly.
      G02 should show only the host **www.rfc-editor.org**. **Download**
      contacts that public host and should offer a save dialog for the
      [CalDAV specification](https://www.rfc-editor.org/rfc/rfc4791.txt).
      Check the file contains “Request for Comments: 4791”. A network
      capture, if available, should show no contact from Orlin on list
      display, preview or sync. Do not send unredacted captures.
- [x] **G03–G05** — With System time in Perth, check the following in
      task detail. On G04 open Schedule and save without changing the
      time. Rename the three tasks, sync twice and restart. Check one of
      each and the same dates. An export should retain each original
      `DTSTART` and any `DURATION` without an added `DUE`.

      | Task | Starts | Due |
      | --- | --- | --- |
      | G03 | 20 Jan 2040 | None |
      | G04 | 20 Jan 2040, 09:00 | 20 Jan 2040, 10:30 from duration |
      | G05 | 20 Jan 2040 | 22 Jan 2040 from duration |

- [ ] **Platform coverage** — Repeat G01 and G02 on Android, iOS and
      macOS when available. Check cancellation, saving to a chosen folder,
      switching apps during a download and permission errors.

### Batch 6A recurring tasks

**25 December 2026** — [D02](../test/infrastructure/caldav/caldav_etag_test.dart)
checks that a rename preserves the original dates, exclusions and completed
override. A shifted series or missing future occurrence needs review even
when the next deadline looks correct. [D05](../test/features/tasks/application/task_sync_service_integration_test.dart)
checks simultaneous completions, interrupted uploads, previously cached
history and restart. A completed copy with a different UID stays separate.
The [matching tests](../test/infrastructure/caldav/caldav_task_match_test.dart)
also protect new server exceptions when restoring missing data.

Flutter analysis found no issues. All 26 focused checks passed. The full
suite passed 1,155 tests and skipped the opt-in live CalDAV test. Run the
focused checks from the repository root.

```powershell
flutter test --no-pub test/infrastructure/caldav/caldav_etag_test.dart test/infrastructure/caldav/caldav_task_match_test.dart test/features/tasks/application/task_sync_service_integration_test.dart --name '[DH]0[25]'
```

Use a disposable list and two fresh tasks. Wait for all three clients to
show each new task before completing anything. Record actual dates rather
than relative labels if the test crosses midnight.

- [ ] **H01 · Betterbird completion.** Create an all-day daily repeat in
      Orlin due today, ending after three occurrences. In Betterbird,
      select **Incomplete Tasks** and tick only the row **due today**.
      Check the completed occurrence in Betterbird. Sync Orlin twice,
      then rename the active task to **H01 Renamed** in Orlin. Wait for
      the rename to reach Reminders. After a restart, Orlin and Betterbird
      should show tomorrow as the first open deadline. Record the date
      Reminders shows, even if it still shows today. Leave the series intact.
      **25 December 2026, Perth.** Orlin and Betterbird showed 26 December
      as the next deadline. Betterbird's Completed Tasks view showed no H01.
      After the rename, Orlin's synced cache still held `FREQ=DAILY;COUNT=3`,
      the exclusion for the 24 December start and a completed occurrence
      due 25 December under the same task UID. Betterbird showed the renamed
      occurrences due 26 and 27 December. Reminders still showed **H01Renamed**
      due 25 December at 14:03. On retest the synced Orlin task remained
      due 26 December. The discrepancy in Reminders remains open.
- [x] **H02 · Concurrent completion.** Create a daily task in Orlin due
      tomorrow at 09:00 with a reminder 15 minutes before. After the initial
      sync, disconnect the Orlin device. Complete the same occurrence once
      in Orlin and once in Reminders. Let Betterbird receive the Reminders
      change before reconnecting Orlin. Sync Orlin twice and restart.
      In Orlin expect one active repeat due the day after tomorrow at 09:00
      with an 08:45 reminder. Record the time Reminders displays and the
      completed count after each sync. Different clients can create
      separate completed copies, but further syncs must not add more or
      advance the series again.
      **25 December 2026, Perth.** Reminders displayed 08:45 before
      completion. The two completions were ten seconds apart. Orlin
      retained two completed copies due 26 December and one active task
      due 27 December at 09:00 with an 08:45 alarm. It requested review
      because the returned Perth definition started at the last clock
      change in 2009 and Orlin's baseline started in 1970. Both specify
      UTC+08:00 for the remaining series. The regression test reproduces
      this case and rechecks a saved review with an unchanged list token.
      On retest the saved review cleared. A read-only cache check confirmed
      all three rows synced, with the two completed copies retained and one
      active repeat still due 27 December at 09:00 with the 08:45 reminder.

### Batch 6B time zones

- [x] Resolve legacy IANA aliases and Windows names offline, preserve
      matching embedded definitions and repair newly readable cached clocks.
- [x] Check device zone changes on resume, while active and before sync.
      Cover floating clocks, queued repeats, all-day dates, daylight saving
      labels, fractional offsets and pending notification repairs locally.
- [x] Verify H03–H05 offline on Windows. On 26 December 2026 the times
      below survived the Sydney restart and return to Perth. Betterbird
      showed the offline rename. The synced H03 retained its floating
      deadline and 15-minute reminder. The Sydney cache marker said
      `Australia/Hobart` despite the correct clock times.
- [x] Use the configured Windows key to distinguish Sydney and Hobart.
      Local tests cover both seasons, switching zones with identical
      clocks and correcting an existing cache without changing a queued edit.
- [x] Recheck Sydney on Windows. On 26 December 2026, with Windows
      set to `AUS Eastern Standard Time`, a read-only check of
      `caldav_alarm_zone.zone_id` confirmed `Australia/Sydney` on the updated
      debug build.
- [x] Switch from Sydney to Hobart while Orlin is open. With Windows set
      to `Tasmania Standard Time`, the same running session saved
      `Australia/Hobart`. Both checks showed UTC+11. The Hobart check
      was online.
- [ ] Check that `caldav_alarm_zone.zone_id` remains `Australia/Hobart`
      after an offline restart. Reconnect before reporting the result.
      No reimport is needed.

For the full round trip use a disposable CalDAV list and leave H01 and H02
alone. Changing the system zone also affects other apps on the device.

1. Set the device to Perth and Orlin **Settings → Appearance → Time zone**
   to **System**. Import [phase6b-time-zones.ics](../test/fixtures/phase6b-time-zones.ics)
   once through Betterbird. Sync Orlin and check the first column below.
   H03 is floating only if the importer preserved `DUE:20270120T090000`
   without a `Z` or `TZID`. If it converted the time, record the exported
   DUE line before interpreting the result.
2. With Orlin open, go offline and change the device zone to Sydney.
   Return to Orlin or wait up to a minute with the window active. Check
   each task, restart Orlin offline and check again.
3. Rename H03 while offline. Restore the original device zone and network,
   sync twice and check the rename in Betterbird. Expect one of each task,
   the original Perth times if back in Perth and no review prompt.

| Task | Perth on 20 January 2027 | Sydney on 20 January 2027 |
| --- | --- | --- |
| H03 Floating | 09:00, alert 08:45 | 09:00, alert 08:45 |
| H04 UTC | 09:00 | 12:00 |
| H05 All-day | 20 January, no time | 20 January, no time |

The 15-minute reminder label checks the schedule. Actual alert delivery
is a separate [device check](#phase-5-device-checks).

Run the focused tests from the repository root with the Flutter SDK.

```powershell
flutter test test/infrastructure/caldav/device_time_zone_test.dart test/infrastructure/caldav/windows_time_zones_test.dart test/infrastructure/caldav/time_zone_fixture_test.dart
flutter test test/infrastructure/local_database/caldav_description_repair_test.dart test/app/startup/device_time_zone_refresh_test.dart test/app/settings/date_time_preferences_test.dart test/features/tasks/application/caldav_account_isolation_test.dart
```

### Batch 6C Reminders comparison

**26 December 2026.** After Betterbird completed H01's first occurrence,
Reminders showed the renamed task due one day earlier than the first open
deadline in Orlin and Betterbird. Keep [H01](#batch-6a-recurring-tasks)
intact. Moving the original start would break the link to its history.

- [x] Replay H01 against a [local CalDAV server](../test/features/tasks/application/task_sync_service_integration_test.dart).
      Rename, sync twice and restart from disk. Only 26 and 27 December
      remain open. Completing both days preserves the original completed
      occurrence under the same UID and ends the series after three dates.
- [x] [Check upload verification and retries](../test/infrastructure/caldav/caldav_etag_test.dart)
      when a server reorders rule parts or groups all-day exclusions on
      one line. A different count, lost override or extra exclusion still
      needs review.
- [x] [Check all four examples](../test/infrastructure/caldav/icalendar_component_preservation_test.dart)
      before and after a rename and two syncs in Orlin.
- [x] Compare the four dates in Orlin and iOS Reminders. All four titles
      were visible and marked as daily repeats on 26 December 2026.
- [x] Check the earliest open **Due** date for each title in Betterbird
      under **Incomplete Tasks**. On 26 December 2026, all four showed
      **Start** 20 January 2027 and **Due** 21 January 2027, both all-day.

Import [phase6c-recurrence.ics](../test/fixtures/phase6c-recurrence.ics)
**once** into a disposable CalDAV list through Betterbird. Stay online,
sync Orlin twice and wait for Reminders to receive the import. Leave all
four tasks unedited and unchecked. In Betterbird use **Incomplete Tasks**
and compare the earliest **Due** date for each title. If a title is
missing, check **All** for future or completed rows.

| Task | Original fixture | Expected first open deadline | Orlin | Betterbird | iOS Reminders |
| --- | --- | --- | --- | --- | --- |
| H06 Both | Exclusion and completed override | 21 January 2027 | 21 January | 21 January | 20 January |
| H07 Exclusion only | Exclusion | 21 January 2027 | 21 January | 21 January | 20 January |
| H08 Override only | Completed override | 21 January 2027 | 21 January | 21 January | 20 January |
| H09 Control | Two open dates and no history | 21 January 2027 | 21 January | 21 January | 21 January |

H06–H08 start on 19 January and have three daily deadlines from 20 January.
The exception refers to the **19 January start**. H09 starts on 20 January.
All four should have 21 and 22 January left. If a client still shows
20 January, first check the synced `EXDATE` and `RECURRENCE-ID` against the
fixture. An importer can change the data before another client reads it.

H07 reproduced the difference with an exclusion alone. In all four cases,
Reminders displayed the original series deadline. The screenshot does
not establish how Reminders would handle completion or which client
changed the data during import.

The synced H08 contained both an exclusion and a completed override for
19 January, just like H06. This import cannot isolate the effect of an
override alone. The [original fixture](../test/fixtures/phase6c-recurrence.ics)
still covers that case in automated tests.

Run the nine focused tests from the repository root.

```powershell
flutter test --no-pub test/infrastructure/caldav/caldav_etag_test.dart test/infrastructure/caldav/icalendar_component_preservation_test.dart test/features/tasks/application/task_sync_service_integration_test.dart test/infrastructure/caldav/recurrence_rule_test.dart test/infrastructure/caldav/icalendar_schedule_preservation_test.dart --name 'H01|Batch 6C'
```

### Batch 6D Reminders completion

Does Reminders complete the first valid deadline when it displays a date
that the series excludes? Use [phase6d-completion.ics](../test/fixtures/phase6d-completion.ics).
H10 and H11 copy H07 and H09 with fresh UIDs. Both have exactly two open
deadlines, **21 and 22 January 2027**. Leave H01 and H06–H09 untouched.

- [x] Run [five local sync tests](../test/features/tasks/application/task_sync_service_integration_test.dart).
      Replay the dates, counts and exclusions observed on the device, plus
      four alternatives covering separate history, completed overrides and
      mismatched deadlines. Verify two syncs and a disk restart without
      writing back to the server.
- [x] **Before completing anything**, import the file **once** through
      Betterbird into a disposable CalDAV list. Sync Orlin and wait for both
      tasks in Reminders. Capture both dates in Reminders and compare Orlin
      with Betterbird → **Incomplete Tasks**. Use the earliest **Due** date.
      **26 December 2026.** Orlin and Betterbird both showed 21 January
      2027 for H10 and H11. A read-only check of Orlin's cache confirmed
      both original UIDs, dates and repeat counts. Only H10 had an
      `EXDATE` for 19 January. Neither had a completed override or conflict.
      Reminders again showed the earlier date only for the excluded series.
- [x] In **iOS Reminders only**, tick **H11 Control** once, then **H10
      Exclusion only** once. Leave the next occurrences unchecked. Use
      **Show Completed** and capture both the completed and open rows.
- [x] Compare the completed deadlines in Reminders with the synced history
      in Orlin. Check the first open deadline in all three clients. On
      26 December 2026, all three agreed on the open dates below.

| Task | Original start / due | Repeat and exception | Reminders before | Completed due / next due after sync |
| --- | --- | --- | --- | --- |
| H10 Exclusion only | 19 / 20 Jan | Daily × 3, exclude start 19 Jan | 20 Jan | **20 Jan / 21 Jan** |
| H11 Control | 20 / 21 Jan | Daily × 2, no exceptions | 21 Jan | **21 Jan / 22 Jan** |

**H11 passed. H10 recorded the excluded deadline.** In the original H10,
excluding the 19 January start removes the 20 January deadline. The first
valid deadline was 21 January. A read-only check of the synced calendar
data found a separate completed UID for each task. H10's completed copy
was due on 20 January. Both valid deadlines are still open.

The active tasks retained their UIDs. Both now have equal all-day `DTSTART`
and `DUE` values. H11 has 22 January and `COUNT=1`. H10 has 21 January,
`COUNT=2` and the original `EXDATE` for 19 January. Before Batch 6E,
Orlin refused another H10 completion without queuing changes.

**H07 and H09 are inconclusive.** Neither has a separate completed copy.
Both starts now match their deadlines. H07's first open deadline moved
back to 20 January and H09 stayed due on 21 January. Their cached
`LAST-MODIFIED` times fall between those of H11's completed copy and
active series on 26 December 2026.

| Record | Time in Perth |
| --- | --- |
| H11 completed copy | 12:06:58 |
| H09 active series | 12:06:59 |
| H07 active series | 12:07:00 |
| H11 active series | 12:07:01 |

H07, H09 and H11 have `X-APPLE-SORT-ORDER` on their active series.
An automatic list update is possible. The records cannot establish who
made the changes or whether H07 or H09 was edited manually. Keep the
original 6C observations and use H10 and H11 for the completion comparison.

**Refresh timing.** The tester sometimes swipes down on the iPhone's
Calendars list while waiting for Reminders. Apple documents this gesture
for [refreshing calendar events](https://support.apple.com/en-au/102543).
The timing of any swipe relative to H07 and H09 is unknown. These checks
establish the synced dates only. They cannot tell us if a push arrived or
if a refresh caused an edit.

On 26 December 2026, iOS showed global Push enabled and Fetch for all
three Forward Email Calendars and Reminders accounts. The tester changed
the shared Fetch schedule from Automatically to Every 15 Minutes.
The effect on refresh timing is still unverified.

- [ ] On a fresh non-repeating test task, rename it in Orlin and confirm
      the new title in Betterbird. Record the time of the rename, when
      Reminders first shows it and the time of any manual refresh.
      Keep this check separate from recurrence testing.

```powershell
flutter test --no-pub test/features/tasks/application/task_sync_service_integration_test.dart --name 'Batch 6D'
```

### Batch 6E Editing the returned series

**R20 local checks.** These tests use a local CalDAV server and a temporary
cache. Leave the original H07 and H10 tasks on the devices unchanged.

- [x] Read H10 without uploading a repair. On rename, move the start to
      20 January 2027 while retaining the 21 January deadline, daily
      count of two, 19 January exclusion and separate completed copy.
- [x] Complete 21 January with and without a prior rename. Restart with the
      change queued, sync twice and check that 22 January is the only open
      deadline. Keep one completed copy each for 20 and 21 January.
      Completing 22 January ends the series.
- [x] Recognise a lost rename response only when the repaired start,
      deadline, rule and exclusions match what Orlin sent.
- [x] Refuse an H07 completion without queuing a write or creating history.
      Moving the start from 20 to 19 January would exclude that occurrence.
      The intended deadline cannot be inferred from the returned data.
- [x] Keep an H07 rename locally with a sync error across a restart.
      Verify that the server received only read requests.

```powershell
flutter test --no-pub test/features/tasks/application/task_sync_service_integration_test.dart test/infrastructure/caldav/caldav_task_match_test.dart test/infrastructure/caldav/icalendar_occurrences_test.dart --name 'Batch 6D|Batch 6E'
```

### Batch 6F Verifying a repaired repeat

**R20 local regression tests.** The test server accepts the H10 rename
but changes the start back to 21 January 2027, the same day as the first
deadline. Previously Orlin could mark the edit as synced. These tests
simulate that response without changing the live H10 task.

- [x] Keep both copies in review through a restart and repeated syncs.
      Cover an immediate verification GET and a GET timeout followed by a
      conditional retry with the old ETag.
- [x] In **Compare versions**, explain that **Keep my changes** sets the
      start to 20 January while retaining the deadlines.
- [x] Retry an explicit local choice with the reviewed ETag. Restore a
      missing sort order and check that new server details take precedence.
- [x] Clear review without writing again if the server later returns the
      corrected dates, rule and exclusions. Accept reordered rule parts.

```powershell
flutter test --no-pub test/infrastructure/caldav/caldav_task_match_test.dart test/features/tasks/application/task_sync_service_integration_test.dart test/widget_test.dart --name 'Batch 6F'
```

### Batch 6G Recovering a blocked rename

**R20 local regression tests.** Leave the original H07 unchanged. The test
server restores the 19 January 2027 start, keeping the 20 January deadline,
three daily occurrences and the exclusion on 19 January. This makes
21 January the first open deadline. Orlin cannot infer that correction
from the equal dates alone.

- [x] Keep the rename locally while the dates are ambiguous, even if
      the server changes the sort order and ETag.
- [x] After the correction, save both titles for review across a restart.
      **Keep server copy** sends no write. **Keep my title** sends one
      conditional update with the latest dates, notes and priority.
      Reject a choice made against an outdated copy.
- [x] If the server already has the new title, clear the blocked change
      or deferred review without uploading anything.
- [x] On manual retry, find a correction even if an earlier version
      cached the new collection token. Keep normal automatic caching.
- [x] Preserve the whole draft if the user also edited notes, including
      edits made while the server response was in flight.

```powershell
flutter test --no-pub test/features/tasks/application/task_sync_service_integration_test.dart test/widget_test.dart --name 'Batch 6G'
```

### Batch 6H Recovering repeat details

**R20 local regression tests.** Use the simulated correction from Batch 6G.
Leave H07 on the live server unchanged.

- [x] If the title matches but the notes differ, retain both versions
      across a restart. Include edits made during the collection refresh.
- [x] Show the proposed result in **Compare versions**. Clearing notes or
      priority must keep an unrelated server rename and the corrected dates.
- [x] When all edited fields match, accept the corrected server copy
      without another upload.
- [x] If the correction disappears, keep the draft for review and prevent
      an unsafe write. **Keep server copy** still needs no upload.
- [x] If another edit causes a second conflict, keep the newest untouched
      fields. A matching title cannot hide a dropped calendar property.

```powershell
flutter test --no-pub test/features/tasks/application/task_sync_service_integration_test.dart test/widget_test.dart --name 'Batch 6H'
```

### Batch 6I Reverting blocked details

**R20 local regression tests.** Leave the live H07 unchanged. The local
server reproduces a blocked rename followed by a return to the original
title. Check that Orlin sends no write during recovery.

- [x] Restart before sync. Both automatic push and manual sync verify the
      server copy even with an unchanged collection token. A second sync
      uses the cache again.
- [x] Accept newer server details with the original dates or the verified
      correction from 6G. Keep the error if the count changed or the server
      returned different data with the same ETag.
- [x] If the read fails, retry after restart without losing the saved task.
- [x] Keep new notes entered during the read. An outstanding edit still
      needs a safe schedule before it can be uploaded.

```powershell
flutter test --no-pub test/features/tasks/application/task_sync_service_integration_test.dart --name 'Batch 6I'
```

### Batch 6J UTC timed exceptions

**R20 local regression tests.** The fixtures run against a temporary SQLite
database and a local CalDAV server. Leave the live H-series tasks unchanged.

- [x] Count an excluded UTC start and a completed override for that same
      start once. Compare seconds, including when the deadline falls on
      the next day. Honour `COUNT` and the inclusive UTC `UNTIL`.
- [x] Complete offline and reopen the cache. Upload only the new excluded
      start. Keep the original start, deadline, rule and override. Check
      relative reminders from both anchors and a fixed UTC reminder.
- [x] Accept a server that combines the UTC exclusions into one line.
      Verify the result after a PUT without an ETag and a competing edit.
      Keep a conflict if the master moves or a relative alarm becomes fixed,
      even when the next displayed time matches.
- [x] Complete the last occurrence, sync twice and check history. Reuse
      an unchanged list when every start has already been excluded.
- [x] Preserve start-only renames and older all-day alarms. Reject unsafe
      advances with mixed time bases or ambiguous overrides.

```powershell
flutter test --no-pub test/features/tasks/application/task_sync_service_integration_test.dart test/infrastructure/caldav/icalendar_occurrences_test.dart --name 'Batch 6J'
```

### Batch 6K local timed exceptions

**R20 local regression tests.** Use the temporary database and local CalDAV
server in the automated tests. Leave the live H-series tasks unchanged.

- [x] Skip an excluded start and a completed override. Keep the 09:00 start
      across Sydney's October daylight-saving change, both for a floating
      series in Sydney and a Sydney series viewed from Perth. Check each
      form of inclusive `UNTIL` and skip a missing 02:30 without using up
      an occurrence from `COUNT`. Use only the first 02:30 when the clock
      goes back in April.
- [x] Complete offline, reopen the database and sync twice. Verify the
      deadline, the 15-minute reminder and a single history copy. Preserve
      the master dates, full rule and original time basis when the server
      groups the new and existing exclusions.
- [x] Reopen floating occurrences and queued edits after travelling between
      Perth and Sydney. Check the pending start and conflict draft. Preserve
      independent reminder edits and leave unverified schedules alone.
- [x] Recognise an equivalent competing completion. Keep a conflict when
      the server changes Sydney to Brisbane or supplies a fixed offset under
      Sydney's name, even when the displayed winter time is unchanged.
      Reject mixed time bases and unknown zones during completion.

```powershell
flutter test --no-pub test/features/tasks/application/task_sync_service_integration_test.dart test/infrastructure/caldav/icalendar_occurrences_test.dart test/infrastructure/local_database/caldav_description_repair_test.dart --name 'Batch 6K'
```

### Batch 6L additional dates

**R20 local regression tests.** These use a temporary database and a local
CalDAV server. No changes to the live H-series tasks are needed.

- [x] Combine unsorted `RDATE` entries with a weekly rule. Count overlaps
      once, skip exclusions and completed overrides, and keep extra dates
      beyond the rule's `COUNT` or `UNTIL`.
- [x] Complete 20 and 22 January 2027 offline, restart and sync twice.
      Check the next deadline on 27 January, then the extra date on
      3 February. Finish the series and verify three history copies and
      one completed master. Keep the original dates, rule and additions.
- [x] Accept a server splitting or regrouping plain dates. Require review
      if a competing edit loses a future date. Reject a fixed alarm that
      would replace a recurring reminder at the same displayed time.
- [x] Check floating and named-zone additions across Sydney's spring clock
      change. Reopen a queued floating start after travel. Protect the
      original deadline if a previously valid start no longer exists.
- [x] Block completion for periods, malformed values, mixed time bases and
      starts before `DTSTART`. Ignore `RDATE` inside a zone definition.

```powershell
flutter test --no-pub test/features/tasks/application/task_sync_service_integration_test.dart test/infrastructure/caldav/icalendar_occurrences_test.dart test/infrastructure/local_database/caldav_description_repair_test.dart test/infrastructure/caldav/caldav_task_match_test.dart --name 'Batch 6L'
```

### Batch 6M monthly weekdays

**H12 · 27 December 2026, Windows and Betterbird.** The third-Monday
series started on 18 January 2027 and was due on 19 January. Orlin kept
**Custom repeat** through the notes edit. After one completion, two syncs
and a restart, Orlin showed the completed 19 January copy and one active
task due 16 February. Betterbird showed a 15 February start, a 16 February
deadline and two occurrences remaining. Both clients retained the notes.

**R20 local regression tests.** The sync tests use a temporary database
and a local CalDAV server. The existing H-series tasks can stay as they are.

- [x] Complete a third-Monday series offline with `BYDAY=3MO` and with
      `BYDAY=MO;BYSETPOS=3`. Restart before sync. For starts on 18 January,
      15 February and 15 March 2027, check that each deadline stays one day
      later. After three completions expect two history copies and a
      completed master. A second sync should make no writes.
- [x] Check the last weekday across a weekend and a missing fifth Thursday
      with a three-month interval. Keep the inclusive end date and count
      only starts the rule generates. Honour exclusions, completed
      overrides and extra dates.
- [x] Keep a fixed UTC alarm at the original instant and a relative alert
      15 minutes before the new deadline. Verify both after a server
      reorders the rule. Require review if a competing change turns a
      one-time alert into a repeating alert with the same displayed time.
- [x] Refuse a mismatched start or unsupported combination of selectors.
      Leave the active task, queue and server copy untouched.

```powershell
flutter test --no-pub test/features/tasks/domain/recurrence_step_test.dart
flutter test --no-pub test/features/tasks/application/task_sync_service_integration_test.dart test/infrastructure/caldav/icalendar_occurrences_test.dart --name 'Batch 6M'
```

### Batch 6N multiple monthly weekdays

**R20 local regression tests.** Use the same [H13 fixture](../test/fixtures/phase6n-monthly.ics)
in the sync test and the optional device check. Its rule selects the
first and last dates that fall on Monday or Wednesday every other month,
with four starts and a deadline one day after each start.

| Occurrence | Start | Due |
| --- | --- | --- |
| 1 | Mon 4 Jan 2027 | Tue 5 Jan 2027 |
| 2 | Wed 27 Jan 2027 | Thu 28 Jan 2027 |
| 3 | Mon 1 Mar 2027 | Tue 2 Mar 2027 |
| 4 | Wed 31 Mar 2027 | Thu 1 Apr 2027 |

- [x] Match all ten dates in the [RFC 5545 first and last Sunday example](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.5.3).
      Check overlapping selectors, absent fifth weekdays, inclusive
      `UNTIL`, malformed lists and out-of-pattern starts.
- [x] Preserve the original rule and anchor when a completed override,
      exclusion and extra dates occur together. Count each start only once.
- [x] Complete H13 twice offline. Restart from disk and sync twice.
      Verify two completed copies, a single active series due 2 March
      and no repeat writes, including when the server reorders the lists.
      Complete the remaining two and verify exactly four completed tasks.
- [x] Require review for a changed weekday even when the next deadline
      matches. Keep the competing server copy intact.

```powershell
flutter test --no-pub test/features/tasks/domain/recurrence_step_test.dart test/features/tasks/application/task_sync_service_integration_test.dart test/infrastructure/caldav/icalendar_occurrences_test.dart test/infrastructure/caldav/recurrence_rule_test.dart --name 'Batch 6N'
```

**Optional Windows and Betterbird check.** Import
[`test/fixtures/phase6n-monthly.ics`](../test/fixtures/phase6n-monthly.ics)
once into a test list in Betterbird. Sync Orlin and check **Custom repeat**
and a 5 January deadline. Complete H13 once in Orlin and check 28 January.
Complete it once more, sync twice and restart Orlin. Expect one active
H13 due 2 March and two January copies under **Completed**. Check that
Betterbird retains the 1 March start and two remaining occurrences.
Leave H12 unchanged.

**H13 on Windows · 27 December 2026.** Orlin kept **Custom repeat** as
the deadline advanced from 5 January to 28 January and then 2 March 2027.
The screenshots show one active H13 due 2 March and both January deadlines
under **Completed**. The remaining count in Betterbird is unverified.

### Batch 6O monthly calendar days

**R20 local regression tests.** The [H14 fixture](../test/fixtures/phase6o-monthly.ics)
selects the 30th and the last day of each month (`BYMONTHDAY=30,-1`).
Each task is due the following day. February has only one matching start.

| Occurrence | Start | Due |
| --- | --- | --- |
| 1 | 30 Jan 2027 | 31 Jan 2027 |
| 2 | 31 Jan 2027 | 1 Feb 2027 |
| 3 | 28 Feb 2027 | 1 Mar 2027 |
| 4 | 30 Mar 2027 | 31 Mar 2027 |

- [x] Match the [RFC 5545 examples](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.5.3)
      for first and last days and Saturdays from the 7th to the 13th.
      Check leap years, overlapping dates, weekday filters, positions,
      invalid lists and starts outside the pattern.
- [x] Respect exclusions, completed overrides and additional dates.
      Preserve the schedule in the picker as **Custom repeat**.
- [x] Complete H14 twice offline, reopen the database and sync twice.
      Accept reordered month days, preserve two completed copies and
      verify a single active task due 1 March. Finish with four completed
      tasks and no fifth occurrence.
- [x] Require review if the server changes the 30th to the 29th even
      when the next deadline still matches.

```powershell
flutter test --no-pub test/features/tasks/domain/recurrence_step_test.dart test/features/tasks/application/task_sync_service_integration_test.dart test/infrastructure/caldav/icalendar_occurrences_test.dart test/infrastructure/caldav/recurrence_rule_test.dart --name 'Batch 6O'
```

**Optional Windows and Betterbird check.** Import
[`test/fixtures/phase6o-monthly.ics`](../test/fixtures/phase6o-monthly.ics)
once into a test list in Betterbird. Sync Orlin and check **Custom repeat**
and a 31 January deadline. Go offline and complete H14 twice in Orlin.
Check 1 February after the first completion and 1 March after the second.
Restart Orlin offline, reconnect and sync twice. Expect one active H14 due
1 March, two completed copies and no conflict. In Betterbird check the
28 February start and two remaining occurrences. Leave H13 unchanged.

**H14 on Windows · 27 December 2026.** The deadline advanced from
31 January to 1 February and then 1 March 2027 while offline. After
reconnecting, Orlin showed a successful sync, one active H14 due 1 March
and both earlier dates under **Completed**. No conflict was reported.
The remaining count in Betterbird is unverified.

### Batches 6P to 6R selected months and yearly repeats

**R20 local regression tests.** Each series starts with four occurrences.
The [combined fixture](../test/fixtures/phase6pqr-repeats.ics) sets each
deadline one day after the scheduled start. The table shows **due dates**.

| Task | Initial | After one completion | After two completions |
| --- | --- | --- | --- |
| H15 Quarterly months | 16 Jan 2027 | 16 Apr 2027 | 16 Jul 2027 |
| H16 First and last Monday | 2 Mar 2027 | 7 Dec 2027 | 7 Mar 2028 |
| H17 Day 60 and last | 2 Mar 2027 | 1 Jan 2028 | 1 Mar 2028 |

- [x] **6P** Filter monthly repeats by `BYMONTH` without shifting the
      interval when a month has no match. H15 selects January, April,
      July and October.
- [x] **6Q** Count numbered weekdays in each chosen month or across the
      year when no month is specified. H16 takes the first Monday of
      March, June, September and December, then keeps the first and last
      of those four dates each year.
- [x] **6R** Count `BYYEARDAY` from either end of each year. Day 60
      starts on 1 March in 2027 and on 29 February in 2028.
- [x] Keep the original custom patterns, respect exceptions and verify
      two offline completions per task across a database restart and two
      syncs. Check that each series ends after its fourth occurrence.
- [x] Accept reordered selector values. Require review for changed
      selectors or a shifted series start hidden by an unchanged deadline.

```powershell
flutter test --no-pub test/features/tasks/domain/recurrence_step_test.dart test/features/tasks/application/task_sync_service_integration_test.dart test/infrastructure/caldav/icalendar_occurrences_test.dart test/infrastructure/caldav/recurrence_rule_test.dart test/features/tasks/application/repeat_start_test.dart test/infrastructure/caldav/caldav_etag_test.dart --name 'Batch 6[PQR]'
```

**Windows and Betterbird check**

1. Import [`test/fixtures/phase6pqr-repeats.ics`](../test/fixtures/phase6pqr-repeats.ics)
   once in Betterbird into a test list. Sync Orlin. Check the initial
   dates and **Custom repeat** on all three. Leave the repeat settings
   unchanged.
2. Go offline. Complete each task twice in Orlin only, checking the
   dates in the table after each completion. Close and reopen the same
   Windows executable while offline. Check the final dates again.
3. Reconnect, sync twice and restart Orlin. Expect one active task and
   two completed copies per title, with no pending changes or conflicts.
4. Refresh Betterbird and check the next starts are 15 July 2027,
   6 March 2028 and 29 February 2028 respectively. Check that two
   occurrences remain for each where visible. If the dates differ, keep
   the items unchanged and capture the repeat details before editing.

**H15–H17 on Windows · 27 December 2026.** All three series matched
the due dates above after each offline completion. Once back online,
the pending icons cleared. Orlin and Betterbird each showed one active
task per title and the same six completed copies. Betterbird showed all
three expected starts, including 29 February 2028. No conflicts were
reported. The remaining rule counts were not visible.

### Batches 6S to 6U daily and weekly filters

**R20 local regression tests.** The [combined fixture](../test/fixtures/phase6stu-repeats.ics)
has four occurrences per series. Each deadline is one day after the
start. Compare the **due dates** in this table.

| Task | Initial | After one completion | After two completions |
| --- | --- | --- | --- |
| H18 First and last day | 2 Jan 2027 | 1 Feb 2027 | 2 Mar 2027 |
| H19 Mondays and Fridays | 26 Jan 2027 | 30 Jan 2027 | 2 Mar 2027 |
| H20 First and last weekday | 1 Feb 2027 | 6 Feb 2027 | 8 Feb 2027 |

- [x] **6S** Apply month, month-day and weekday filters to daily rules.
      H18 starts on the first and last days of January and March.
- [x] **6T** Check each weekly candidate against the selected months.
      H19 skips February while keeping its Monday and Friday schedule.
- [x] **6U** Apply `BYSETPOS` to a full week starting on `WKST`.
      H20 selects Sunday and Friday from Sunday, Monday and Friday.
      The first week crosses from January into February.
- [x] Verify two offline completions, a database restart, two syncs
      and the end of each series. Accept reordered selectors and flag
      changes that would alter later occurrences.

```powershell
flutter test --no-pub test/features/tasks/domain/recurrence_step_test.dart test/features/tasks/application/task_sync_service_integration_test.dart test/infrastructure/caldav/icalendar_occurrences_test.dart test/infrastructure/caldav/recurrence_rule_test.dart test/features/tasks/application/repeat_start_test.dart --name 'Batch 6[STU]'
```

**Windows and Betterbird check**

1. Import [`test/fixtures/phase6stu-repeats.ics`](../test/fixtures/phase6stu-repeats.ics)
   once into a test list using Betterbird. Sync Orlin. Check the initial
   dates and **Custom repeat** on all three. Leave the rules unchanged.
2. Go offline. Complete each task twice in Orlin only, checking the due
   dates after each round. Restart the same build while still offline.
   Check the final dates and the pending sync icons.
3. Reconnect, sync twice and restart Orlin. Refresh Betterbird.
   Expect one active task and two completed copies per title, with no
   pending changes or conflicts.
4. In Betterbird check the next starts are 1 March, 1 March and
   7 February 2027 respectively. Where visible, expect two occurrences
   remaining. If a date or rule differs, capture the repeat details
   before making further changes.

**H18–H20 on Windows · 27 December 2026.** After two offline completions per
series, Orlin showed the expected deadlines and the completed count rose
from 35 to 41. Betterbird showed the expected next start and due date for
each series and all six completed copies. The screenshots did not show
the remaining counts or Orlin's final sync status.

### Batches 6V to 6X missing times, multiple times and week numbers

**R20 local regression tests** ([RFC 5545 §3.3.10](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.10))

- [x] **6V** Skip generated starts in a daylight saving gap with or without
      exceptions. Keep `COUNT` unchanged for skipped starts. Check floating
      and named zones, inclusive `UNTIL` and reminders.
- [x] **6W** Advance through selected hours, minutes and seconds on the
      same day before moving to the next matching date. Ignore these
      selectors for date-only starts.
- [x] **6X** Support yearly rules with positive and negative `BYWEEKNO`
      and explicit unnumbered weekdays. Check week boundaries, custom
      week starts, missing week 53 and positions within the year.
- [x] Check each series through offline completions, reopening the database,
      two simulated syncs and the final occurrence. Detect a changed rule
      even if the next task still looks the same.

```powershell
flutter test --no-pub test/features/tasks/domain/recurrence_step_test.dart test/features/tasks/application/task_sync_service_integration_test.dart test/infrastructure/caldav/icalendar_occurrences_test.dart test/infrastructure/caldav/recurrence_rule_test.dart test/features/tasks/application/repeat_start_test.dart test/infrastructure/caldav/icalendar_advance_test.dart --name 'Batch 6[VWX]'
```

**Windows and Betterbird check**

1. Import [`test/fixtures/phase6vwx-repeats.ics`](../test/fixtures/phase6vwx-repeats.ics)
   once into a test list in Betterbird. Sync Orlin. Use **System** time
   with Windows set to Perth. Compare **due dates** below. If an initial
   value differs, capture the original repeat details before editing.
2. Go offline. Complete each task once in Orlin, compare the middle
   column, then complete each once more. Restart the same executable
   offline. Check the last column and the pending sync icons.
3. Reconnect, sync twice, restart Orlin and refresh Betterbird. Check
   for one active series and two completed copies per title, six new
   completions in total, no pending changes and no conflicts. Where
   visible, expect two occurrences remaining.

| Task | Initial due in Perth | After one completion | After two completions |
| --- | --- | --- | --- |
| H21 Sydney gap | 2 Oct 2027 01:30 | 4 Oct 2027 00:30 | 5 Oct 2027 00:30 |
| H22 Twice daily | 20 Jan 2027 09:30 | 20 Jan 2027 15:30 | 21 Jan 2027 09:30 |
| H23 Numbered weeks | 12 Jan 2027 | 21 Dec 2027 | 11 Jan 2028 |

H21 starts at 02:30 Sydney time and is due at 03:30. The start does
not exist on 3 October. H22 starts at 01:00 and 07:00 UTC and runs for
30 minutes. H23 starts on Monday in the second and penultimate weeks
of the year, with Tuesday deadlines.

On 27 December 2026, Windows showed all three sequences above, six new
completed tasks (41 to 47) and no pending icons after sync. Betterbird
showed all six completed dates and the expected active H21 and H22
when converted to Perth time.

- [ ] **H23 interoperability** Betterbird showed a start of 17 January
      2028 and a due date of 18 January. Week one begins Monday 3 January,
      so week two starts on 10 January. The simulated CalDAV upload has
      `DTSTART;VALUE=DATE:20280110`, `DUE;VALUE=DATE:20280111` and two
      occurrences left. Compare the live master with those values and
      `BYWEEKNO=2,-2` before editing it. An [upstream ical.js issue](https://github.com/kewisch/ical.js/commit/8c95c1eb5efb63e1a9e77362999e2cdf6c42ec0e)
      could explain the display difference. The installed version and
      stored master have yet to be checked. [Batch 6AX](#6ax--recurrence-completion)
      simulates both outcomes.

### Batches 6Y to 6AA time positions and filtered weeks

- [x] **6Y** Apply `BYSETPOS` to the ordered times in a day. Allow
      positive and negative positions and count coincident matches once.
- [x] **6Z** Rank times across a complete week, month or year. Retain
      `WKST` and `INTERVAL` across empty periods. Calculate positions
      without expanding every combination of dates and clock values.
- [x] **6AA** Filter numbered weeks by `BYMONTH` and signed `BYMONTHDAY`
      before choosing positions. Test calendar dates across New Year.
- [x] Test offline restart, two simulated syncs, preserved rule values,
      detection of competing changes and completion through the last start.

```powershell
flutter test --no-pub test/features/tasks/domain/recurrence_step_test.dart test/features/tasks/application/task_sync_service_integration_test.dart test/infrastructure/caldav/recurrence_rule_test.dart --name 'Batch 6(Y|Z|AA)'
```

**Windows and Betterbird check**

1. Set Orlin to **System** time with Windows on Perth. Import
   [phase6yzaa-repeats.ics](../test/fixtures/phase6yzaa-repeats.ics) once
   into a test list in Betterbird. Sync Orlin. Compare the initial due
   dates. If any differ, save the repeat details before editing.
2. Go offline. Complete each title once in Orlin and compare the middle
   column. Complete each once more. Restart Orlin offline and check
   the last column and three pending icons.
3. Reconnect. Let any running sync finish, then sync again. Restart Orlin
   and refresh Betterbird. Check for three active series with two starts
   remaining each, six new completed copies with the first two due dates,
   no pending icons and no conflicts.

| Task | Initial due in Perth | After one completion | After two completions |
| --- | --- | --- | --- |
| H24 First and last time | 20 Jan 2027 09:30 | 20 Jan 2027 15:30 | 21 Jan 2027 09:30 |
| H25 Middle two times | 18 Jan 2027 15:30 | 22 Jan 2027 09:30 | 25 Jan 2027 15:30 |
| H26 Filtered weeks | 9 Jan 2027 | 1 Jan 2028 | 8 Jan 2028 |

If Betterbird shows UTC, 01:30 and 07:30 correspond to 09:30 and 15:30
in Perth. H24 omits the middle time each day. H25 picks Monday afternoon
and Friday morning. H26 selects Fridays in January and December, excluding
week 26. Its all-day deadlines fall on the following Saturdays.

- [x] On 27 December 2026, Orlin and Betterbird agreed on all three
      next deadlines and six new completed copies after reconnecting.
      All three cached masters retained `COUNT=2`. Five earlier
      completions were separate server resources present before the test.
- [ ] Betterbird described H25 as daily with one occurrence remaining.
      The synced source retained `FREQ=WEEKLY`, `BYDAY=MO,FR`,
      `BYHOUR=1,7`, `BYSETPOS=2,-2` and `COUNT=2`. Check a round trip
      on a disposable copy before relying on Betterbird to edit this rule.
      [Batch 6AX](#6ax--recurrence-completion) checks Orlin's response to
      a simulated rule change.

### Batches 6AB to 6AD

- [x] **6AB** Recheck a recently uploaded task omitted from a complete
      server listing. Test a second sync after the two-minute grace period
      with unchanged server markers. Keep queued edits safe.
- [x] **6AC** Protect a VTODO with explicit `RDATE` values and no
      `RRULE` from whole-task completion or reopening. Ignore dates in
      nested alarms, time zones and other tasks.
- [x] **6AD** Exclude nonexistent local starts before applying positive
      or negative `BYSETPOS`. A missing position consumes no occurrence.
      Test Sydney's October transition, offline restart and repeat sync.

The five older completed rows in the 27 December H24–H26 run were
separate server resources. The initial refresh returned eight tasks,
removed 48 rows and preserved no missing rows. The six new completions
account for the increase from five to eleven. The cause of the difference
from Betterbird's completed view remains unconfirmed. Do not infer
deletions from a client's filtered view.

#### Live check for H27–H29

Import [phase6ad-repeats.ics](../test/fixtures/phase6ad-repeats.ics)
once into a test list in Betterbird. Sync Orlin with **System** time
and Windows set to Perth. All dates below are in October 2027.

| Task | Initial due | After one completion | After two completions |
| --- | --- | --- | --- |
| H27 First valid time | 2 Oct 01:30 | 3 Oct 01:30 | 4 Oct 00:30 |
| H28 Last valid time | 2 Oct 00:45 | 2 Oct 23:45 | 3 Oct 23:45 |
| H29 Missing third time | 2 Oct 02:30 | 4 Oct 01:30 | 5 Oct 01:30 |

To repeat the check, disconnect and complete each task once in Orlin.
Compare the middle column, complete each once more and restart offline.
Check the final dates. Sydney skips 02:30 on 3 October. Reconnect, sync
twice and refresh Betterbird. Compare times in the same time zone.

- [x] **Windows and Betterbird · 27 December 2026.** H27–H29 passed.
      Both clients showed three active series and six completed copies
      with no visible conflicts. The screenshots did not establish the
      selected sort order. Check it separately with H30–H32.

### Batches 6AE to 6AG

- [x] **6AE** Check the next start and deadline before saving a named-zone
      or floating repeat. Block the second 02:30 in Sydney's repeated hour
      without writing history or queuing an upload. Allow the first 02:30.
- [x] **6AF** After a rename, check that the returned alarm still follows
      the same start or deadline with the same offset. A fixed alert can
      match the first reminder and miss the rest of the series.
- [x] **6AG** Check retained task properties on verification GET and
      REPORT. Keep missing or changed details available for review.
      Accept reordered or regrouped categories with the same values.

```powershell
flutter test --no-pub test/features/tasks/application/task_completion_test.dart test/features/tasks/application/task_sync_service_integration_test.dart test/infrastructure/caldav/caldav_etag_test.dart test/infrastructure/caldav/caldav_task_match_test.dart --name 'Batch 6A[E-G]'
```

#### Live check for H30–H32

Import [phase6ag-repeats.ics](../test/fixtures/phase6ag-repeats.ics) once
into an empty test list in Betterbird. Set Windows to Perth and Orlin to
**System** time, then sync. Each series starts with three daily occurrences.
All dates below are in April 2027, Perth time.

| Task | Initial due | Offline action in Orlin | Expected active due | Remaining |
| --- | --- | --- | --- | --- |
| H30 Second 02:30 | 3 Apr 00:30 | Try to complete once | 3 Apr 00:30, unchanged | 3 |
| H31 First 02:30 | 2 Apr 23:30 | Complete once | 3 Apr 23:30 | 2 |
| H32 Recurring alarm | 3 Apr 09:30 | Rename to H32 Renamed | 3 Apr 09:30 | 3 |

H30 and H31 start at 01:30 Sydney time on 3 April. On 4 April the clock
goes back. One elapsed hour reaches the first 02:30 (UTC+11, 3 April 23:30
in Perth). Two hours reach the second 02:30 (UTC+10, 4 April 00:30 in
Perth). Saving the latter as Sydney 02:30 would move the deadline an hour
early. H32 starts at 01:00 UTC and is due at 01:30 UTC.

- [ ] **Before editing**, compare the initial deadlines. Confirm H30 and
      H31 still use `Australia/Sydney` in the synced source. Check H32's
      alarm and details against the values below. Record any differences
      introduced during import before testing the rename.
- [ ] **Sort by** in the list menu should offer **Due time**, **Priority**,
      **Title** and **Date created**. Select **Title** and check H30, H31,
      H32 in that order. Switch to **Date created**, then **Due time** and
      check H31, H30, H32. Sorting should queue no edits.
- [x] **Offline and reconnect · automated.** [Batch 6AX](#6ax--recurrence-completion)
      rejected H30's completion without queuing work, completed H31 once
      and renamed H32. The deadlines above survived reopening SQLite and
      two syncs. Only H31 had a completed copy, due 2 April 23:30.
- [ ] **H32 after sync**, check the renamed task still shows a reminder at
      09:15 Perth. Compare the stored VTODO before and after the rename.
      Look for a display alarm 15 minutes before each deadline
      (`TRIGGER;RELATED=END:-PT15M` or equivalent), categories `Work` and
      `Home`, location `Meeting room`, URL `https://example.test/task`
      and a `RELATED-TO` sibling link to H31. The first reminder time alone
      cannot establish that the alarm repeats.

- [x] **Windows and Betterbird · 27 December 2026.** H30 stayed unchanged
      with a warning. H31 advanced once and the Betterbird export confirmed
      Sydney 02:30 and two remaining occurrences despite the 03:30 display.
      H32 retained its relative alarm, categories, location, URL and sibling
      link after the rename. Title and Due time ordering were visible.

### Batches 6AH to 6AJ

- [x] **6AH** Verify that a retained DISPLAY alarm keeps its description,
      repeat count, interval, extensions and nested components. Allow a
      recalculated trigger when the user moves the deadline.
- [x] **6AI** Check a one-off task's explicit `DTSTART` even when `DUE`
      matches. Allow the start adjustment required by a new deadline.
- [x] **6AJ** Check the start and deadline of a timed repeat on GET and
      REPORT. Switching between UTC, floating time and named zones can
      leave the first deadline unchanged and shift later occurrences.

**Local checks · 27 December 2026.** The [fixture tests](../test/infrastructure/caldav/icalendar_schedule_preservation_test.dart)
passed for H33–H35 with a local test server. The [sync tests][sync] also
confirmed that losing alarm repeats or a start during a rename leaves a
conflict after restart. When the server only dropped details, **Keep my
changes** restored them using the latest ETag.

```powershell
flutter test --no-pub `
  test/infrastructure/caldav/caldav_task_match_test.dart `
  test/infrastructure/caldav/caldav_schedule_match_test.dart `
  test/infrastructure/caldav/caldav_etag_test.dart `
  test/infrastructure/caldav/icalendar_schedule_preservation_test.dart `
  test/features/tasks/application/task_sync_service_integration_test.dart `
  --name 'Batch 6A[H-J]|unrelated edits with unchanged due and reminder times'
```

#### Live check for H33–H35

The 27 December 2026 Betterbird exports passed the comparison below.
Each test UID appeared once before and after the offline renames. Only the
titles and modification timestamps changed. The other 13 tasks were
unchanged. The exports cannot establish local queue or restart behaviour.

Import [phase6aj-verification.ics](../test/fixtures/phase6aj-verification.ics)
once into an empty Betterbird test list. Set Windows to Perth and Orlin to
**System** time, then sync. All times below are on 20 January 2027 in Perth.

| Task | Start | Due | Check in the stored VTODO before and after renaming |
| --- | --- | --- | --- |
| H33 Alarm details | — | 09:00 | `ACTION:DISPLAY`, `DESCRIPTION:Check the label`, `TRIGGER;RELATED=END:-PT15M`, `REPEAT:2`, `DURATION:PT5M` and `X-ORLIN-TEST:H33` inside the same `VALARM` |
| H34 Explicit start | 10:00 | 11:00 | `DTSTART:20270120T020000Z` and `DUE:20270120T030000Z` without a repeat rule |
| H35 Floating repeat | 13:00 | 13:30 | `DTSTART:20270120T130000`, `DUE:20270120T133000` and `RRULE:FREQ=DAILY;COUNT=3` with neither `TZID` nor `Z` on either date |

- [x] **Before editing**, save a copy of the synced source. If import
      changed any field, record it and leave that part of the check open.
      H33's first reminder is at 08:45. That time alone cannot confirm the
      two five-minute repeats.
- [x] **Offline · automated.** [Batch 6AX](#6ax--recurrence-completion)
      reopened SQLite with `H33 Renamed`, `H34 Renamed` and `H35 Renamed`
      pending. The deadlines and H33 reminder were unchanged.
- [x] **Reconnect · automated.** Two syncs with a simulated server left
      one renamed task per UID, no completed copies for H33–H35 and no
      pending changes or conflicts. The source retained the fields above,
      including H35's floating time. The separate Betterbird comparison
      confirms the stored fields only.

### Repeat compatibility

On 17 December 2026, Betterbird's **Incomplete Tasks** filter showed all 12
test titles (A01–A11 and A11a). Rows with different occurrence dates can
belong to one series. iOS Reminders showed repeat details on the five with
deadlines (A01, A03–A06). The other seven had starts only. A11 starts on
31 December with no end. A11a starts on 17 December and ends on 31 December.
Neither showed a repeat in Reminders.

Completing A02 in Reminders marked it complete in Orlin and Betterbird.
Orlin still showed the daily rule, but no next occurrence appeared. Adding
a deadline made repeats visible for A01 and A06. After completing the A0*
tasks, they appeared in Completed in Orlin with no new active occurrences.
Track completion separately under R20. A start-only repeat remains valid
under C06.

**B01–B09 · 17 December 2026.** Reminders showed all nine with the
expected first deadlines and repeat labels. Betterbird showed the same
first deadlines. B01 offered **Due Today** in Orlin. B03 and B09 retained
09:00 on 18 December. B04 first fell on Monday 21 December and B05 on
Friday 18 December, with Monday, Wednesday and Friday selected.
These screenshots establish initial visibility only.

**C01–C03 · 17 December 2026, before Batch 2C.** Each recreated daily task was due
17 December. The next active deadline should be 18 December. Orlin's
local cache at 19:13 Perth time and the subsequent Reminders screenshots
showed three different completion results.

- **C01 (Reminders)** advanced to 18 December in both Reminders and
  Orlin. The active daily task retained its original creation time.
  A separate completed task due 17 December had a different UID and
  no repeat rule. Both records used equal all-day start and due dates.
  Test the two-resource result while keeping Orlin's own writes compliant
  with [RFC 5545 §3.8.2.3](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.2.3)
  (C07).
- **C02 (Betterbird)** completed the occurrence starting 16 December and
  due 17 December. The daily master stayed active with an `EXDATE` of
  16 December. A completed VTODO with the same UID had `RECURRENCE-ID`
  16 December and `DUE` 17 December. Orlin retained both components but
  read the master's original deadline. Reminders also showed 17 December
  as active. Use this case to test reading completed occurrences.
- **C03 (Orlin)** had a single completed VTODO with its daily rule
  intact. Both Orlin and Reminders showed only completed tasks for C03.
  Use this case to test completing one occurrence while keeping the
  series active.

One additional completed C01 and one completed C03 predate the recreated
series. Exclude those earlier resources from this run. Matching by title
alone would count each completion twice.

**Batch 2C · 17 December 2026, Perth.** After two reported syncs, the
22:24 Reminders screenshots showed D04–D08 and three completed tasks.
The first open deadlines below come from the client screenshots. The
Orlin cache showed all eight series synced with no conflicts.

| Task and completion client | Orlin | Betterbird | Reminders |
| --- | --- | --- | --- |
| D01, twice in Reminders | 19 Dec | 19 Dec | 19 Dec |
| D02, once in Betterbird | 18 Dec | 18 Dec | 17 Dec |
| D03, once in Orlin | 18 Dec | 18 Dec | 18 Dec |

Orlin and Reminders each showed two completed D01 tasks due 17 and
18 December and one completed D03 due 17 December. D03 had still shown
17 December in Reminders at 22:09. D02 remained on 17 December after
the other changes appeared. That date matches the original master deadline.
The cached D02 resource has an exclusion and a completed override for
the start on 16 December. Preserve both when testing a rename.

D05 showed 08:45 in the Reminders list and in **Details → Time** at
22:32. Details showed **Tomorrow**, **Daily** and **End Repeat → Never**.
Orlin's cached VTODO had a 09:00 Perth deadline on 18 December and
`TRIGGER;RELATED=END:-PT15M`, matching the displayed 08:45 alarm time.
The screenshots leave alert delivery and the result of an iOS title
edit unverified.

**First completions · 17 December 2026, 22:39:50 Perth.** Orlin's cache
showed one completed copy and one active series for each of D04–D08.
All ten rows were marked synced with no conflicts.

| Task | Completed due date | Next due date in Orlin | Remaining check |
| --- | --- | --- | --- |
| D04 | 17 Dec | 18 Dec | Two occurrences remain. Stop after 19 Dec. |
| D05 | 18 Dec, 09:00 | 19 Dec, 09:00 | Check both clients after the second tick has synced. |
| D06 | Fri 18 Dec | Mon 21 Dec | Next deadlines should be Wed 23 and Fri 25 Dec. |
| D07 | 1 Jan 2027 | 1 Feb 2027 | Check 1 Mar and 1 Apr across the short month. |
| D08 | 17 Dec 2026 | 17 Dec 2027 | Confirm the new date in the other clients. |

D05 was ticked first in Orlin and then in Reminders before the apps
had caught up with each other. The cached active series retained the
08:45 alarm. The completed copy had no repeat or alarm. This snapshot
does not establish which occurrence Reminders completed or whether
its change had reached Orlin.

**Second and third completions · 18 December 2026, Perth.** The 07:34
Reminders screenshot preceded the six ticks. It showed nine completed
tasks. D04 was due 18 December, D06 was due 21 December and D07 was due
1 February. D08 showed 17 December 2027. D02 still showed Yesterday
(17 December), while Orlin showed Today (18 December).

Orlin recorded the six completions between 07:34:15 and 07:34:33 on
18 December. The following dates are the scheduled deadlines. The
07:34:35 cache showed seven active and 15 completed records, all marked
synced with no conflicts.

| Task | Completed deadlines in Orlin | Next deadline in Orlin |
| --- | --- | --- |
| D04 | 17, 18 and 19 Dec 2026 | Finished after three occurrences |
| D06 | Fri 18, Mon 21 and Wed 23 Dec 2026 | Fri 25 Dec 2026 |
| D07 | 1 Jan, 1 Feb and 1 Mar 2027 | 1 Apr 2027 |

**D05 · concurrent completion.** The later cache confirms two completed
resources due 18 December at 09:00. The Orlin copy was completed at
22:39:14 on 17 December. The other was completed at 22:39:39 and its
last recorded sync was at 22:48:18 that evening. They have distinct
UIDs and resource URLs. The active series advanced once to 19 December
at 09:00 with an 08:45 alarm. Reminders showed Tomorrow at 08:45 before
the six ticks. The extra completed record therefore predated this run.

**After refresh · 18 December 2026, Perth.** The 09:33 Orlin cache still
held seven active and 15 completed records, all marked synced without
conflicts. Reminders showed the same counts at 09:53–09:54. Compare
the earliest visible **Due** date in Betterbird with the active tasks
in the other clients. Later rows in Betterbird have distinct deadlines.

| Task | Orlin | Betterbird | Reminders |
| --- | --- | --- | --- |
| D01 | 19 Dec | 19 Dec | 19 Dec |
| D02 | 18 Dec | 18 Dec | 17 Dec (Yesterday) |
| D03 | 18 Dec | 18 Dec | 18 Dec |
| D04 | Finished | No open row | Finished |
| D05 | 19 Dec, 09:00 | 19 Dec, 09:00 | 19 Dec, 08:45 |
| D06 | 25 Dec | 25 Dec | 25 Dec |
| D07 | 1 Apr 2027 | 1 Apr 2027 | 1 Apr 2027 |
| D08 | 17 Dec 2027 | 17 Dec 2027 | 17 Dec 2027 |

Reminders showed all three D04 deadlines in Completed. The 19 December
entry still carried the Daily label, consistent with Orlin completing the
final series record in place. There was no fourth occurrence.

D02 still showed the original deadline in Reminders. Orlin retained
Betterbird's exclusion and completed override. D05 advanced once. Its two
completed entries in Reminders showed 09:00 and 08:45 on 18 December.
Both cached records were due at 09:00 and only one retained the 08:45
alarm. The displayed times do not establish when an alert fired.

**Two further syncs · 18 December 2026, Perth.** Orlin still showed seven
active and 15 completed tasks. All seven active deadlines matched the
table above. After the title edit, Orlin showed D02 Renamed due 18 December
with a daily repeat. D03 was unchanged.

**Reminders at 20:35, 18 December 2026, Perth.** D02 Renamed appeared
with the new title and a daily repeat, but still showed Yesterday
(17 December). D03 showed Today (18 December). The completed count
remained at 15. E01 showed Tomorrow (19 December), 08:45, Daily before
completion. That matches the intended reminder time. The list alone
cannot confirm the saved deadline or when the alert fires.

**First E01 completion check at 20:44, 18 December 2026, Perth.**
After the reported tick in Reminders, Orlin and Betterbird still showed
E01 due 19 December at 09:00. Orlin still showed 8 active and 15 completed.
Both manual syncs checked list metadata and reused the cache without
fetching tasks or reporting warnings. The cache held one active E01 with
an 08:45 reminder and no completed E01.

**E01 follow-up on 18 December 2026, Perth.** At 20:53 Orlin refreshed
one changed list without warnings. The 20:57 sync found no further
changes. Orlin and Betterbird showed E01 due 20 December at 09:00.
Orlin showed 8 active and 16 completed. Its cache held exactly one
completed E01 due 19 December and one daily E01 due 20 December with
an 08:45 reminder. Both were synced without conflicts. The checks
confirm the saved reminder time. Alert delivery remains a separate test.

**E01 completed in Orlin on 18 December 2026, Perth.** Before completion,
Reminders showed E01 Renamed for 20 December at 08:45 with a daily repeat.
After two syncs and a restart, Orlin showed 8 active and 17 completed.
The cache held one completed E01 due 19 December, one completed E01 Renamed
due 20 December and one active daily E01 Renamed due 21 December at 09:00
with an 08:45 reminder. All three were synced without conflicts. The
Reminders screenshot confirms the rename only, before the second completion.

**E02 deadline check on 18 December 2026, Perth.** Betterbird showed
E02 due at 23:07 before the rename. Orlin showed E02 iOS due at 23:07
afterwards. The cached task had no repeat rule or reminder, and its
calendar data had no RRULE or VALARM. Orlin scheduled a Windows alert for
23:07 at both 22:38 and 22:42. Windows Notification Centre showed
Orlin's “Task due” alert for E02 iOS at 23:07. This confirms delivery
at the deadline. [DR01](#6ay--reminders-and-attachments) later covered
the daily repeat and reminder check for E03.

**Windows device run · 23 December 2026, Perth.** An automatic retry at
20:37 uploaded E04 after a connection timeout. The Orlin cache held one
synced copy of each test task, including E05 as date-only with an 08:00
reminder, E06 at 11:15 with an 11:00 reminder and the two daily E07 series
at 06:00 in January and 07:00 in July 2040. Betterbird also showed the
expected E07 instants. Windows delivered E04's reminder at 20:40 while its
20:55 deadline was still set. Repeat the clear-deadline check with a new
future time.

The debug app aborted during this run. No native stack was captured.
The [Windows scheduling tests](../test/infrastructure/notifications/windows_notification_schedule_test.dart)
reproduced the out-of-range E07 request before the fix. Verify the updated
build by leaving both E07 tasks in place, renaming E06, syncing twice and
restarting. Confirm a near-term alert still arrives. A refresh with no
changed tasks may skip notification reconciliation.

Use disposable tasks for the following checks on the updated build.

- [ ] In the next combined device run, create a task offline, duplicate
      it and rename just the copy. Restart Orlin offline. Reconnect and
      sync, then wait for both titles to arrive in Betterbird and Reminders.
      Edit one in Betterbird and confirm only that task changes in Orlin.
      Sync again and restart. Expect two tasks with no additional copies
      or review prompts. The automated tests check the raw UIDs, paths
      and revision times.
- [x] In Betterbird, create a disposable task that repeats on the third
      Monday of each month. In Orlin, open Repeat, keep **Custom repeat**
      and save. Edit only the notes. After sync, check that Betterbird
      still shows the third Monday. Select a different repeat in Orlin
      and save. Cancel the confirmation, close the picker with **Cancel**
      and reopen it. Check that **Custom repeat** is still selected after
      restart. The automated recovery tests cover list removal without
      needing to delete a real list.
      For [6M](#batch-6m-monthly-weekdays), use a start on the third Monday
      and a deadline the following day. Complete once in Orlin, sync twice
      and check the next start in Betterbird. For a start on 18 January
      2027 the next start should be 15 February, due 16 February. Verify
      one active series in Orlin and one completed copy after restart.
- [x] Compare D01–D03 across clients by first incomplete deadline and
      check the separate completed copies in Orlin and Reminders.
- [ ] Restart Orlin and verify the D01–D03 dates and history remain
      unchanged. Confirm D03 was completed offline before reconnecting.
- [x] Rename D02 in Orlin without changing its schedule and compare the
      date in Reminders after the rename arrives. The discrepancy persists.
- [x] Verify the earliest visible incomplete D02 Renamed in Betterbird
      is due 18 December. Orlin's cached data retained the completed
      17 December occurrence.
- [ ] Check Betterbird's completed tasks for the 17 December D02 occurrence.
- [x] Check the first D04–D08 advances in Orlin, including D05's
      completed copy and the reminder on the next occurrence.
- [x] Verify in Orlin that D04 stops after three occurrences, D06 follows
      the selected weekdays and D07 includes 1 March after February.
- [x] After refresh, check that Reminders and Betterbird show no open D04,
      a first incomplete D06 due 25 December and D07 due 1 April.
- [x] Check whether D05 advanced twice or recorded the same deadline twice.
      Orlin had one active series and two completed copies due 18 December.
- [x] Reproduce D05 with two independent clients in a sync test. Check
      that retries leave one active series and create no further history.
      Protect unrelated tasks with the same title and deadline. Preserve
      both resources when evidence of a shared occurrence is insufficient.
- [x] Verify the E01 schedule in Orlin. It showed a daily task due
      19 December at 09:00 with a reminder 15 minutes before (08:45).
      The list showed 8 active and 15 completed tasks.
- [x] Complete E01 once in Reminders. Sync Orlin twice and check for one
      completed copy and one active task due 20 December at 09:00 with
      an 08:45 reminder.
- [x] Rename the active task to E01 Renamed in Orlin, sync and complete
      it once in Orlin. After two more syncs and a restart, verify two
      completed copies, one active daily task due 21 December at 09:00
      with an 08:45 reminder and no new conflicts.
- [x] Verify Orlin's Windows notification for E02 iOS at 23:07.
- [ ] Record whether Betterbird and Reminders alerted for E02 and when.
- [x] **E03 (R18)** — Rename only the title in Reminders and compare the
      schedule in Orlin after sync. [DR01](#6ay--reminders-and-attachments)
      retained the 12:07 deadline, daily repeat and 15-minute reminder.
- [x] On 24 December, Windows and Reminders both alerted at 12:00
      for E04 due at 12:15. A separate cleared-deadline check showed
      an independent 12:30 reminder after restart and no Betterbird due.
- [ ] For C14, create E04 in Orlin with no repeat, due in 30 minutes
      and a reminder 15 minutes before. Sync and record the reminder time.
      Clear only the deadline in Orlin. Sync twice and restart. Check that
      E04 still has no deadline, retains its original reminder time and
      alerts once on the test device. Check the same task in Betterbird
      after sync. Record any difference in how Reminders shows the time.
- [ ] For C15, use a disposable E05 with a future date-only deadline and a
      relative DISPLAY alarm eight hours after the deadline
      (`TRIGGER;RELATED=END:PT8H`). Sync to Orlin twice and restart.
      With System time selected in Perth, check that the deadline stays
      date-only and the reminder is at 08:00 on that date. Record delivery
      separately from any “Task due” notification.
- [ ] For C17, import a disposable E06 with a custom fixed +05:45 zone,
      a 09:00 deadline in that zone and a reminder 15 minutes earlier.
      In Perth expect 11:15 due and 11:00 reminder. Rename in Orlin,
      sync twice and restart. Check the original 03:15 UTC deadline and
      03:00 UTC alarm in a second client or its exported calendar.
- [ ] For C18, check an indefinite daily E07 due at 09:00 in Sydney
      across January and July 2040. In Perth the expected times are
      06:00 in January and 07:00 in July. Verify the same two dates in
      a second client. Inspect the exported VTIMEZONE for continuing
      seasonal rules. There is no need to change the device clock.
- [ ] Reopen a standalone completed copy and verify it does not reschedule
      the series.
- [x] Check the initial due date and repeat label for B01–B09 in Reminders,
      and the first deadlines in Betterbird.
- [ ] Choose tomorrow in Repeat, cancel and verify the task is unchanged.
      Check that two further syncs leave the first deadlines intact.
- [x] Compare the C01–C03 results in Reminders with Orlin's synced data.
- [x] Verify Betterbird's first incomplete deadline for D01–D08 after
      sync, including the absence of an open D04.
- [ ] B06 starts on 31 December and is due on 1 January. Verify that the
      monthly deadline still falls on 1 March after a short February.
      Check B07's last deadline against its 31 December end and verify
      that B08 stops after three occurrences. The visible rows alone
      cannot confirm either limit. See [RFC 5545 §3.3.10](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.10).
- [ ] Rename an imported start-only repeat and verify no deadline appears.
      Choose a due date explicitly, sync and check the repeat in Reminders.
      Try **Clear date** and cancel. Then confirm **Remove both** and check
      the task survives without a deadline or repeat on all devices.
- [ ] Open Repeat on an older queued task with a rule but no start or
      deadline. Choose a date, save and check that it syncs successfully.
- [ ] Change a weekly repeat's weekdays and check its first deadline.
      Set an end date and check the final start and deadline. Repeat the
      end-date check with a daily repeat due at 09:00.

### Betterbird and Reminders follow-up · 17 December 2026

The earlier manual pass covered creation in both directions, completion
and reopening, ordinary online moves, Unicode, recurring title edits,
deletion, restart and repeated sync. Recheck these reported exceptions on
the updated build. Use disposable tasks.

- [ ] Enter plain notes in Betterbird, rename in Orlin, then edit the note
      in Orlin. Check the text in both apps after each sync.
- [ ] Set progress to 45% in Betterbird. Rename the task in Orlin, then
      paste multiline notes containing commas, semicolons and a literal
      `C:\notes`. Confirm the progress and text after each sync and restart.
      Complete and reopen the task to check the progress changes to 100% and 0%.
- [ ] Defer a conflict, restart and sync. Open **Review task** from the
      cloud, compare both versions, resolve and confirm the count clears.
- [ ] Complete the same task independently in both apps, then sync. Confirm
      there is no review prompt or extra upload. Repeat with a different
      note in one client and confirm both versions remain available.
- [ ] Create a non-repeating task offline. Check for an amber cloud upload
      icon, an amber offline indicator and no repeat marker. Rename and move
      it before reconnecting. A rejected move should show a red error icon.
- [ ] Move and rename a synced task offline, then reconnect. Confirm the
      original disappears and the destination has exactly one copy. Repeat
      with a competing edit at the source and compare both lists in review.
      Forward Email still returned MOVE 404 and source GET 200 with the
      revised path on 17 December. The [published routes](https://github.com/forwardemail/caldav-adapter/blob/c757329e0a480daceeffd89bb2ad4e2700f2902f/routes/calendar/calendar.js#L52-L107)
      omit MOVE. The fallback passed the 24 December reconnect check above.
      The [published DELETE handler](https://github.com/forwardemail/forwardemail.net/blob/972c0bb9076e018c0c42bb2e7cc460493ea51634/caldav-server.js#L4275-L4361)
      appears to ignore If-Match. Keep concurrent deletion tests on a disposable account.

### Batches 6AK–6AM

- [x] **6AK** Check candidate time zones against the device clock on both sides of transitions. Leave ambiguous names unresolved when the offsets disagree.
- [x] **6AL** Check that a title edit preserves partial progress and that an unexpected change in progress cannot silently pass write verification.
- [x] **6AM** Stop recurrence searches at the inclusive end of the rule. Apply positional selection to the whole interval before checking the selected start against the end date.

#### Live check for H36–H37

Use a disposable task list and import [the H36–H37 fixture](../test/fixtures/caldav_6al_6am.ics) once in Betterbird. Sync both clients and check the original tasks before going offline.

- [x] H36 starts at 40% in progress. Rename it in Orlin while offline. After reconnecting and syncing, check the new title and 40% in Betterbird.
- [x] H37 starts on 31 January 2027 and is due 1 February. Complete it once in Orlin while offline. Its next monthly start would be 28 February, past the 15 February cutoff. Expect one completed task and no active successor.
  The Betterbird export contained one H37 with `STATUS:COMPLETED`, `PERCENT-COMPLETE:100`, a completion timestamp and the original rule. The All view still labelled the series as repeating.
- [x] [Batch 6AW](#batch-6aw-offline-sync-checks) verifies the local queue,
      restart and second sync with a simulated server. Repeat on device
      only when investigating sync or recovery behaviour.
- [ ] For 6AK, check a timed reminder against the system clock and zone label in Perth and a daylight-saving zone. Restore the original system zone after testing.

### Batches 6AN and 6AO

- [x] **6AN** Keep the start and deadline in their own zones through
      [offline completions](../test/infrastructure/caldav/icalendar_schedule_preservation_test.dart).
      Calculate a day before the deadline in its zone. Reject a new
      deadline that would decode to the wrong occurrence of a repeated hour.
- [x] **6AO** Check [both zones and the alarm](../test/infrastructure/caldav/caldav_etag_test.dart)
      on a verification GET and a fresh REPORT after HTTP 412, even when the first
      displayed times match. Check [each zone definition](../test/infrastructure/caldav/caldav_schedule_match_test.dart)
      independently when another client advances the same series.

**Local checks · 28 December 2026.** The focused tests below passed.
Orlin also read the H38–H39 fixture through a local test server. H38 kept
both zones and the alarm details after upload. Orlin blocked H39's next
deadline before saving it.

```powershell
flutter test --no-pub `
  test/infrastructure/caldav/icalendar_schedule_preservation_test.dart `
  test/infrastructure/caldav/caldav_etag_test.dart `
  test/infrastructure/caldav/caldav_schedule_match_test.dart `
  --name 'Batch 6A[NO]'
```

#### Live check for H38–H39

- [x] **Betterbird exports · 29 December 2026.** Compared by UID, H38
      retained its identity and advanced from `COUNT=3` to `COUNT=2`. On
      3 October 2027 it starts at 16:00 Perth and is due at 20:00 Sydney
      (17:00 Perth). The alarm kept `TRIGGER;RELATED=END:-P1D`, `REPEAT:2`,
      `DURATION:PT5M` and its custom details. One separate completed copy
      was due on 2 October at 17:00 Perth. H39 remained unchanged at
      `COUNT=2` with no completed copy.

The exports confirm the saved schedules. [Batch 6AW](#batch-6aw-offline-sync-checks)
checks the queue and restart locally. The on-screen warning and actual
notification delivery still need direct observation.

Import [caldav_6an_6ao.ics](../test/fixtures/caldav_6an_6ao.ics) once into
an empty Betterbird test list. Set Windows to Perth and Orlin to **System**
time. All dates below are in 2027. Only the last column uses Sydney time.

| Task | Start | Due | First reminder | Sydney deadline in the active VTODO |
| --- | --- | --- | --- | --- |
| H38 before completion | 2 Oct 16:00 | 2 Oct 17:00 | 1 Oct 17:00 | 2 Oct 19:00 |
| H38 after one completion | 3 Oct 16:00 | 3 Oct 17:00 | 2 Oct 18:00 | 3 Oct 20:00 |
| H39 throughout | 2 Apr 23:30 | 3 Apr 00:30 | 3 Apr 00:15 | 3 Apr 03:30 |

- [ ] **On device**, check H38's reminder against the table before and
      after completing it once. Sydney's clock moves forward on 3 October,
      so the reminder is 23 hours before the new deadline. Try completing
      H39 once. Its next deadline would be the second 02:30 in Sydney on
      4 April. Expect a warning and no change to H39. Stay online for
      these checks.

When retesting import or sync behaviour, compare the original and saved
exports. Both tasks should keep `Australia/Perth` for `DTSTART` and
`Australia/Sydney` for `DUE`. H38's completed copy should have its own
UID and no alarm or repeat. Check the active alarm retains
`X-ORLIN-TEST:H38` and compare the other fields with the results above.

### Batches 6AP and 6AQ

- [x] **6AP** Keep UTC and named times on their respective fields through
      [renames and two offline completions](../test/infrastructure/caldav/icalendar_schedule_preservation_test.dart).
      Reject a second-pass deadline in Sydney's repeated hour even with a
      UTC start. Verify [both fields](../test/infrastructure/caldav/caldav_schedule_match_test.dart)
      after a conditional update.
- [x] **6AQ** Show the [first open occurrence](../test/infrastructure/caldav/icalendar_occurrences_test.dart)
      when the deadline uses a different zone. Calculate an END reminder
      using that deadline's calendar. Keep exclusions, additions and
      overrides on the start's clock. Verify the master and the new
      exclusion on [GET and REPORT](../test/infrastructure/caldav/caldav_etag_test.dart).

**Local checks · 29 December 2026.** All 28 focused tests passed, including
renaming, advancing and reloading each H40–H42 task on a local test server.

```powershell
flutter test --no-pub `
  test/infrastructure/caldav/icalendar_schedule_preservation_test.dart `
  test/infrastructure/caldav/icalendar_occurrences_test.dart `
  test/infrastructure/caldav/caldav_schedule_match_test.dart `
  test/infrastructure/caldav/caldav_etag_test.dart `
  --name 'Batch 6A[PQ]'
```

#### Live check for H40–H42

Import [caldav_6ap_6aq.ics](../test/fixtures/caldav_6ap_6aq.ics) once into
an empty Betterbird test list. Use Perth on Windows and **System** time
in Orlin. All dates in the table are October 2027 in Perth.

| Task | First open deadline | First reminder | Due after one completion | Next reminder |
| --- | --- | --- | --- | --- |
| H40 UTC start | 2 Oct 17:00 | 1 Oct 17:00 | 3 Oct 17:00 | 2 Oct 18:00 |
| H41 UTC deadline | 2 Oct 17:00 | 1 Oct 17:00 | 3 Oct 16:00 | 2 Oct 16:00 |
| H42 Excluded start | 3 Oct 17:00 | 2 Oct 18:00 | 4 Oct 17:00 | 3 Oct 17:00 |

- [x] On 29 December 2026 the initial and renamed exports retained
      the original UTC fields, zone IDs and H42 exclusion. H42 skipped
      2 October.
- [x] After one completion each, the screenshots matched the expected
      dates. The final export contained three active series with their
      original UIDs and three distinct completed copies. These checks
      do not establish restart behaviour, sync count or alarm delivery.
- [x] H40 and H41 keep `COUNT=2` and all three keep
      `TRIGGER;RELATED=END:-P1D`. On 3 October H40 starts at 08:00 UTC
      and is due at 20:00 Sydney. H41 starts at 18:00 Sydney and is due
      at 08:00 UTC. H42 keeps its original 2 October start, deadline and
      `COUNT=3`, with 16:00 Perth excluded on both 2 and 3 October.

### Batch 6AR single task deletion

- [x] **6AR** Use the task displayed in the [confirmation dialog][widget]
      for both individual and bulk deletion. [SQLite tests][cache] cover
      stale ETags, a replacement UID or URI, both sides of an unfinished
      move and resources with unrelated tasks or ambiguous overrides.
      Refuse a hidden `RDATE` series. Dates in `VTIMEZONE` do not count.
- [x] [Check older queued deletions](../test/infrastructure/caldav/caldav_discovery_service_test.dart)
      before sending DELETE. If the cached source is missing, verify the
      original UID and strong ETag on GET. A new revision or unsafe
      resource must receive no DELETE.

**Local checks · 29 December 2026.** The widget, repository and HTTP tests
passed with simulated calendar data. No live account is needed for these
checks.

```powershell
flutter test --no-pub `
  test/widget_test.dart `
  test/infrastructure/local_database/sqlite_repositories_test.dart `
  test/infrastructure/caldav/caldav_discovery_service_test.dart `
  --name 'task Delete|single and bulk delete|queued DELETE'
```

### Batch 6AS start-relative reminders

Keep an imported alarm relative to the start when completing a recurring
task, including a trigger with an implicit `RELATED=START`. Preserve the
alarm's original units and details. A day in the start zone can be 23 or 25
hours across a daylight saving change. Keep the existing safeguards when the
original anchors or the selected trigger cannot be identified safely.

#### Live check for H43

Use [caldav_6as.ics](../test/fixtures/caldav_6as.ics) once in a test list.
Stay online with Orlin set to System and Windows set to Perth.

1. Import in Betterbird and let Orlin pick up H43. Check the deadline is
   **2 Oct 2027 at 17:00** and the reminder is **1 Oct at 16:00**.
2. Complete H43 once in Orlin. Sync once and refresh Betterbird. Check for
   one completed copy due **2 Oct at 17:00** and one active task due
   **3 Oct at 16:00** in Perth. Its reminder should be **2 Oct at 16:00**.
3. Export the test list once for comparison. The active series should have
   a Sydney start of 3 Oct at 18:00, a UTC deadline of 08:00, two occurrences
   remaining and a one-day reminder relative to the start.

For routine calendar checks, skip disconnecting, restarting and syncing a
second time. [Batch 6AW](#batch-6aw-offline-sync-checks) covers those steps.

H43 passed the visible Perth deadline and history checks. Orlin advanced
from 2 October 2027 at 17:00 to 3 October at 16:00. Betterbird showed
the series and one completed copy due 2 October at 17:00. The automated
round trip checks the alarm trigger and remaining count separately.

### Batch 6AT queued deletion during a move

Check the move journal again before sending a queued task deletion. Keep
the verified destination while a move is unfinished, even when the deletion
was queued by an older version. Exercise this with a simulated CalDAV server
and a manual retry. No live deletion test is required.

### Batch 6AU all-day start reminders

- [x] [Preserve an all-day START alarm](../test/infrastructure/caldav/icalendar_schedule_preservation_test.dart)
      when the start and deadline advance by the same number of calendar
      days. Resolve each midnight separately across both Sydney clock
      changes. On GET and REPORT detect a switch to END or an absolute
      trigger even if the displayed reminder still matches.
- [x] Refuse to advance an ambiguous alarm, equal or reversed dates,
      a mix of dates and times, or a changed interval.

#### Live check for H44

Stay online with Windows set to Perth and Orlin set to **System**.
All dates are in October 2027.

1. Import [caldav_6au.ics](../test/fixtures/caldav_6au.ics) once into an
   empty Betterbird test list. H44 starts on **3 Oct**, is due **5 Oct**
   and has a reminder on **2 Oct at 18:00**.
2. Complete H44 once in Orlin. Sync once and refresh Betterbird. Expect
   one completed copy due **5 Oct** and one active task due **6 Oct**.
   Its reminder should be **3 Oct at 18:00**.
3. Export the test list once. The active series should keep its original
   UID and six-hour START alarm (`TRIGGER:-PT6H`). Expect the new dates
   `DTSTART;VALUE=DATE:20271004` and `DUE;VALUE=DATE:20271006` with
   `RRULE:FREQ=DAILY;COUNT=2`.

### Batch 6AV client examples

- [x] [Round-trip four synthetic examples](../test/infrastructure/caldav/caldav_client_round_trip_test.dart)
      through a loopback server. Rename the task once and compare every
      unfolded line in the original REPORT, conditional PUT, verification
      GET and fresh REPORT. The server refolds the title on upload.

| Example | Fields checked alongside the rename and revision times |
| --- | --- |
| [Betterbird](../test/fixtures/caldav_6av_betterbird.ics) | Completed override and alternate description |
| [Apple Reminders](../test/fixtures/caldav_6av_apple_reminders.ics) | Corrected all-day start, unchanged deadline, exclusion and sort order |
| [Thunderbird](../test/fixtures/caldav_6av_thunderbird.ics) | Zoned deadline, display alarm, acknowledgement and snooze |
| [Nextcloud](../test/fixtures/caldav_6av_nextcloud.ics) | Parent relationship, categories and hidden subtasks setting |

These examples use fictional values. See [Batch 6AZ](#6az--client-exports)
for the separate checks with sanitised client exports.

### Batch 6AW offline sync checks

- [x] [Run H36–H44 locally](../test/features/tasks/application/offline_recurrence_sync_test.dart).
      Fail an upload, close and reopen SQLite, then sync twice against a
      loopback server. Check the original ETags, conditional creates and
      empty queue. The second sync must send no writes.
- [x] Preserve H36's 40% progress on rename. Finish H37 without a
      successor. Keep H38's two zones and alarm details. Reject H39's
      ambiguous deadline before queuing anything and verify that neither
      sync changes it. For H38 and H40–H44, keep one active series and
      one completed copy with its own UID and no alarm or repeat.

Repeat offline and restart steps manually when the queue, recovery or
provider behaviour changes, or when investigating a failed sync or
duplicates. Routine calendar checks can stay online.

**Local checks · 29 December 2026.** All 22 focused tests passed across
6AU, 6AV and 6AW. To repeat them locally, run the following commands.

```powershell
flutter test --no-pub test/infrastructure/caldav/icalendar_schedule_preservation_test.dart --name 'Batch 6AU'
flutter test --no-pub test/infrastructure/caldav/caldav_client_round_trip_test.dart
flutter test --no-pub test/features/tasks/application/offline_recurrence_sync_test.dart
```

### H44 manual result and remaining verification

H44 passed in Orlin and the Betterbird export. Completing the occurrence due
5 October 2027 left a single active task starting 4 October, due 6 October,
with two daily occurrences remaining and the original six-hour start reminder.
The completed copy has its own UID, the original due date and no repeat or alarm.
H43 retained its active and completed copies. This checks the calendar data.
Notification delivery needs a device check.

#### 6AX — Recurrence completion

- [x] Prevent a series with its only occurrence excluded from reopening.
  Cover both recurrence projection and the SQLite path.
- [x] **H07 and H09 · 29 December 2026.** In the [SQLite and simulated
  server replay](../test/infrastructure/caldav/caldav_recurrence_review_test.dart),
  adding only `X-APPLE-SORT-ORDER` left both deadlines on 21 January 2027.
  Setting each `DTSTART` equal to its `DUE` while retaining H07's 19 January
  exclusion moved H07 to 20 January. H09 stayed due on 21 January. After
  restart Orlin blocked H07 completion without creating history or sending
  a write. Restoring the original dates restored the 21 January deadline.
- [ ] **R20** remains open. Use disposable copies of [H07 and H09](../test/fixtures/phase6c-recurrence.ics)
  with fresh UIDs. Compare the server's `DTSTART`, `DUE` and `EXDATE` after
  import and after syncing each client separately. The [original timestamps](#batch-6d-reminders-completion)
  cannot establish which client changed the dates.
- [x] **H23 and H25.** Renaming each series preserved both remaining
  occurrences across a restart and two syncs. When the simulated server
  instead returned H23 a week later or H25 as daily with one occurrence,
  Orlin retained the local schedule for review. The [H23 server master](#batches-6v-to-6x-missing-times-multiple-times-and-week-numbers)
  and a [Betterbird edit of a disposable H25](#batches-6y-to-6aa-time-positions-and-filtered-weeks)
  still need checking.
- [x] **H30–H35.** After reopening SQLite offline, six changes remained
  queued. The first sync sent six PUTs for the advanced H31, its completed
  copy and four renames. The second sent none. All seven tasks matched
  the expected state with an empty queue.

Run the H07/H09, H23/H25 and H30–H35 checks with
`flutter test --no-pub test/infrastructure/caldav/caldav_recurrence_review_test.dart`.

#### 6AY — Reminders and attachments

- [x] Check stale notifications after date removal, cancelled tasks,
  fractional-minute reminder labels, G06 scheduling and rename, and
  G01/G02 file transfers with a simulated picker.
- [x] **G06.** A [rename before the reminder](../test/features/tasks/application/notifications/notification_reconciling_task_repository_test.dart)
  replaced both pending titles. A later rename replaced only the due
  notification. A second sync scheduled nothing extra. A [simulated Windows
  scheduler](../test/infrastructure/notifications/flutter_local_task_notification_gateway_test.dart)
  kept both times in Sydney's summer and winter. A local Windows zone check
  returned `Australia/Perth`. Device delivery in a daylight-saving zone
  remains open.
- [x] **G01/G02.** [Widget tests](../test/app/startup/task_attachment_list_test.dart)
  preserved the preview after a simulated permission error, hid the private
  path and allowed a successful save on retry. A download that finished in
  the background required a new tap after resuming.
- [x] **DR01 · 29 December 2026 (G06/E03).** Orlin showed a daily task
  due at 12:07 with a reminder 15 minutes before. iOS Reminders showed
  11:52 daily and alerted at 11:52 under **DR01 Renamed**. Orlin later
  showed **DR01 Renamed** with **Every day**, **Today 12:07** and
  **15 minutes before**.
  The tester reported a Windows alert under **DR01** and attributed it
  to delayed sync. The exact Windows alert time and whether the rename
  reached Windows before the alert remain unverified.
- [ ] Record Betterbird's label and alert time and compare zone names.
  Confirm the rename in Orlin before the next Windows reminder and record
  its title and delivery time.
- [ ] Verify the native save picker on Android, iOS and macOS.

#### 6AZ — Client exports

- [x] Replay the [sanitised Betterbird H44 export](../test/fixtures/caldav_6az_betterbird.ics)
  alongside the synthetic client fixtures. The completed copy stayed
  separate and unchanged when the active series was renamed.
- [x] Exercise the [optional export tests](../test/infrastructure/caldav/caldav_client_export_test.dart)
  with the three synthetic 6AV samples. Each passed the initial REPORT,
  conditional PUT, verification GET and fresh REPORT in memory.
- [ ] [Check sanitised exports](../docs/CALDAV-EXPORT-CHECKS.md) from
  Thunderbird, Apple Reminders and Nextcloud. Keep private calendar
  exports out of source control.

#### 6BA — Server verification

- [x] Reject a task REPORT containing a resource outside the requested list.
  Tests cover sibling and nested paths, the collection itself and equivalent
  %40 and @ paths. A failed refresh preserves SQLite tasks, CTag and sync
  token until a valid retry succeeds.

**29 December 2026.** The [isolated tests](../test/infrastructure/caldav/isolated_caldav_server.dart)
check discovery, creation, editing, completion, reopening, moving and
deletion. A refused edit must survive reopening SQLite while the other
list syncs. Refused edits and deletes must stay queued until access
returns and the user retries. The tests check status, duration and
redaction in the app's log store.

- [x] [Radicale 3.9.4](../docs/DEVELOPMENT.md#disposable-radicale-integration-test)
  passed the lifecycle and recovery checks. Read-only PUT and DELETE
  returned 403.
- [x] [Baïkal 0.13.1](../docs/DEVELOPMENT.md#disposable-baïkal-and-nextcloud-integration-tests)
  passed the same checks with Digest-only sign-in. Read-only PUT and
  DELETE returned 403.
- [x] **Nextcloud 33.0.12** returned 404 for read-only PUT and DELETE.
  A fresh GET returned 200 with the same strong ETag and UID. Orlin now
  pauses both changes for retry. The lifecycle and recovery checks
  passed after this fix.
- [x] [Request tests][etag] verify a single uncached GET after a 404 on
  a conditional edit or deletion. A changed ETag or UID requires review.
  A GET returning 404 or 410 confirms absence and lets a deletion finish.
  Creation still uses `If-None-Match: *` without the extra GET.

The three server runs used HTTP on loopback.

**31 December 2026.** Seven additional local tests passed.

- [x] [Opt-in OpenSSL tests](../docs/DEVELOPMENT.md#loopback-caldav-tls-tests)
  verified discovery over loopback HTTPS with a trusted server certificate.
  An untrusted issuer or the wrong host stopped the request before credentials
  reached the server. The client also stopped after one simulated handshake
  failure.
- [x] [Two calendar homes on loopback](../test/infrastructure/caldav/caldav_multi_home_sync_test.dart)
  shared a task UID and filename. After restart and a change in home order,
  only the intended task received the edit. A failed second REPORT kept both
  cached lists intact until retry.
- [x] [The About widget test](../test/app/settings/caldav_log_viewer_test.dart)
  showed simulated PUT and DELETE refusals (403 and 404) and the follow-up
  GETs (200). **View logs** and **Copy logs** returned identical redacted
  text with methods, statuses and timings.

**Remaining live server checks** — use a disposable account.

- [ ] Discover and sync over HTTPS with the server's normal certificate.
- [ ] On a server advertising multiple calendar homes, confirm lists from
  each home appear and a test edit reaches only the intended list.
- [ ] After a refused write, open **Settings → About → View logs**.
  Confirm the method, status and duration appear without credentials,
  account or task details, paths or raw server messages.

The routine offline restart and repeated sync are covered by the automated
SQLite replay. Repeat them manually when investigating an offline failure
or changing queue or recovery behaviour.

## Done

Earlier write-side review, retained as implementation history. The open
checklists above cover remaining cases, including R18 and the device checks.
The last entry supersedes the earlier UTC-only policy.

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
      writer now enforces C07 and drops `DURATION` when a due is written.
- [x] **A repeating task was written without `DTSTART`** (required with `RRULE`,
      §3.8.2.4). See C06 and C07 for repeats with and without a deadline.
- [x] **`UNTIL` of the wrong kind** (§3.3.10). See C08 for the current
      rules based on the start.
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
  `LAST-MODIFIED`, containing `DTSTART;VALUE=DATE` and no `DUE`. Orlin now
  shows the start independently of the empty deadline (R17).
