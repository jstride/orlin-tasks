# Architecture

## Purpose

orlin is a Flutter application for task management using CalDAV and the iCalendar vTODO specification.

Version 1 supports one or more CalDAV accounts and uses a local SQLite cache for offline resilience.

The architecture must remain flexible enough to support future local-only mode without a major redesign.

## Core principles

- CalDAV is the primary source of truth in version 1.
- Local storage is a cache, sync queue and recovery layer.
- UI code must not talk directly to CalDAV, SQLite or platform credential stores.
- Sync logic must be isolated from UI and state management.
- All data access must pass through repositories.
- Open standards are preferred over proprietary APIs.
- Sensitive data must be encrypted at rest where practical.
- Credentials must use platform secure storage.
- The application must support iOS, Android, Windows and macOS desktop.
- Web and Linux are out of scope for version 1 and should not drive
  implementation decisions.

## High-level architecture

```text
Flutter UI
  ↓
Riverpod providers
  ↓
Application services / use cases
  ↓
Repository interfaces
  ↓
CalDAV service + SQLite cache + secure credential store
  ↓
Remote CalDAV server + local device storage
```

## Layers

### UI layer

Responsible for:

- Rendering screens and widgets
- Handling user gestures
- Displaying loading, error and empty states
- Observing Riverpod providers

The UI layer must not:

- Call CalDAV services directly
- Open databases directly
- Store credentials
- Implement sync logic
- Contain complex business rules

Initial screens:

- Account setup screen
- Task list screen
- Task editor screen
- Settings screen

### State layer

Riverpod is used for state management and dependency injection.

Responsibilities:

- Expose task state to widgets
- Expose account setup state
- Expose sync state
- Coordinate calls into application services and repositories

Provider rules:

- Keep providers small and focused.
- Avoid global mutable state.
- Prefer simple providers before code generation.
- Do not put CalDAV or database implementation details in providers.

### Application service layer

Application services represent user-level actions and workflows.

Examples:

- `SetUpCalDavAccount`
- `LoadTasks`
- `CreateTask`
- `UpdateTask`
- `DeleteTask`
- `CompleteTask`
- `SyncTasks`

Responsibilities:

- Coordinate repository calls
- Apply business rules
- Handle expected failure modes
- Keep UI code simple

Application services should be plain Dart classes where practical.

### Repository layer

Repositories define stable interfaces for data access.

Initial repositories:

- `TaskRepository`
- `AccountRepository`
- `SyncStateRepository`

Repositories hide whether data comes from:

- CalDAV
- SQLite cache
- Secure storage
- Future local-only storage

The UI and provider layers should depend on repository interfaces, not implementation details.

### Remote service layer

The CalDAV service is responsible for protocol-specific operations.

Responsibilities:

- Authenticate against a CalDAV server
- Discover task collections where practical
- Fetch task resources
- Create vTODO resources
- Update vTODO resources
- Delete vTODO resources
- Track ETags and sync metadata
- Preserve server-supplied vTODO properties that Orlin does not model when an
  existing task is updated
- Handle HTTP/WebDAV/CalDAV errors

The CalDAV service must not know about Flutter widgets.

The account's configured HTTPS origin defines where Orlin may send credentials.
Each request checks the scheme, host and effective port, including requests to
cached URLs. URLs containing user info or fragments are refused. The HTTP client
does not follow redirects automatically. During account validation Orlin can
send a fresh PROPFIND after up to five same-origin redirects. A provider that
redirects to another host requires the user to enter the destination URL.
An explicitly unauthenticated principal fails setup and reconnection.

The WebDAV reader decodes the response bytes and checks namespaces, structure,
resource statuses and property statuses. A missing optional property is allowed.
An incomplete task REPORT fails the refresh before any new snapshot or tokens
are stored. A valid empty REPORT still represents an empty result. List edits
stay queued until PROPPATCH confirms every requested property.

Relative CalDAV reminders use DTSTART by default, or DUE for RELATED=END.
When DUE is absent, DTSTART plus DURATION supplies the end anchor. Calendar
days/weeks respect the anchor timezone's daylight-saving changes; hours and
smaller units are elapsed time. Invalid or out-of-range durations remain unset.
Cached objects only force a collection re-fetch for reminder recovery when the
same parser can resolve their relative alarm, so unsupported alarms do not
bypass unchanged collection markers on every sync.

### Local storage layer

SQLite is used as the local cache and offline resilience layer.

Responsibilities:

- Cache remote tasks
- Store normalized task records
- Store device-local manual task order for Today drag-and-drop. This ordering
  resolves tasks that share a due time and is never serialized as a fabricated
  CalDAV due time.
- Store sync metadata
- Cache the last server-supplied iCalendar object so offline edits can retain
  unmodelled vTODO properties on their next upload
- Store pending local changes
- Support offline reads
- Support queued writes while offline

The local database should be designed so future local-only mode can use the same storage layer as a primary source of truth.

### Secure storage layer

Secure storage is used for credentials and secrets.

Responsibilities:

- Store CalDAV username if required
- Store CalDAV password or app password
- Store tokens if later supported
- Store encryption keys if required

Platform expectations:

- iOS: Keychain
- Android: Keystore
- Windows: Credential Manager or equivalent

Do not store credentials in SQLite, SharedPreferences or logs.

The Accounts page shows each account's username read-only. It is read from the
secure credential store through `accountUsernameProvider` (widgets never touch
the store), is only displayed, and is never logged. Passwords are never read
back for display.

### On-device notifications

Task notifications are generated and reconciled on device from local task data.
The notification layer sits behind `TaskNotificationService` and
`TaskNotificationGateway`; widgets and CalDAV services do not schedule
notifications directly.

Version 1 notification rules:

- Explicit task reminders (`Task.reminderAt`, round-tripped as vTODO `VALARM`)
  schedule reminder notifications.
- Tasks with a due date/time schedule due notifications. If both `reminderAt`
  and `dueAt` are present, both notifications are scheduled unless they resolve
  to the same instant.
- Date-only due tasks (`dueIsDateOnly`) receive a 09:00 notification on that
  calendar day in the device's own zone (not 09:00 UTC, which is the afternoon
  in Perth).
- Completed tasks, deleted tasks, pending-delete tasks and already-overdue
  reminder times are not eligible.
- Notification IDs are stable FNV-1a hashes of the local task identity plus
  notification kind so edits replace previous scheduled notifications.
- Scheduled notifications are rebuilt after task create, edit, completion,
  delete and CalDAV sync snapshots. Removed or no-longer-eligible tasks are
  cancelled immediately.

Package decision:

`flutter_local_notifications` remains the preferred platform gateway for the
native implementation because it supports Android, iOS and Windows, uses native
Windows toast notifications through C++/WinRT, and provides local scheduling,
permission APIs and notification tap payloads. The current package version
reviewed on June 25, 2026 was `22.0.1`.

Platform constraints that affect v1:

- The latest package line requires a recent Flutter SDK. Do not add or upgrade
  the dependency until the repository Flutter SDK is updated and `pubspec.lock`
  can be refreshed successfully.
- Android scheduled notifications require manifest/Gradle setup, boot receiver
  support for rehydration after reboot and careful handling of exact-alarm
  permissions on recent Android versions. Some OEM background restrictions can
  still prevent scheduled notifications from firing reliably.
- iOS keeps only the soonest 64 pending local notifications per app and silently
  discards the rest. `TaskNotificationService` therefore schedules a **reminder
  budget**: the soonest 60 reminders across all tasks (four slots stay free for
  the test and overdue-summary notifications), on every platform so behaviour
  does not branch by OS. Each task change, deletion and sync snapshot runs a
  budget pass over all tasks (pure Dart, cheap); it reschedules the changed
  tasks in full and touches any other task only when the budget moves its
  reminders in or out, so a freed slot is refilled by the next soonest
  reminder. The service remembers what it scheduled for the life of the
  process; on launch that memory is empty, so the first sync reschedules every
  task with a future reminder. A reminder whose time has passed is never
  cancelled by a budget pass, so a delivered notification stays in the
  notification centre. Reminders beyond the budget fire only if the app is
  opened (or syncs) before their turn: there is no background refresh in v1.
- Windows uses native toast notifications. Reliable cancellation and active
  notification inspection require package identity, so production Windows
  releases should use MSIX or equivalent packaging. Repeating notifications are
  not supported on Windows by the package.
- Notification payloads should identify the local task only, for example
  `task:<localId>`, so tapping a toast can route to the relevant task without
  embedding sensitive task details.
- Android uses a `task_reminders` notification channel with the platform
  reminder category. Scheduling uses inexact reminders by default so the app
  does not require exact-alarm permissions for v1.
- iOS and macOS permissions are not requested during plugin initialisation;
  permission prompts are deferred until reminders are enabled or a test
  notification is requested. Apple initialization with permission requests
  disabled returns false in plugin 23.0.2; this is an authorization result,
  not a setup failure. Explicit permission requests are checked on each use
  so denial and subsequent changes in system settings are respected.
  Missing Apple implementations and initialization timeouts fail explicitly
  and remain retryable. Apple authorization requests wait for the native
  accept/deny response without a timeout; concurrent requests share that
  pending response. Diagnostics record the stage and exception type, not task data.
  iOS forwards notification-center callbacks through FlutterAppDelegate;
  macOS uses the plugin's existing delegate registration.
- Notification preferences, such as enabling reminders and choosing the
  due-date fallback timing, are local app preferences stored outside CalDAV
  task fields so they do not affect vTODO interoperability.

## Version 1 data flow

### Account setup

```text
Account setup screen
  ↓
Account setup provider
  ↓
SetUpCalDavAccount service
  ↓
CalDavService validates credentials and discovers task collections
  ↓
AccountRepository stores non-secret account metadata
  ↓
SecureCredentialStore stores credentials
  ↓
Initial sync begins
```

### Loading tasks

```text
Task list screen
  ↓
Task list provider
  ↓
TaskRepository
  ↓
SQLite cache returns local task list immediately
  ↓
Sync service refreshes from CalDAV when available
  ↓
Provider emits updated state
```

### Creating or editing a task

```text
Task editor screen
  ↓
Task provider / use case
  ↓
TaskRepository
  ↓
Write pending change to SQLite
  ↓
Attempt CalDAV sync if online
  ↓
Update local sync metadata after success
```

Offline behaviour:

- Local changes are written to SQLite.
- Pending changes are queued.
- UI clearly indicates unsynced changes where needed.
- Sync retries later.

## Source of truth model

For version 1:

- CalDAV server is the primary source of truth.
- SQLite is the local cache and pending-change queue.

However, the model must not make local-only mode impossible.

Remote rows use account-scoped local keys. The raw CalDAV URLs stay in
`collectionUrl` and `remoteUri` for network requests. SQLite upgrades the
old URL keys, list references and list preferences in one transaction.
Unsynced draft IDs stay unchanged. During the upgrade session the reminder
service can replace pending notifications matching the old ID and payload.
Previously overwritten data cannot be reconstructed from a missing row.

Tasks retain both their desired list and their last confirmed server list.
Changing the list of a pending create sends its first PUT to the new list.
For an existing resource, sync issues a same-account MOVE with the source
ETag and `Overwrite: F`. It checks the destination by GET and saves the new
identity before uploading any further edits. A failed verification leaves
the moved task pending without a usable ETag.
If a retry suggests that a previous MOVE may already have succeeded, Orlin
checks that the source is gone and that the destination has a strong tag,
the same UID and equivalent unfolded calendar data before adopting it.

Suggested task identity fields:

- `localId`
- `accountId`
- `collectionId`
- `remoteUri`
- `uid`
- `etag`
- `lastModified`
- `syncStatus`

## Initial domain model

### Task

Represents a vTODO-backed task.

Suggested fields:

- `localId`
- `accountId`
- `collectionId`
- `remoteUri`
- `uid`
- `etag`
- `title`
- `description`
- `status`
- `dueAt`
- `dueIsDateOnly`
- `reminderAt`
- `recurrenceRule`
- `priority`
- `completedAt`
- `createdAt`
- `updatedAt`
- `lastSyncedAt`
- `syncStatus`

Due dates are one of two things, and `dueIsDateOnly` says which:

- **Timed** (`dueIsDateOnly == false`): `dueAt` is an instant, stored in UTC.
  The vTODO is `DUE;TZID=…` in the device's zone with a matching `VTIMEZONE`,
  so other apps show the local time and a repeat's time of day follows daylight
  saving. If the zone cannot be resolved it is `DUE:…Z` (see *CalDAV
  serialization rules*).
- **Date-only** (`dueIsDateOnly == true`): `dueAt` is a calendar day with no
  time and no zone, held as `DateTime.utc(y, m, d)` so its year, month and day
  read back the same in every zone. The vTODO is `DUE;VALUE=DATE`. It is never
  converted to local time: `AppDateTimeFormatter.dueInstant` maps it to midnight
  of that day in the display zone for the date methods to read.

The flag is stored (`tasks.due_is_date_only`), never inferred from the clock
value. A timed due can land on exactly 00:00 UTC (8am in Perth), and an
inferred "midnight means date-only" rule showed such a task with no time and
wrote it back to the server as `VALUE=DATE`, dropping the time. Consequently a
timed 00:00 local is a valid value. `Task.copyWith(dueAt: …)` resets the flag to
timed unless the caller passes `dueIsDateOnly`, so a stale flag cannot follow a
new due value.

The column was added with a one-time backfill: a due at exactly 00:00:00 UTC
stays date-only (as it was displayed), unless the cached server copy shows a
timed `DUE` (`DUE;TZID=…`, `DUE:…T…`), which proves it was timed.

Version 1 should only expose fields that map cleanly to CalDAV/vTODO.

Avoid adding app-only task features until the core sync model is stable.

Interoperable task metadata mappings:

- Due dates use vTODO `DUE`: a `DATE` value (`VALUE=DATE`, or an 8-digit value)
  is a date-only due; a `DATE-TIME` value is a timed due.
- Reminders use iCalendar `VALARM`. With a timed due the `TRIGGER` is an offset
  from the due (`RELATED=END`); otherwise it is an absolute time in UTC (RFC 5545
  §3.8.6.3 does not allow a `TZID` on a trigger). See *CalDAV serialization
  rules*.
- Repeat settings use vTODO/iCalendar `RRULE`.
- Flagged tasks use vTODO `PRIORITY`; any non-zero priority is treated as
  flagged in smart lists, with `1`, `5` and `9` displayed as high, medium and
  low.

### Account

Represents one configured CalDAV account in version 1.

Suggested fields:

- `accountId`
- `displayName`
- `serverUrl`
- `principalUrl`
- `homeSetUrl`
- `createdAt`
- `updatedAt`

Secrets are not stored in this model.

### Task collection

Represents a CalDAV task collection/list.

Suggested fields:

- `collectionId`
- `accountId`
- `displayName`
- `collectionUrl`
- `syncToken`
- `ctag`
- `lastSyncedAt`

## Sync states

Suggested task sync states:

- `synced`
- `pendingCreate`
- `pendingUpdate`
- `pendingDelete`
- `syncConflict`
- `syncError`

Version 1 should avoid complex conflict resolution UI unless required.

Safe default:

- Never silently discard local changes.
- Never silently overwrite remote changes.
- Preserve enough metadata to recover.

### Conflicts, ETags and upload acknowledgements

- Creation uses `If-None-Match: *`. Updates and deletes require a strong
  ETag in `If-Match`. A successful PUT with a strong response tag stores
  that tag and the exact submitted calendar together. A missing or weak tag
  requires a full GET and a strong tag for that representation. A differing
  edit or failed verification triggers conflict recovery.
- A changed ETag replaces a clean cached task even if the server clock is
  behind. The snapshot protects pending edits and unresolved conflicts.
- A matching 409 or 412 saves the server version with the unsent local row in
  `tasks.conflict_data` inside the snapshot transaction. If the refresh or
  transaction fails, the queued edit survives. **Compare versions** in task
  details lets the user defer, accept the server copy or retry their changes
  against its ETag. A pending deletion requires an explicit choice too.
  A subsequent refresh can update the server version while retaining the
  local draft. A decision based on an older ETag requires a new review.
  Legacy review markers without a saved draft can clear on refresh.
- Upload acknowledgement re-reads the current row in a transaction. A
  concurrent edit inherits the returned identity, source and ETag and stays
  queued. If a draft was deleted during creation, the returned server object
  is queued for conditional deletion. Rekeying the row and saving its new
  state commit together.
- A detail edit (title, notes, list, due, repeat, reminder, priority, Undo of a
  due change) is applied to the **latest stored copy** of the task, taking only
  the fields that edit owns (`_mergeDetailEdit`). The UI may hold an older
  snapshot — an open detail page, an Undo snackbar — and saving that whole
  snapshot would revert earlier edits and send an outdated ETag, which the
  server rejects as a conflict. The compact task-detail page also follows the
  live cached task by `localId`, so it never shows a stale copy.

- A push the server refuses for good (HTTP 404 / 405 / 410 — typically a task
  created in a list that no longer exists) does **not** abort the sync. The task is
  kept on the device, marked `syncError` and reported on the sync summary; a
  manual sync resets it to pending and tries again, an automatic one does not (or
  it would fail on every pass). Timeouts, 5xx and authentication failures still
  stop the sync, because they may pass.
- A list the server no longer returns is **never deleted automatically**. The sync
  summary reports it (with how many tasks it holds and how many have unsynced
  changes) and the UI asks the person: move its tasks to another list (they are
  re-created there as pending creates, since the server has nothing to move) or
  delete the list and its tasks from the device. An empty server answer is ignored
  rather than read as "every list was removed". Neither choice contacts the server.
- Background: the app log is appended one write at a time; concurrent appends used
  to interleave and cut lines in half, hiding server error bodies.

## Suggested folder structure

```text
lib/
  main.dart

  app/
    orlin_app.dart
    theme/
      app_theme.dart

  core/
    errors/
      app_error.dart
    result/
      result.dart
    security/
      secure_credential_store.dart
    time/
      clock.dart

  features/
    account_setup/
      application/
      data/
      domain/
      presentation/

    tasks/
      application/
      data/
      domain/
      presentation/

    settings/
      presentation/

  infrastructure/
    caldav/
      caldav_client.dart
      caldav_discovery_service.dart
      caldav_task_mapper.dart

    local_database/
      app_database.dart
      task_tables.dart

    secure_storage/
      platform_secure_storage.dart
```

This structure can change, but changes should preserve the same layer boundaries.

## Dependency guidance

Do not add a CalDAV package until platform support and maintenance have been checked.

If no suitable cross-platform CalDAV package exists, prefer:

- Lightweight HTTP/WebDAV client code
- Pure Dart XML parsing
- Clear protocol abstractions
- Tests around request/response handling

Any package added must be checked against AGENTS.md dependency rules.

Initial dependency decisions:

- Use `http` for CalDAV/WebDAV requests instead of a CalDAV-specific package.
  It is maintained by the Dart team, supports iOS, Android, Windows and macOS, and
  keeps protocol behavior explicit and testable behind `CalDavDiscoveryService`.
- Use `xml` for CalDAV/WebDAV XML response parsing. It is pure Dart, supports
  iOS, Android, Windows and macOS, and avoids ad hoc XML string parsing.
- Use `flutter_secure_storage` behind `SecureCredentialStore` for credentials.
  It supports iOS, Android, Windows and macOS and keeps platform secure storage isolated
  from UI, providers and application services.
- Use `sqlite3` directly for the local cache. Version 3 bundles SQLite for iOS,
  Android, Windows and macOS through Dart native hooks, keeps the storage layer explicit,
  and avoids introducing a larger ORM before the sync model is stable.
- Use `path_provider` to locate the application support directory for the SQLite
  database. It is maintained by the Flutter team and supports the version 1
  target platforms.
- Use `material_symbols_icons` for UI iconography. It supports iOS, Android and
  Windows and macOS, uses the Apache-2.0 licence, depends only on Flutter, and aligns with
  the project design system in `docs/DESIGN.md`.
- Use `package_info_plus` behind `AppVersionSource`
  (`lib/core/app_info/app_version.dart`) to show the installed build's version
  on About. A hard-coded constant drifted from `pubspec.yaml` and could never
  show the CI `--build-number`. Flutter has no API for this. The package is
  Flutter Community (plus_plugins), BSD-3-Clause, and supports iOS, Android,
  Windows and macOS: native code on iOS/macOS/Android, pure Dart FFI reading the
  exe's version resource on Windows. It adds one transitive package (its
  platform interface); its other dependencies were already in the lock file. It
  has no telemetry, and its only network code is the web implementation (not a
  target). If it is abandoned, `AppVersionSource` can be implemented with a
  build-time `--dart-define` instead.

## CalDAV implementation notes

The CalDAV implementation should investigate:

- RFC 4791 CalDAV
- RFC 5545 iCalendar
- vTODO support
- PROPFIND discovery
- REPORT queries
- ETag handling
- sync-token support
- collection URLs
- principal discovery
- calendar home set discovery
- task list discovery

Do not assume every server supports every optional feature.

### CalDAV serialization rules

What Orlin writes must be valid iCalendar (RFC 5545) that any CalDAV client can
read. These rules are covered by `test/infrastructure/caldav/`.

- **A `TZID` needs its `VTIMEZONE`.** RFC 5545 §3.2.19 requires a `VTIMEZONE`
  component in the same calendar object for every `TZID` used. Every timed due
  is written as `DUE;TZID=Australia/Perth:20261120T080000` in the device's zone,
  and its object includes a `VTIMEZONE` generated from the time-zone database
  (`lib/infrastructure/caldav/icalendar_timezone.dart`). A UTC time is not used
  because Apple Reminders labels it "GMT" and shows the wrong clock time; a zone
  also keeps a repeat's 8am at 8am across daylight saving.
- **Zone must be one the database knows.** Dart does not expose the device's
  IANA id, so `device_time_zone.dart` infers it in pure Dart (no plugin): the
  zones whose UTC offsets match the device's over the next few years, daylight
  saving included. Zones with the same rules give the same times; the device's
  own zone name (`W. Australia Standard Time` from `windows_time_zones.dart`, or
  an abbreviation such as `AWST`) only picks the right city among them (Perth
  rather than Hong Kong, both UTC+8). If no zone can be resolved, or the device
  is on UTC, timed dues are written as UTC (`DUE:…Z`) instead of with an invalid
  `TZID`. The zone is read once per run; a device zone change needs a restart.
- **A reminder is an offset from a timed due.** Written as
  `TRIGGER;RELATED=END:-PT15M` (`PT0S` at the due time), which Thunderbird,
  Betterbird and Apple Reminders show as "at due time" / "15 minutes before"
  rather than a custom date, and which repeats with each occurrence of a
  repeating task. The offset is hours, minutes and seconds only, never days, so
  it is the exact instant the user chose across a daylight-saving change. Orlin
  still stores the reminder as an absolute time and turns it into an offset on
  write; relative triggers from other apps were already read the same way.
- **Absolute alarm triggers are UTC.** With no due, or a date-only one (no time
  to measure from), `TRIGGER;VALUE=DATE-TIME:…Z`, never with a `TZID` (§3.8.6.3).
- **Date versus date-time.** A `DATE` value is a date-only due, a `DATE-TIME` a
  timed one (see *Task*). Orlin never writes a date-only due as a midnight
  date-time.
- **The app's time-zone setting is display only.** Choosing System or UTC in
  settings changes how times are shown, never what is written: a UTC instant is
  the same whichever is chosen.
- **`DUE` must match `DTSTART`.** RFC 5545 §3.8.2.3 requires a VTODO's `DUE` to
  be the same kind as its `DTSTART` (date or date-time, UTC or local) and not
  earlier. Orlin keeps the server's `DTSTART` while it is consistent with the
  due; otherwise it replaces it with the due (a start date from another app
  never makes Orlin's write invalid). `DURATION` is dropped when a due is
  written, since the two must not appear together.
- **A repeating task has a `DTSTART`.** §3.8.2.4 requires one with an `RRULE`.
  When there is none, Orlin writes it equal to the due (as Apple Reminders
  does). This is a deliberate small deviation: §3.8.2.3 says `DUE` must be
  *later* than `DTSTART`, and equal is what clients accept in practice.
- **`UNTIL` matches the start (§3.3.10).** A date-only start takes a `DATE`
  `UNTIL`; a UTC or zoned start takes a UTC one. The repeat picker stores the
  last day the user chose as a bare date (`UNTIL=20261225`). Sync turns it into
  a `DATE`, or into the end of that day in the task's zone (else the device's)
  expressed in UTC, so other apps show the same last day. Reading a UTC `UNTIL`
  back, the picker shows the day it falls on locally.
- **Select one VTODO and preserve its siblings.** A fresh read selects the
  master regardless of order, or the first override when there is no master.
  The cache keeps the selected position in `source_todo_index` alongside
  `source_calendar_data`. Older rows retain position zero, matching the old
  parser so an offline override edit cannot be applied to the series by mistake.
  A malformed component tree or inconsistent UID blocks the write.
- **Keep task fields separate from children.** Orlin writes task properties
  before child components and retains unmodelled task properties, embedded
  time zones, and other VTODOs. It edits only the last direct alarm with a
  trigger. An unchanged alarm is preserved except for the existing repair
  of invalid absolute triggers that carry a time zone.
- **Lines fold on whole characters, at 75 octets** (§3.1). Folding by UTF-16
  units can split an emoji and corrupt the title.
- **`SEQUENCE` is not changed.** RFC 5545 §3.8.7.4 ties it to an organizer
  making a significant revision; a personal task has no organizer, and the
  server's value is sent back as received.

Server compatibility should be tested against at least:

- Radicale
- Baikal
- Nextcloud Tasks / Calendar
- Apple Reminders via CalDAV if feasible

## Error handling

Errors should be mapped into application-level failures.

Examples:

- Authentication failed
- Server unavailable
- Unsupported server
- Task collection not found
- Sync conflict
- Local cache error
- Secure storage unavailable

UI should display friendly messages and avoid raw stack traces.

## Testing strategy

Initial tests should cover:

- vTODO parsing and serialization
- Task mapping between domain and CalDAV
- Repository behaviour with fake services
- Offline pending-change queue
- Sync status transitions
- Account setup failure cases
- Secure storage abstraction using fakes

Avoid tests that require real CalDAV credentials for normal development.

Integration tests against real servers can be added later with explicit local configuration.

## Out of scope for version 1

Do not design or build these yet:

- Web support
- Linux support
- Local-only account mode
- Calendar events
- Notes
- Contacts
- Advanced recurring task behaviour beyond preserving and editing basic vTODO
  `RRULE` values
- Sharing
- Collaboration
- Server-side push notifications
- Background sync beyond the bounded v1 periodic refresh
- AI features
- Payment features

The architecture should allow future expansion, but version 1 should remain narrow.
