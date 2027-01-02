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

Setup, reconnection and sync reject control characters in either credential
and colons in usernames before sending a request. Passwords retain spaces,
Unicode and colons. Orlin keeps its existing [Basic](https://www.rfc-editor.org/rfc/rfc7617.html#section-2)
request over HTTPS. A 401 with a supported [Digest challenge](https://www.rfc-editor.org/rfc/rfc7616.html#section-3.4)
allows one further attempt at the same URL with the original method, body
bytes and conditional headers. All attempts share the request deadline,
including any retry of the initial read after a disconnect.
Prefer SHA-2 and support MD5 for legacy servers. Nonce counts are scoped to
the session. Never use a challenge to choose another destination.

Each refresh reads every href in the principal's
[calendar home set](https://www.rfc-editor.org/rfc/rfc4791.html#section-6.2.1).
The first home remains a cache hint. Depth-one PROPFINDs inspect the home
itself and walk ordinary folders, stopping at calendars and skipping other
specialised collections. The walk deduplicates trailing slash variants while
preserving the server's original href. A failed branch, unsafe URL or more
than 64 folder requests fails discovery before list removal checks.

The WebDAV reader decodes the response bytes and checks namespaces, structure,
resource statuses and property statuses. A missing optional property is allowed.
An incomplete task REPORT fails the refresh before any new snapshot or tokens
are stored. Each returned task must be a direct member of the requested list.
The collection itself, nested paths and sibling lists invalidate the entire
response even on the same server. Encoded and literal @ signs in the list
path are equivalent. A valid empty REPORT still represents an empty result. List edits
stay queued until PROPPATCH confirms every requested property.

Orlin schedules and edits one explicit reminder per task. It selects the last
direct VALARM with a single ACTION:DISPLAY and a single non-empty TRIGGER.
EMAIL, AUDIO, unknown actions and nested extensions cannot supply a device
reminder. A separate due notification can still apply under the user's settings.

Relative CalDAV reminders use `DTSTART` by default, or `DUE` for `RELATED=END`.
When `DUE` is absent, `DTSTART` plus `DURATION` supplies the end anchor.
The [imported schedule reader](../lib/infrastructure/caldav/icalendar_task_schedule.dart)
uses the same calendar arithmetic for task detail and version comparison.
It reads only the selected VTODO and rejects ambiguous dates. The start
and calculated end are display values. They do not create a database
deadline, move a task into Today or trigger a separate due notification.
An unchanged picker leaves the duration intact. Choosing a different
deadline replaces the duration on upload. The editor checks for a changed
schedule before saving. A completed replacement has no field-only Undo
because the server may already have discarded the original duration.
Verification checks an imported `DTSTART` even when a one-off task also
has a deadline. A verification GET uses the submitted start. On retry,
Orlin recalculates the expected start from the queued edit using the
writer's date and time zone rules. An earlier deadline can legitimately
move the start. A missing, duplicate or unexpected start requires review.

For a `DATE`, Orlin measures the offset from midnight in the device zone,
falling back to UTC if the zone cannot be resolved
([RFC 5545 §3.8.6.3](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.6.3)).
The stored date and the user's separate due notification time stay unchanged.
Each occurrence uses its own local midnight, including after an exclusion or
offline completion. Calendar days and weeks follow local clock changes.
Hours, minutes and seconds count elapsed time, so `P1D` and `PT24H` can
differ across daylight saving. Invalid or out-of-range durations remain unset.
Only synced tasks with a recoverable relative DISPLAY alarm bypass an unchanged
collection marker for reminder recovery. Queued edits stay local until pushed.

### Local storage layer

SQLite is used as the local cache and offline resilience layer.

Cache version 5 introduced checks of saved calendar data and conflict drafts
in batches of 128 rows. A repair requires a matching component and UID and
a saved reminder time that agrees with the old parser. Source data, ETags
and queued edits stay intact. A legacy edit without source data can recover
a stale reminder on a GET with a matching strong ETag. A concurrent edit
keeps any newer reminder choice.

Cache version 6 stores the last resolved device zone in `caldav_alarm_zone`.
On upgrade from UTC-based calculations or a restart in a different zone,
Orlin recalculates eligible date-only alarms locally without a server refresh
or upload. It preserves cleared reminders, overrides and pending deletions.
For a queued repeat advance from version 5 or later, the start and due date
must both have moved by the same number of whole days.

Cache version 7 re-reads timed deadlines and reminders from saved calendar
data in batches of 128 rows. The migration checks the UID and component,
then changes only instants that match the previous interpretation. It
leaves deleted tasks, pending timed advances and locally edited values
alone. It also checks saved conflict drafts. The original calendar, ETag
and queue state stay intact. No upload is scheduled by the migration.
If the source was missing, a matching strong ETag on a later recovery GET
allows the same repair without overwriting newer edits.

Cache version 8 recovers deadlines and relative reminders that version 7
could not resolve from an IANA alias or Windows name. It compares the
identifier against the original lookup set, checks the component and UID,
and skips supplied zone definitions and pending deletes. A missing deadline
from a newly readable zone can be recovered even during a queued title edit.
The migration does not replace a deadline the user has since set.

When the device zone changes, Orlin reads the original floating times from
the cached calendar and checks them against the previous zone before moving
them to the new local clock. It checks conflict drafts too. For a queued
floating repeat advance, the start and deadline move together if the interval
matches the source. A relative alarm moves only if it still matches its
anchor. UTC and named deadlines retain their instants. All-day dates stay
on the same calendar day, including when their local fallback alerts move.
SQLite commits the updated values and zone marker together. A failed update
rolls back and pauses the next write until the clock check succeeds.

After a cache repair, notification startup updates pending alerts only
when both the notification ID and task payload match. It leaves delivered
notifications alone. The usual budget refresh handles any additional alerts.
The same check runs for affected tasks in enabled accounts during travel,
without a permission prompt or a network request. Failed alert updates
prompt a retry and invalidate the scheduling budget for the next sync.

Responsibilities:

- Cache remote tasks
- Store normalized task records
- Store device-local manual task order for Today drag-and-drop. This ordering
  resolves tasks that share a due time and is never serialized as a fabricated
  CalDAV due time.
- Keep sort preferences separate from drag order. **Title** compares titles
  ignoring case and keeps the stored `alphabetical` value. **Date created**
  sorts oldest first and keeps `manual`. Today persists its selection.
  Individual lists and smart lists keep theirs for the session.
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

Reconcile scheduled alerts even when the last due date or reminder has
been cleared. Cancelled tasks are ineligible for notifications. A change
that leaves no eligible alerts must still remove stale scheduled alerts.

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
  reminder. An upload acknowledgement for an existing pending update
  skips the extra budget pass if the committed row is synced with the
  same local ID, remote URI and alert fields. The local edit already
  reconciled the alerts. Creations, changes of identity, pending edits
  or deletions and server changes to alert fields still trigger a pass.
  The service remembers what it scheduled for the life of the
  process; on launch that memory is empty, so the first sync reschedules every
  task with a future reminder. A reminder whose time has passed is never
  cancelled by a budget pass, so a delivered notification stays in the
  notification centre. Reminders beyond the budget fire only if the app is
  opened (or syncs) before their turn: there is no background refresh in v1.
- Windows uses native toast notifications. Reliable cancellation and active
  notification inspection require package identity, so production Windows
  releases should use MSIX or equivalent packaging. Repeating notifications are
  not supported on Windows by the package.
- The Windows notification plugin (`flutter_local_notifications_windows`
  4.0.1) passes Unix seconds as a [signed 32-bit C integer](https://api.dart.dev/dart-ffi/Int-class.html).
  From 19 January 2038 at 03:14:08 UTC this can wrap to a past date.
  [Windows can reject past notifications](https://learn.microsoft.com/en-us/uwp/api/windows.ui.notifications.toastnotifier.addtoschedule)
  in native code before Dart can catch the error. The gateway supplies
  the exclusive limit to the scheduling rules and checks direct calls
  before touching the plugin. Each alert is checked after resolving
  offsets and local time, before it can consume a budget slot. An earlier
  reminder can still fire for a later deadline. The limit applies only to
  Windows notifications. SQLite and CalDAV retain the original dates,
  repeats and alarms. Revisit the limit when the plugin supports 64-bit
  timestamps across the native boundary.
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
- Sync retries transient failures later. A server storage refusal requires
  an explicit retry.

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

Older builds can repopulate an upgraded cache with URL-only keys. On each
open, SQLite checks for those keys. If both formats exist for one account
and URL, the upgrade matches tasks by UID, keeps the account-scoped copy
when both are synced and preserves a single outstanding edit with its own
ETag. It remaps list references, preferences and conflict drafts and clears
the affected lists' refresh markers. Incompatible identities or two pending
copies roll back the transaction and stop startup. This repair sends no
CalDAV requests. SQLite triggers reject older clients trying to insert the
same resources again or change the status of an unresolved draft.

### New task identity and retries

The task editor, quick add and Duplicate generate two independent random
UUIDs with Dart's secure random generator. One becomes the VTODO `UID`.
The other forms the draft's local key. SQLite saves both before sync starts.
The [create filename](../lib/infrastructure/caldav/caldav_resource_id.dart)
is a stable SHA-256 digest of the draft key with a `.ics` extension. The
filename stays the same across edits, list selection and app restarts.
Recovering a removed list gives each recovered task a fresh draft key
while retaining its existing UID.

Every create uses `If-None-Match: *`. If the server returns 412, a previous
request may have succeeded before Orlin saved the response. Orlin reads
that exact address without using a cached response. It acknowledges an
identical calendar body only with the same UID and a strong ETag.
Otherwise the existing conflict checks apply. After confirmation, the
account and remote URL replace the draft key as the local identity.
Updates continue to use the saved URL and validator.

Older pending creates reuse their original escaped UID-based filenames,
including queued history copies. Changing those names on upgrade could
create a second resource after a lost reply. Existing server objects keep
their UIDs and addresses. [Compatibility fixtures](../test/infrastructure/caldav/caldav_resource_id_test.dart)
pin the filename and history algorithms across future upgrades.

### Moving tasks

Tasks retain both their desired list and their last confirmed server list.
Changing the list of a pending create sends its first PUT to the new list.
For an existing resource, sync issues a same-account MOVE with the source
ETag and `Overwrite: F`. It checks the destination by GET and saves the new
identity before uploading any further edits. A failed verification leaves
the moved task pending without a usable ETag.
If a retry suggests that a previous MOVE may already have succeeded, Orlin
checks that the source is gone and that the destination has a strong tag,
the same UID and equivalent unfolded calendar data before adopting it.

When a REPORT encodes the account's `@` as `%40`, the MOVE destination
uses that spelling for matching path segments shared with the source. A
refused MOVE followed by a readable source with a changed ETag triggers
review against the original list. The draft keeps the intended destination.
A refusal alone does not establish that a list has disappeared. A blocked
move stays available for retry while other tasks sync. Removed-list recovery
will not recreate a task with a source in another list or an unresolved draft.

**Servers without MOVE.** Some servers return 404 for an unsupported method.
The [copy fallback](../lib/infrastructure/caldav/caldav_move_fallback.dart)
requires a 404 or 405, a readable source in its known list with the expected
strong ETag, and an OPTIONS response advertising PUT and DELETE while omitting
MOVE. Only unscheduled tasks in the same account are eligible. A timeout,
failed precondition or missing capability information cannot start a copy.

1. Query the destination list to check for a UID or URL collision. Require
   a 404 for the target resource. PUT the complete source GET body with
   `If-None-Match: *`. Local edits remain queued.
2. Require 201, a strong ETag and a consistent Location if returned. Save a
   receipt in SQLite keyed to this task, both URLs, list, UID and versions.
   A refresh hides only that exact intermediate copy. An existing identical
   task without a receipt cannot authorise deleting a readable source.
3. Read the destination and recheck the source. Compare the task, overrides,
   alarms, time zones and extensions after unfolding. Allow the server to
   regenerate list metadata and direct VTODO modification timestamps.
   Recheck the local move and issue DELETE with the original `If-Match`.
   Confirm that the source is gone before changing the local identity.
4. A retry with a receipt verifies both resources again and can finish a
   move interrupted after DELETE. A new local identity clears the receipt.
   A changed source triggers conflict review. Ambiguous copies are left
   intact for inspection.

This sequence is non-atomic. A server that ignores DELETE preconditions
can still lose an edit made between the final source GET and DELETE.
An interrupted transfer can leave two server resources. Never remove one
based solely on a matching UID, name or title.

Suggested task identity fields:

- `localId`
- `accountId`
- `collectionId`
- `remoteUri`
- `uid`
- `etag`
- `updatedAt`
- `lastSyncedAt`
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
- `repeatStartDate` (date-only start for an undated series)
- `pendingRepeatStart` (start of the next dated occurrence awaiting upload)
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
- Orlin creates `VALARM` reminders with `ACTION:DISPLAY`. With a timed
  deadline the `TRIGGER` is an offset from the deadline (`RELATED=END`).
  Otherwise Orlin writes an absolute time in UTC. See *CalDAV serialization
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

### Deleting selected tasks

Both the task menu and the selection menu confirm the displayed tasks
once, including any whole repeating series. The app passes those snapshots
to `TaskBatchDeleter` even for one task. An ID alone could refer to a
replacement that arrived while the dialog was open.
SQLite checks each stored revision in one write transaction. A changed or
missing row, unresolved conflict, unfinished move or ambiguous calendar
resource rolls back the selection. Unsynced creates are removed locally.
Existing server tasks enter the usual `pendingDelete` queue. Observers
receive one update after commit. The notification repository then cancels
each deleted task's alerts and rebalances the reminder budget once.

DELETE removes an entire calendar resource. A confirmed master may include
its own overrides. Reject an override alone, another UID, a second master
or an ambiguous component index. A direct `RDATE` or `RRULE` requires
whole-series confirmation. A time zone's observance dates are separate.
Before sending a queued DELETE, recheck the resource and reject a pending
move to another list. For an older row without a cached source, GET the
original URI and verify its strong ETag, UID and component scope. Keep the
original ETag for `If-Match`. HTTP 404 or 410 on that GET confirms absence.
See [Batch 6AR](../TODO/CALDAV-COMPLIANCE.md#batch-6ar-single-task-deletion).
The sync service also checks the move journal before transmitting a pending
deletion. This protects the verified copy of an unfinished move when an older
queue entry is replayed or retried. See [Batch 6AT](../TODO/CALDAV-COMPLIANCE.md#batch-6at-queued-deletion-during-a-move).

The transaction covers the local queue. Sync handles each affected account
and each conditional server deletion independently, including offline retry
and conflict handling. A delayed detail edit or Schedule Undo must never
recreate a deleted task.

### Conflicts, ETags and upload acknowledgements

- Creation uses `If-None-Match: *`. Updates and deletes require a strong
  ETag in `If-Match`. A successful PUT with a strong response tag stores
  that tag and the exact submitted calendar together. A missing or weak tag
  requires a full GET and a strong tag for that representation. A differing
  edit or failed verification triggers conflict recovery.
- A changed ETag replaces a clean cached task even if the server clock is
  behind. The snapshot protects pending edits and unresolved conflicts.
- After a version mismatch, the snapshot transaction compares the latest
  local update with the fresh server copy. If the account, list, resource,
  UID, recurrence instance and editable fields agree, Orlin checks the
  expected schedule and retained calendar details before accepting the
  server version. Local ordering stays intact. Empty and absent notes
  are equivalent.
  Two completed copies retain the server completion time, since each client
  generates its own timestamp. The transaction returns the matched update IDs
  so sync can omit those warnings without issuing another PUT. Concurrent
  edits are checked again inside the transaction.
- A saved review that already appears to match triggers a fresh read on the
  next sync even with an unchanged list token. Only a confirmed match clears
  it. Conflicting creates require review except for the verified completion
  history case below. Conflicting deletions and moves still awaiting
  relocation require review.
- An unresolved conditional write failure (HTTP 412) saves the server version
  with the unsent local row in `tasks.conflict_data` inside the snapshot
  transaction. The queued edit survives a failed refresh or transaction.
  **Compare versions** in task
  details lets the user defer, accept the server copy or retry their changes
  against its ETag. A pending deletion requires an explicit choice too.
  A subsequent refresh can update the server version while retaining the
  local draft. A decision based on an older ETag requires a new review.
  For a rename that lost an alarm detail or explicit start, **Keep my
  changes** can restore the draft calendar if the server only removed
  data. Competing changes still use the latest server calendar.
  Legacy review markers without a saved draft can clear on refresh.
  The sync menu counts drafts in enabled accounts independently of the latest
  sync result. Task filters, completion and dismissal do not hide that action.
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

- A final 401 stops sync for the affected account. A 403 on a read reports
  denied access. For rejected writes, Orlin recognises direct, namespaced
  [preconditions](https://www.rfc-editor.org/rfc/rfc4791.html#section-5.3.2.1)
  in `DAV:error`. A generic 409 pauses the change. It cannot establish
  that the server has a newer version. Orlin never follows a collision href.
- Nextcloud can return HTTP 404 for a denied write to a readable task.
  After a 404 on PUT or DELETE with `If-Match`, Orlin sends one no-cache
  GET to the original same-origin URI. A 200 with the same strong ETag
  and matching VTODO UID pauses the operation for a permissions check.
  A different or unverifiable version or UID triggers conflict review.
  A GET returning 404 or 410 confirms absence, so the edit needs attention
  or the deletion can finish. A failed check leaves the change queued.
  New tasks still use `If-None-Match: *` without this check.
- SQLite keeps the original operation and a nullable local reason code in
  `tasks.write_rejection`. Automatic sync reports the refusal and continues
  with other changes. A manual retry retains the pause on disk until the
  request succeeds or a new outcome is recorded. A rejected PUT after a
  successful MOVE belongs to the new URL. List edits use the `writeRejected`
  metadata status. Both successful and refused PROPPATCH responses update
  only the status of a list whose identity, name, colour and submitted status
  still match. Local validation errors and missing lists can still set
  `syncError` for creates and updates.
- A refused DELETE (for example, HTTP 405) or an unconfirmed deletion stays
  hidden as `pendingDelete`. SQLite stores the pause in `tasks.delete_paused`,
  defaulting to zero on upgrade. Older `syncError` rows have no record of the
  original operation, so migration never assumes they were deletions.
  Automatic sync skips paused deletions and continues with other changes.
  **Retry** or **Sync now** sends DELETE with the original URI and strong
  ETag. Only an explicit conflict decision can authorise a newer version.
- DELETE succeeds on HTTP 200, 204 or 410, or after confirming absence
  following a 404. After [HTTP 202](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.3.5)
  Orlin checks the original URI once with a no-cache GET. Only 404 or 410
  confirms absence. A different strong ETag triggers conflict review.
  An inconclusive response leaves the deletion queued. Acknowledgement
  rechecks the queued edit, URI and ETag in a transaction before removing
  the local row, protecting a replacement and its notifications.
- A write refused for insufficient server storage (HTTP 507, including
  a DAV status inside a 207 response) pauses only that operation until
  **Sync now** or **Retry** under
  [RFC 4918 §11.5](https://www.rfc-editor.org/rfc/rfc4918.html#section-11.5).
  SQLite adds `tasks.storage_blocked` with a default of zero for existing
  rows. A pending delete stays hidden and a partially applied move retains
  its recorded progress. List metadata uses `storageBlocked` in the existing
  metadata status column. The refusal applies only to the submitted version.
  Startup, timers and automatic pushes skip paused writes and report them
  in the sync summary. A manual retry keeps the pause on disk while the
  request is in flight, so a timeout or restart cannot release it.
- A multi-status response without a storage error leaves a single-task
  PUT or MOVE queued for normal retry. DELETE waits for manual retry.
- The CalDAV request itself establishes server availability without a
  third-party probe. One 60-second deadline covers all attempts, response
  headers and body. If the initial PROPFIND or REPORT loses its connection
  before headers arrive, Orlin retries that read once. This can recover
  when an idle connection closes between startup and manual sync. The
  retry excludes cancellations, Digest responses, interrupted bodies,
  HTTP errors and writes. HTTP 408, 429, 5xx and unresolved transport
  failures stop the account pass and leave work queued for a later sync.
- A missing list is **never deleted automatically**. If no known list remains,
  the IDs disagree with the URLs or any check fails, sync keeps the previous
  snapshot. Otherwise an authenticated, same-origin depth-zero PROPFIND must
  return HTTP 404 or 410 for each missing list. A missing property inside a
  multistatus response cannot establish removal.
- Only an explicit **Sync now** with successful results for every participating
  account offers recovery. The dialog shows the task and unsynced change counts.
  The person can defer, move the tasks to another list as pending creates or
  remove the local copies. These choices make no immediate server requests.
- **Recover a removed list atomically.** SQLite verifies the source and
  destination in the same account and rekeys the surviving rows in one
  transaction. A stale selection, unresolved move, conflict or matching
  destination UID stops the transfer. Pending deletes stay deleted. Each
  new draft keeps the original UID, calendar, component index, local edits
  and pending schedule. It drops the old href, ETag and sync timestamps.
  Reminders are reconciled after commit. An interrupted upload retries the
  same conditional create. If the server returns no strong ETag, compare
  the fetched calendar with the upload before accepting the recovered copy.
  A mismatch keeps the local calendar available for review.
- Diagnostic logs record operations, counts, status codes, elapsed times and
  exception types. Omit credentials, server locations, identifiers, ETags,
  task content, reminder times and response bodies at source. The log store
  redacts suspect messages before console output, serialised file appends
  and in-memory export. **View logs** and **Copy logs** use the current
  session. Older files remain on device until **Settings → About → Clear logs**.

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

- [`file_picker` 13.6.3](https://pub.dev/packages/file_picker/versions/13.6.3)
  provides an explicit [save dialog](https://pub.dev/documentation/file_picker/latest/file_picker/FilePicker/saveFile.html)
  and writes the selected bytes on Android, iOS, macOS and Windows.
  Flutter and pure Dart file I/O alone cannot present these document pickers.
  [`file_selector`](https://pub.dev/packages/file_selector) lacks mobile save
  destinations. The [MIT licence](https://pub.dev/packages/file_picker/license),
  [usage](https://pub.dev/packages/file_picker/score),
  [releases and security fixes](https://pub.dev/packages/file_picker/changelog)
  and [save limitations](https://github.com/vicajilau/flutter_file_picker/issues/2196)
  were reviewed for the locked versions. This widely used, actively
  maintained package brings separate platform adapters, a shared interface
  and `cross_file`. No cloud account or analytics service is required.
  Only [SystemAttachmentSaver](../lib/infrastructure/attachments/system_attachment_saver.dart)
  depends on the plugin. A native adapter can replace it behind
  `AttachmentSaver` if maintenance stops. macOS requires sandbox read/write
  access to user-selected files. Other platforms retain their existing
  permission model.
  The system provider handles overwrite prompts. A desktop overwrite may
  leave a partial file if interrupted. iOS stages an export in temporary
  storage until dismissal. The Android adapter can report provider errors
  and failed rename details to the OS log. Orlin never forwards these
  errors to its own logs or shows private paths in error messages.
- [`crypto` 3.0.8](https://pub.dev/packages/crypto/versions/3.0.8) supplies
  SHA-256 for [stable task identifiers](../lib/features/tasks/domain/task_identity.dart)
  and the hash functions used by HTTP Digest authentication.
  The Dart SDK provides secure randomness but no SHA-256 function. Declaring
  the already locked package directly adds no packages or version changes.
  The Dart team maintains this BSD-3-Clause pure Dart implementation. It
  supports all four targets without native code, runtime dependencies,
  telemetry or network access. A replacement must produce the same digests.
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

When resolving a device time zone, compare the system offset on both sides of
candidate transitions. A matching display name alone cannot establish that the
rules match. Preserve partial task progress across unrelated edits and include
it in verification. For finite recurrence rules, bound the search by the
inclusive `UNTIL` value while ranking `BYSETPOS` against a full interval. A
cutoff partway through a month must not turn an earlier day into the last day.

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
  component in the same calendar object for every `TZID` used. Orlin defaults
  to the device zone for new timed deadlines, such as
  `DUE;TZID=Australia/Perth:20261120T080000`. A named zone keeps 8am at 8am
  across daylight saving. The writer retains supplied zone definitions and
  adds missing known definitions for both the start and deadline. Existing
  UTC and floating starts keep their corresponding deadline forms.
  A timed repeat can have different named zones for its start and deadline.
  Keep both identifiers and resolve each field against its own definition.
- **Resolve a time zone within its calendar.** A matching `VTIMEZONE` takes
  precedence even when its ID names a known city. Each resource has its own
  [resolver](../lib/infrastructure/caldav/icalendar_observances.dart).
  It reads STANDARD and DAYLIGHT changes from local DTSTART, RDATE and
  supported YEARLY rules, applying TZOFFSETFROM before each change and
  TZOFFSETTO afterwards. Orlin never contacts a TZURL. Only a missing
  definition allows a lookup by name in the bundled time-zone data.
  An unknown ID or an ambiguous or unsupported definition leaves the instant
  unresolved. Orlin keeps the source and blocks writes that would silently
  erase a deadline or change an alarm.
- **Use one offline database.** CalDAV and notifications share the
  [initializer](../lib/infrastructure/time_zone_database.dart) once per
  Dart isolate. The `timezone` package's `latest_all` data includes legacy
  identifiers such as `Asia/Calcutta` and `Australia/West`. For Windows
  names without an embedded definition Orlin uses the Unicode CLDR global
  mapping, including the corresponding daylight name. A rename keeps the
  incoming identifier when supplying a missing definition. See
  [database maintenance](DEVELOPMENT.md#time-zone-data).
- **Keep each field's clock throughout a series.** On import a repeated time
  means the first occurrence and a missing time uses the preceding offset
  ([RFC 5545 §3.3.5](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.5)).
  New values must round-trip. Repeat end dates use the start's zone.
  Imported day and week alarm offsets follow the anchor's calendar across
  clock changes, so a day before 09:00 can differ from 24 hours before it.
  A verification GET must retain the submitted zone definitions. On a
  concurrent advance, check each zone separately. Accept a missing
  definition only if the start or deadline uses that zone and the original
  definition matches Orlin's generated component in full.
  Reminders can also replace this baseline with the last historical clock
  change. For a timed advance without exceptions, Orlin accepts that
  replacement only if both definitions have a single STANDARD transition
  before the earlier of the new start and alarm, with the same fixed
  offset thereafter. The start and deadline must use the same zone ID.
  The schedule and relative alarm still have to match. A fresh server
  read confirms the saved draft before Orlin clears a review.
- **Keep seasonal transitions beyond the bundled table.** The
  [zone writer](../lib/infrastructure/caldav/icalendar_timezone.dart) emits
  explicit transitions followed by annual observances for stable seasons
  ([RFC 5545 §3.6.5](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.6.5)).
  The [continuation rules](../lib/infrastructure/caldav/icalendar_future_zone.dart)
  require twelve consecutive years of matching seasonal changes covering
  all seven positions in the weekday window. Explicit exceptions remain
  in the table. Fixed zones and unmatched patterns keep their final offset.
  Local lookup and outgoing calendars use the same projection, which
  assumes current seasonal rules continue. Future legislation can change it.
  Orlin extends a legacy table only for an Orlin series whose start zone
  exactly matches the old generated table through 2037, including at least
  one change. The next ordinary write carries the extended definition.
- **Choose a device zone for new deadlines.** `device_time_zone.dart` checks
  candidates against several years of device offsets, including seasonal
  changes. On Windows, [the device zone reader](../lib/infrastructure/windows_device_time_zone.dart)
  uses Dart FFI to read the local [Windows time zone key](https://learn.microsoft.com/en-us/windows/win32/api/timezoneapi/ns-timezoneapi-dynamic_time_zone_information).
  The existing CLDR mapping distinguishes `AUS Eastern Standard Time`
  (Sydney) from `Tasmania Standard Time` (Hobart) even when both report
  `AEDT`. A key change invalidates the cached choice even if the offsets
  and display name stay the same. The lookup needs no network, additional
  package or system setting change. It does not override imported TZIDs.
  On other platforms, or if the key is unavailable, unknown or inconsistent
  with device offsets, use Dart's clock name and the same offset checks.
  With only a whole-hour numeric name such as `GMT+8`,
  choose a fixed IANA zone (`Etc/GMT-8` for UTC+8) if every sample agrees.
  Seasonal clocks still use regional rules. Other ambiguous names retain
  the regional fallback. Unmatched and UTC clocks produce UTC deadlines.
  On resume Orlin samples the device again. While the app is active it
  checks the name, year and current, January and July offsets once a minute
  and before sync or upload. A check during sync waits for it to finish.
  A changed zone refreshes the open task list and imported schedules locally.
  An unmatched nonzero clock has an empty cache marker, so Orlin cannot
  mistake it for a previous UTC clock. Calendar-day labels compare dates
  even when a daylight saving change makes the day 23 or 25 hours long.
- **A new reminder is an offset from a timed due.** Written as
  `TRIGGER;RELATED=END:-PT15M` (`PT0S` at the due time). This repeats
  with each occurrence. Betterbird can label it “Custom” and Reminders
  can display the alert time. Verify delivery and the stored deadline
  separately. The offset uses hours, minutes and seconds, so
  it is the exact instant the user chose across a daylight-saving change.
  Orlin stores the reminder as an absolute time and calculates the offset
  when writing the task.
  When an offset includes hours and seconds, the writer includes minutes
  even when zero, as in `-PT1H0M5S`
  ([RFC 5545 §3.3.6](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.6)).
- **Absolute alarm triggers are UTC.** For a new custom reminder with no
  deadline or a date-only deadline, Orlin writes `TRIGGER;VALUE=DATE-TIME:…Z`
  without a `TZID`. Unrelated edits preserve imported relative triggers.
  Completing a repeat keeps an unchanged absolute alarm at its original
  instant, even when the master advances. A repeating offset that happens
  to match that instant changes future alerts and requires review
  ([RFC 5545 §3.8.6.3](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.6.3)).
- **Validate every retained relative alarm before a write or move.** The
  [alarm writer](../lib/infrastructure/caldav/icalendar_alarms.dart) checks
  each direct alarm against the outgoing start, deadline and duration,
  including alarms handled by other clients. When a one-off task loses its
  deadline, convert each affected trigger to its original UTC instant and
  retain the action, other parameters and children. Recalculate the offset
  if the user keeps a fixed reminder while moving a timed deadline.
  If the original time is unclear or a conversion would turn a series alarm
  into a single alert, stop before changing the server. Keep the edit for
  correction and continue syncing the other tasks.
- **Date versus date-time.** A `DATE` value is a date-only due, a `DATE-TIME` a
  timed one (see *Task*). Orlin never writes a date-only due as a midnight
  date-time.
- **The app's time-zone setting is display only.** Appearance keeps System
  (default) and UTC. Neither choice changes the stored task zone. A named
  display override would need a searchable picker and consistent date entry,
  Today boundaries and all-day behaviour across the app. Reading tasks
  from other zones works independently of this setting.
- **A repeating task needs a start.** [RFC 5545 §3.8.2.4](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.2.4)
  requires `DTSTART` with `RRULE`. A deadline is optional in iCalendar.
  Existing start-only repeats stay undated during sync and unrelated edits.
  SQLite retains date-only starts in `repeat_start_date` as UTC midnight.
  Timed starts stay in the source. A missing start blocks that upload until
  the user chooses a deadline. Other queued tasks can still sync.
- **Orlin schedules new repeats with a deadline.** In the
  [client checks](../TODO/CALDAV-COMPLIANCE.md#repeat-compatibility),
  iOS Reminders showed repeats only for tasks with a deadline. The editor
  keeps an existing date or time, including a date recognised in the title.
  Otherwise [the repeat helpers](../lib/features/tasks/application/repeat_start.dart)
  propose today in the display zone, respecting a future date-only start.
  Weekly proposals use the next selected day, including today. Saving
  Repeat applies the rule and proposed all-day due together. This also
  lets someone explicitly schedule a start-only import. There is no
  database migration or automatic rewrite of existing tasks.
- **Protect imported rules.** The [repeat picker helpers](../lib/features/tasks/application/repeat_start.dart)
  recognise only rules the editor can reproduce. Other rules stay intact
  under **Custom repeat**. Saving this selection queues no change and adds
  no deadline. Replacing or removing it requires confirmation. An unchanged
  end day keeps an imported timed `UNTIL`, including an earlier cutoff.
- **Schedule changes travel together.** Clearing a dated repeat requires
  confirmation to remove both fields. Bulk clearing skips undated tasks.
  Turning off Repeat alone leaves the due date intact. The detail editor
  checks for intervening schedule changes before applying a picker result
  or Undo.
- **Complete the displayed occurrence once.** The
  [completion service](../lib/features/tasks/application/task_completion.dart)
  uses the [same schedule](../lib/infrastructure/caldav/icalendar_schedule.dart)
  as the writer, even for an unsynced draft. The
  [step calculation](../lib/features/tasks/domain/recurrence_step.dart)
  advances one scheduled start at a time, including overdue days. Supported
  rules include daily, weekly with selected weekdays, monthly and
  yearly repeats. Invalid calendar dates are skipped. A named zone keeps
  the local start time across daylight saving changes. The deadline moves
  by the same elapsed interval. For a simple repeat, write each new date
  in its original zone, including on a second completion while offline.
  Calculate an imported `RELATED=END` day offset in the deadline's zone.
  A one-day reminder can therefore precede the deadline by 23 or 25 hours
  even if the start's zone has no clock change. If the new deadline falls
  in the second pass through a repeated hour, its local value would decode
  to the first pass. Stop before saving either the series or its history.
  See [RFC 5545 §3.8.5.3](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.5.3).
- **Apply daily and weekly filters to scheduled starts.** Daily rules
  intersect `BYMONTH`, signed `BYMONTHDAY` and unnumbered `BYDAY` on
  each date reached by `INTERVAL`. Weekly rules use `WKST` (Monday by
  default) and either the
  selected weekdays or the weekday of `DTSTART`. Filter each date by
  month before applying `BYSETPOS` to the whole week, even when it
  spans two months or years. Take any later match in this week before
  advancing by the specified number of weeks. Skipped dates and empty
  weeks leave `COUNT` unchanged. Bound the search by the number of
  days or weeks in a 400-year Gregorian cycle. Reject unsupported
  combinations and starts outside the pattern before advancing.
  See [RFC 5545 §3.3.10](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.10).
- **Complete monthly and yearly rules without rewriting the pattern.**
  For `FREQ=MONTHLY`, `BYMONTH` filters the months reached by `INTERVAL`.
  Scan at most 31 days per matching month. Plain weekdays
  match every occurrence. Ordinals count within each weekday, so
  `BYDAY=1MO,-1FR` selects the first Monday and last Friday.
  `BYMONTHDAY` selects dates from the start or end of the month.
  For example, `30,-1` matches twice in January and only once in
  February and April. If both selectors appear, keep only dates
  matching both. Count weekday ordinals across the full month.

  For `FREQ=YEARLY`, `BYMONTH` selects months within the year. A weekday
  ordinal counts within each selected month, or across the year if
  `BYMONTH` is absent. `BYYEARDAY` counts from either end of the year.
  When no day selector is present, use the start's day of the month,
  and inherit its month for a yearly rule without any selectors.

  Collect distinct matching dates in order. Apply `BYSETPOS` once to
  the complete month or year, counting negative positions from the end.
  For example, `BYDAY=MO,WE;BYSETPOS=1,-1` selects the first and last
  dates in the period that fall on either Monday or Wednesday.
  Require `DTSTART` to match even for the last occurrence. Use any
  later match in the period before stepping by `INTERVAL`. Empty periods
  do not consume `COUNT`. Limit the search to 4,800 monthly or 400 yearly
  steps. The picker shows **Custom repeat** for patterns it cannot edit
  exactly.
  See [RFC 5545 §3.3.10](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.10).
- **Use one clock for simple series and exceptions.** `OccurrenceClock`
  resolves named zones from the source and floating times from the device
  zone used by sync. Skip generated local starts that do not exist, keeping
  the original `COUNT`. Compare a UTC `UNTIL` only with real instants.
  Missing starts count towards the 4,096-step search limit.
- **Check both ends of a repeat before saving.** For a simple named-zone
  or floating series, check that writing the next start and deadline as
  local times preserves both instants. When clocks go back, a two-hour
  span from 01:30 in Sydney can end at the second 02:30. Reading that
  deadline back would select the first 02:30, an hour early. Reject that
  completion before changing the series, writing history or queuing edits.
  A one-hour span ending at the first 02:30 remains valid.
- **Select times within a day.** For daily through yearly timed rules,
  advance `BYSECOND`, then `BYMINUTE`, then `BYHOUR`. Reset smaller fields
  to their earliest selected values and retain omitted fields from the
  start. Ignore clock selectors on date-only starts. Refuse to advance
  leap seconds.
- **Rank starts across the full period.** For `BYSETPOS`, multiply the
  number of matching dates by the number of distinct times per date.
  Resolve signed positions against that total and pick the next selected
  start. Derive its date and clock fields by index, so even a rule with
  millions of starts stores only the dates and individual clock lists.
  Reject a starting value outside the selected set. Overlapping positions
  consume one occurrence and empty periods consume none.
  For local times, exclude starts in a daylight saving gap before
  ranking `BYSETPOS` from either end. Bound the work for dense rules
  and stop safely when the requested position cannot be resolved.
- **Count weeks within a week year.** For yearly `BYWEEKNO` with explicit
  unnumbered weekdays, week one begins on the `WKST` on or before 4 January.
  The fourth day of the current week determines its year. Count signed
  week numbers against the actual 52 or 53 weeks. Filter the resulting
  dates by their calendar month and signed month day before applying
  `BYSETPOS` to the whole week year. This includes dates across New Year.
  Step by `INTERVAL` in week years. Combinations with `BYYEARDAY`
  remain unsupported.
  See [RFC 5545 §3.3.10](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.10).
- **Verify the returned series after edits.** Accept reordered values
  in supported daily, weekly, monthly and yearly selector lists. Keep the original
  tokens, signs and duplicate counts. Compare other rule parts exactly.
  Check the expected start even without exceptions. For timed repeats
  with a deadline, verify both `DTSTART` and `DUE` against the outgoing
  schedule. Each must retain its own UTC, floating or named time basis,
  including the expected `TZID` and zone definition where applicable.
  For an imported repeat with one UTC value and one named value, keep
  the `Z` on the UTC field through renames and offline completions. Check
  a named deadline for a repeated hour even when the start is UTC.
  A different zone can give the same first deadline and shift later ones.
- **Check how the alarm repeats.** For a simple series, a rename must
  preserve whether the reminder fires once at a fixed instant or relative
  to each start or deadline. Check the anchor, calendar days and elapsed
  offset even if the first alert time matches. Accept equivalent offsets
  such as `-PT15M` and `-PT900S`. For an intentional reminder change,
  compare against the new choice.
- **Verify the selected DISPLAY alarm separately.** When the writer keeps
  the alarm, compare its other fields even if it recalculates `TRIGGER`.
  Count duplicate properties and keep nested components intact. Direct
  fields can change order, but a property on the task or another alarm
  cannot replace a missing one. Losing `REPEAT` or `DURATION` requires
  review even if the first reminder time still matches.
- **Check retained task details after upload.** When comparing a returned
  calendar with the draft, require the original VTODO's categories,
  location, URL, relationships, resources, comments, classification,
  coordinates, contacts, organiser and attendees. Count repeated values.
  Allow additions and regrouping of categories and resources. A matching
  property on the calendar itself cannot replace a missing task property.
  Keep the draft for review if a required value is lost or changed.
- **Protect explicit dates.** A direct `RDATE` on the selected VTODO
  can define a series even without an `RRULE`. Block completion and
  reopening when Orlin cannot safely advance it. Leave the task and
  sync queue intact. Ignore properties in sibling or nested components.
- **Keep one active series.** A simple series retains its UID, source,
  location and ETag. Move its start and deadline together and decrement
  `COUNT` when present. Compare the next start with the inclusive `UNTIL`
  in the rule's time basis ([§3.3.10](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.10)).
  For a generated monthly all-day deadline on the first, use
  `BYMONTHDAY=-1` with the preceding day as the start, so February also
  produces a deadline on 1 March. At the last occurrence, mark the series
  complete in place. Existing completed series stay complete.
- **Keep history separate.** When another occurrence exists, add a completed
  VTODO. Hash the series UID and occurrence date to get a stable key.
  Derive the history UID and filename with separate purpose labels, so two
  devices agree without embedding the series UID or date in either value.
  Only the local key includes account and collection scope. Check for an
  already uploaded copy under either the current or legacy UID before
  queuing another. Copy the title, notes, deadline and priority. Leave
  alarms, repeat rules, overrides and server metadata on the series.
  Reopening this history makes it a standalone task and leaves the active
  schedule alone.
- **Commit locally before syncing.** The repository compares the displayed
  revision with the stored row and writes both changes in one SQLite
  transaction. `pending_repeat_start` survives a restart until the server
  acknowledges the new schedule. Notifications reconcile after commit.
  The server receives two separate conditional writes, so one can succeed
  before the other. Sync retries saved values without calculating another
  occurrence. Retrying after keeping the server series can reuse an
  already synced completed copy for that date without overwriting it.
- **Reconcile the same completion.** Two Orlin devices use the same
  [history UID](../lib/features/tasks/domain/completed_occurrence_uid.dart)
  for a given series and deadline. After a conditional create fails,
  [check the server copy](../lib/infrastructure/caldav/caldav_task_match.dart)
  against the generated path, account, list, UID and editable fields. Each
  copy must be a standalone completion with matching creation and completion
  times of its own. If the saved key and deadline reproduce the history
  UID, retain the first stored timestamp even when the devices ticked at
  different times. Older drafts verify their original encoding. A start-only
  repeat has no deadline on the copy, so the timestamps must also match
  across clients to the second. Distinct UIDs stay separate even if titles
  and deadlines match.
  If a history upload pauses, a fresh REPORT can confirm the same
  completion from another device. The snapshot transaction checks the
  current draft again before clearing its warning and adopting the server
  timestamp. Older caches may already contain both rows. A retry can
  replace the synced row at the generated destination only after checking
  its identity. Independent edits stay available for review. A pending
  change on the destination itself prevents replacement.
- **Verify the next occurrence.** After a conditional update fails or a PUT
  returns no strong ETag, check the expected start and deadline, their
  individual time zones, exclusions and overrides for an advanced series.
  A relative reminder must keep its anchor and offset. Replacing a day
  with 23 elapsed hours can match the first alert and shift subsequent
  alerts. If the server schedule differs, retain both versions for review.
  See [Batches 6AN and 6AO](../TODO/CALDAV-COMPLIANCE.md#batches-6an-and-6ao).
  If another client sets the start equal to the deadline, accept the
  equivalent one-second correction only on the same calendar day in the
  same time zone. A rule with an inclusive `UNTIL` needs review because
  changing the start can exclude the last occurrence. An existing
  deadline-relative alarm or a task without an alarm can also match.
- **Respect exhausted schedules.** When exclusions or completed overrides
  consume every occurrence of a finite repeat, keep the series closed.
  Reopening must never manufacture an occurrence outside the recurrence set.
- **Preserve exceptions.** [Occurrence projection](../lib/infrastructure/caldav/icalendar_occurrences.dart)
  finds the first open start of supported recurring tasks with `RDATE`, `EXDATE`
  or completed overrides. An exclusion and a completed `RECURRENCE-ID`
  for one start consume it once. Existing overrides stay in the original
  resource. The writer keeps the master dates and full rule, adding only
  the newly completed starts as exclusions. A title change alone adds
  none. When verifying the edit, compare both master dates and the
  exception set even if the first open deadline matches. Moving the
  original start can change the meaning of a completed override. See
  [RFC 5545 §3.8.5.1](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.5.1).
  Upload checks and retries compare [rule parts](../lib/infrastructure/caldav/icalendar_rules.dart)
  regardless of order, preserving the spelling and value of each part,
  including extensions ([RFC 5545 §3.3.10](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.10)).
  [Task matching](../lib/infrastructure/caldav/caldav_task_match.dart)
  compares plain `EXDATE` and `RDATE` lists one value at a time, retaining duplicate
  counts and the time basis, including the exact `TZID` when present.
  A timed list can specify `VALUE=DATE-TIME` explicitly.
  Other parameters and completed overrides still require an exact match.
  These comparisons leave the stored calendar data intact.
  Stop after 4,096 steps. Unsupported selectors, ambiguous overrides
  or unsafe schedule changes cannot silently end a series. The checkbox
  reports a failure if it cannot calculate the next occurrence safely.
- **Match UTC exceptions by the original start instant.** For a UTC start
  and a later UTC deadline, carry the full start through offline completion
  and restart. Shift the deadline by the same interval as the start, even
  across midnight. Anchor relative alarms to the occurrence's start or
  deadline and keep absolute alarms at their original instant. Verify the
  master and trigger on retry. An exhausted series can retain its source
  alarm without forcing another download. See
  [Batch 6J](../TODO/CALDAV-COMPLIANCE.md#batch-6j-utc-timed-exceptions).
- **Match local exceptions by the original wall time.** Floating series
  use the device zone. Named series use the calendar's zone definition
  or the bundled database. Require the start, deadline, exclusions and
  completed occurrence identifiers to share a time basis. Step the rule
  in that clock, skipping missing local starts without consuming `COUNT`
  ([RFC 5545 §3.3.10](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.10)).
  Keep the elapsed interval from start to deadline across offset changes
  ([RFC 5545 §3.8.5.3](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.5.3)).
  Calculate relative alarms from the new anchor in the same zone.
  After travel, move a cached floating occurrence and pending start together
  only when the previous projection matches and both zones agree on the
  newly excluded starts. Preserve independent alarm edits. On retry, check
  the original zone and its definition even when two zones currently agree.
  See [Batch 6K](../TODO/CALDAV-COMPLIANCE.md#batch-6k-local-timed-exceptions).
- **Include additional starts.** For a supported rule with a start and
  deadline, merge sorted, distinct [`RDATE` values](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.5.2)
  with the rule as it advances. Only rule occurrences consume `COUNT`.
  Extra dates can follow the rule's last occurrence. Apply exclusions and
  completed overrides to the combined set. Keep the original additions
  on upload, including an added date that now has an exclusion.
  Require the same time basis as `DTSTART` and a valid start on or after
  it. Periods and mixed time bases remain unsupported for completion.
  If travel makes a floating start invalid, block writes that would
  replace the master deadline with the cached occurrence's deadline.
  See [Batch 6L](../TODO/CALDAV-COMPLIANCE.md#batch-6l-additional-dates).
- **Equal all-day dates with earlier exclusions.** For a single daily
  VTODO with a finite count and interval one, Orlin can use the day
  before `DUE` as the start when the two dates are equal. Every `EXDATE`
  must precede that proposed start. The repair requires plain date values,
  an unchanged rule and deadline, and no overrides, alarms or additional
  recurrence dates. Projection and upload use the same start. Reading
  alone leaves the source intact. A rename writes the repair, and a
  completion also excludes the newly completed start if the series
  continues. See [H10 and the H07 collision](../TODO/CALDAV-COMPLIANCE.md#batch-6e-editing-the-returned-series).
- **Verify the saved repeat.** After a timeout the queued draft still
  contains the original equal dates. Use the writer's expected start
  when checking the server copy, even if the server kept the old dates.
  A matching title and visible deadline alone cannot clear review.
  When the user keeps the draft, check for lost calendar details separately.
  Restore the original source only if it retains all server details and
  the server lost data. See [Batch 6F](../TODO/CALDAV-COMPLIANCE.md#batch-6f-verifying-a-repaired-repeat).
- **Recover blocked edits to a repeat.** When the proposed start is itself
  excluded, leave the dates alone. Applying edits requires the same resource,
  a new strong ETag, the restored start and the original deadline, finite
  daily rule and exclusion. Manual retry also checks affected collections
  whose tokens were saved before this recovery existed.
  Inside the snapshot transaction, `RepeatDetailEdit` compares the current
  draft with its saved master to identify edits to title, notes and priority,
  including explicit clears. Adopt a correction that matches all edited
  fields or store both versions with the collection token for review.
  Only report reviews saved by the transaction.
  The dialog and repository use the same proposed update. Check the
  reviewed ETag and dates again before queuing a conditional write. Apply
  only the edited fields to the latest server copy. If that write conflicts,
  compare against the corrected master and check for lost calendar details
  before accepting a match. Keep the draft if the correction disappears.
  See [Batch 6G](../TODO/CALDAV-COMPLIANCE.md#batch-6g-recovering-a-blocked-rename)
  and [Batch 6H](../TODO/CALDAV-COMPLIANCE.md#batch-6h-recovering-repeat-details).
- **Verify an undo before clearing a repeat error.** If the title, notes
  and priority all match the saved master again, the same date check still
  blocks the upload. Request a fresh read of the affected collection once,
  even during an automatic push with an unchanged token. The snapshot
  transaction checks the latest local draft again and accepts the same
  resource with either the original schedule or the verified correction.
  An unchanged strong ETag also requires identical calendar data and the
  same component index. A failed read leaves the draft available for
  manual retry. An undo never authorises a write or resolves a stored
  conflict. See [Batch 6I](../TODO/CALDAV-COMPLIANCE.md#batch-6i-reverting-blocked-details).
- **Keep the original time basis.** Unrelated edits preserve floating,
  UTC, date-only and named-zone schedules, including a start excluded by
  `EXDATE`. For repeats with exceptions, read `DUE` and calendar-day END
  reminders in the deadline's own zone. Use the start's clock for
  `EXDATE`, `RDATE`, `RECURRENCE-ID` and START reminders. Advancing to the
  next open occurrence adds an exclusion and leaves the master dates in place.
  See [Batches 6AP and 6AQ](../TODO/CALDAV-COMPLIANCE.md#batches-6ap-and-6aq).
  For a single identifiable start-relative alarm, keep the trigger and
  alarm details when both anchors advance together. For timed tasks the
  elapsed span must stay the same. Nominal days follow the start zone
  across clock changes. See [Batch 6AS](../TODO/CALDAV-COMPLIANCE.md#batch-6as-start-relative-reminders).
  For all-day tasks, preserve the positive number of calendar days from
  `DTSTART` to `DUE`. Resolve the reminder against each new start's
  midnight in the device zone. The dates themselves stay independent of
  that zone. Reject an ambiguous START alarm, a change in span or a
  conflicting `DURATION`. See [Batch 6AU](../TODO/CALDAV-COMPLIANCE.md#batch-6au-all-day-start-reminders).
  The reader and writer interpret an imported local time in a
  daylight-saving gap with the offset before the gap. New schedules still
  reject ambiguous repairs. Timed exceptions remain in the source even
  when Orlin cannot advance them. See [RFC 5545 §3.3.5](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.3.5)
  and [§3.8.5.1](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.5.1).
- **Deadlines follow starts strictly** (RFC 5545 §3.8.2.3).
  [CalendarSchedule](../lib/infrastructure/caldav/icalendar_schedule.dart)
  compares calendar days, floating clocks or instants at whole-second
  precision. It preserves an earlier compatible start, including its
  parameters. A non-repeating task with only a deadline needs no start.
  Keep standalone `DURATION` without inventing either date. Writing `DUE`
  excludes `DURATION` under [RFC 10051 §11.1](https://www.rfc-editor.org/rfc/rfc10051.html#section-11.1).
- **Orlin keeps the chosen deadline.** For a new repeat with a deadline
  or a simple start that needs repair, Orlin normally uses the preceding
  second for a time or the preceding day for a date. A weekly rule uses an
  earlier selected weekday, preserving the due weekday when selected. A
  Friday all-day repeat due on 18 December can start on 11 December.
  When adding a deadline or changing the selected weekdays, the writer
  checks that the start falls on a selected day. Reordering the same
  weekdays alone leaves the original start intact.
  This is an Orlin default. Recurrence limits apply to starts, so a final
  deadline can fall after the last permitted start. The client checklist
  covers this distinction and month boundaries.
- **Preserve the alarm when repairing identical timed dates.** A client
  can return a repeat with the same timed start and deadline and an alarm
  relative to the start. With one unambiguous time offset and identical
  source clocks and zones, Orlin can use the deadline as the anchor when
  writing an edit. This keeps a 09:00 deadline and 08:45 reminder intact
  when the start moves to 08:59:59. Only the trigger's `RELATED` parameter
  changes in an otherwise unchanged alarm. A refresh alone never writes a
  repair. See [RFC 5545 §3.8.2.3](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.2.3)
  and [§3.8.6.3](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.6.3).
- **Unsafe repairs stay local.** Orlin sets aside ambiguous schedules,
  including a change of start that could move a relative alarm or break a
  recurrence exception. The local edit stays available for correction and
  the other queued tasks can sync. Existing data is checked on upload.
- **Preserve the source when editing.** An update uses the last confirmed
  resource and its strong ETag. When a legacy cache row lacks the resource,
  Orlin fetches it first and verifies both UID and ETag before a conditional
  PUT. A different version requires review. So does a series with multiple
  VTODOs if the legacy row lacks the component index needed to identify
  the intended occurrence. Calendar properties such as
  `PRODID`, `CALSCALE`, calendar-level `UID` and extensions remain separate
  from the task. Duplicate managed fields, mixed calendar component types
  or a scheduling `METHOD` block the upload and leave the draft on device.
- **Keep edit and sync times separate.** For stored tasks without `METHOD`,
  write `DTSTAMP` and `LAST-MODIFIED` from the same saved `updatedAt` in
  UTC to the second, even after an offline delay. Preserve `CREATED` on
  edits. Read the first usable revision from `LAST-MODIFIED`, `DTSTAMP`
  and `CREATED` in that order. A scheduling message's `DTSTAMP` dates the
  message and cannot supply a task revision. See
  [RFC 5545 §3.8.7.2](https://www.rfc-editor.org/rfc/rfc5545.html#section-3.8.7.2).
  A successful upload records sync time in `lastSyncedAt`. SQLite also
  records `last_pushed_at_ms` on the acknowledged row so a stale REPORT
  can omit it for up to two minutes without removing it locally, even
  after restart. Downloads alone grant no such protection.
  When this protection retains a missing task, clear the list's cached
  sync token and collection tag in the same transaction. The next sync
  must recheck the listing even if the server markers stay unchanged.
  An authoritative listing after the grace period can then remove the
  missing synced row.
- **Keep unedited properties.** Orlin replaces changed fields in the selected
  VTODO and appends new ones before its children. The placeholder “Untitled
  task” is for display. An absent or blank summary survives completing the
  task. A rename preserves partial progress and the original deadline when
  it remains compatible with the start. Completing and reopening set progress
  to 100 and 0 respectively. Revision timestamps and the date and recurrence
  validation rules above still apply.
- **Text and parameters use different encodings.** The parser finds
  delimiters outside quoted parameters and decodes RFC 6868 caret escapes
  once. TEXT uses RFC 5545 backslash escapes. A pasted CRLF, CR or LF maps
  to one newline in the cache and an escaped newline in the property.
  Unsupported control characters block the upload before line folding.
  A title edit retains the original `DESCRIPTION` including `ALTREP`.
  Changing a title or note removes its stale alternate rendering and keeps
  `LANGUAGE` and other parameters.
  Cache version 3 repairs a known Betterbird HTML prefix only on clean rows
  confirmed by the saved component and UID. The original source and ETag
  stay intact and this repair queues no upload.
- **Keep task status separate from sync status.** [RFC 10051 §11.2](https://www.rfc-editor.org/rfc/rfc10051.html#section-11.2)
  adds `PENDING` and `FAILED` as task states. Both remain incomplete. Cache
  version 4 restores these values on older open rows and conflict drafts
  only when the selected VTODO and UID confirm the status. The upgrade
  leaves pending advances, sync state, timestamps and validators alone.
  If an older edit has no source, a GET with the matching strong ETag can
  supply the status. An ambiguous component selection blocks the upload.
- **Recurrence follows the actual start** (§3.3.10). Read rule parts in
  any order and write `FREQ` first. A `DATE` start excludes `BYHOUR`,
  `BYMINUTE` and `BYSECOND`. The picker supplies a last day such as
  `UNTIL=20261225`. A date-only start keeps that day. Floating times use
  23:59:59 with no zone. UTC and named-zone starts use the end of that
  day in the start zone, expressed in UTC. The picker and summary convert
  back in the same zone. A missing weekly `BYDAY` defaults to the start
  weekday when available.
- **Select one VTODO and preserve its siblings.** A fresh read selects the
  master regardless of order, or the first override when there is no master.
  The cache keeps the selected position in `source_todo_index` alongside
  `source_calendar_data`. Older rows retain position zero, matching the old
  parser so an offline override edit cannot be applied to the series by mistake.
  A malformed component tree or inconsistent UID blocks the write.
- **Keep task fields separate from children.** Orlin writes task properties
  before child components and retains unmodelled task properties, embedded
  time zones, and other VTODOs. Reminder edits target only the selected
  DISPLAY alarm. Other alarms keep their original data except for trigger
  changes required when their date anchor disappears.
- **Read attachments from the selected task.** The auto-disposed
  `taskAttachmentsProvider` uses the cached calendar and the same component
  index and UID checks as conflict matching. Only direct `ATTACH` properties
  belong to this task. The original lines remain in the calendar, including
  duplicates and unsupported values. There is no second file store or schema
  change. The [reader](../lib/infrastructure/caldav/icalendar_attachments.dart)
  validates Base64 and decodes inline files on request. Only UTF-8
  `text/plain` up to 32 KiB can be previewed. The viewer renders selectable
  text without interpreting markup. External HTTP(S) links expose only
  their host to the viewer. No HTTP client, credentials or OS file handler
  participates in this read path.
- **Saving a copy is an explicit action.** The [transfer service](../lib/features/tasks/application/attachment_transfer.dart)
  decodes inline bytes offline or invokes an isolated [HTTP downloader](../lib/infrastructure/attachments/http_attachment_downloader.dart).
  Each download uses a fresh client with no CalDAV credentials, session or
  referrer. Only HTTP(S) links without embedded credentials qualify.
  HTTP is unencrypted and can be blocked by the OS. A single 30-second
  deadline covers up to five same-origin redirects and the response body.
  Require a complete, uncompressed 200 response. Enforce 10 MiB before
  decoding or from the declared and streamed lengths to bound memory
  while handing bytes to the native picker. Closing the viewer cancels
  pending downloads. Only a foreground viewer may open the picker.
  Suggest a portable filename with a conservative extension list and a
  numbered fallback. Ignore URL paths and response filenames. Discard the
  returned URI. Never open the output or change the task or sync queue.
- **Check each attachment on write verification.** A verification GET or
  matching conflict must retain each unfolded attachment line as many times
  as it appeared. Reordering and refolding are harmless. A missing or
  changed line keeps the draft available for review. A metadata rewrite
  can also trigger review because the comparison is deliberately exact.
  The comparison dialog uses the repository's rule for selecting the
  source calendar on **Keep my changes**.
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

Use the [loopback server](../test/support/fake_caldav_server.dart) for
routine CalDAV checks. [Client examples](../test/infrastructure/caldav/caldav_client_round_trip_test.dart)
compare synthetic resources before and after a single edit, including
the server's refolded copy. [Offline tests](../test/features/tasks/application/offline_recurrence_sync_test.dart)
close and reopen a temporary SQLite database, replay queued edits and
check that another sync makes no writes. Keep real server and client
checks separate and opt in with explicit local configuration.

## Out of scope for version 1

Do not design or build these yet:

- Web support
- Linux support
- Local-only account mode
- Calendar events
- Notes
- Contacts
- Advanced recurrence editing beyond simple VTODO rules and completing
  supported occurrences
- Sharing
- Collaboration
- Server-side push notifications
- Background sync beyond the bounded v1 periodic refresh
- AI features
- Payment features

The architecture should allow future expansion, but version 1 should remain narrow.
