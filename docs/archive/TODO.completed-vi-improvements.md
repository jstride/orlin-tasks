# V1 Workboard

## Current Focus

Finish the remaining V1 release gaps: data export, accessibility/keyboard
polish, notification release verification and UI review follow-up.

## Completed Milestones

- [x] Foundation
- [x] Windows adaptive design pass
- [x] Core todo functionality
- [x] Standards-based vTODO features
- [x] App polishing

Detailed completed checklists are archived in
`docs/archive/TODO.completed-v1-ui.md`.

## Primary design references

- `docs/DESIGN.md`
- `docs/design_system/orlin todo app design.pdf`
- `docs/design_system/Orlin Todo App.dc.html`
- `docs/design_system/design-system.html`

## V1 Multi-Account Handling

- [x] Account model and storage
  - [x] Support multiple saved CalDAV account metadata rows
  - [x] Keep credentials isolated per account in secure storage
  - [x] Preserve existing single-account installs by treating the current account as the first saved account
  - [x] Add account-level enabled/disabled state for future temporary disconnects

- [x] Account setup and management
  - [x] Add "Add account" flow without replacing the existing account
  - [x] Add account switcher or account list in Settings > Accounts
  - [x] Add account reconnect/update password action per account
  - [x] Add remove account flow with clear warning about local cached data

- [x] Task list and task scoping
  - [x] Show account identity on task lists where needed
  - [x] Ensure Today, Lists, smart filters and search aggregate across enabled accounts
  - [x] Allow filtering the app by account as well as by task list
  - [x] Prevent task/list ID collisions across accounts

- [x] Multi-account sync behavior
  - [x] Sync all enabled accounts from manual sync
  - [x] Keep per-account sync status, warnings and logs
  - [x] Ensure one account failure does not block other accounts from syncing
  - [x] Include account display name in user-facing sync errors when useful

## V1 Sync

- [x] Enable periodic refresh
  - [x] Add an option in settings to set account refresh at 5/15/30/60m
  - [x] Use the settings option to sync automatically based on the time frequency

## V1 Testing and Sync Hardening

- [x] Build local CalDAV test harness
  - [x] Add an in-process fake CalDAV/WebDAV server using Dart `HttpServer`
  - [x] Support multiple fake CalDAV accounts with isolated credentials and task collections
  - [x] Support PROPFIND principal discovery, calendar home discovery and task collection discovery
  - [x] Support REPORT task listing with vTODO calendar-data and ETags
  - [x] Support PUT create/update with `If-None-Match` and `If-Match`
  - [x] Support DELETE with ETag handling
  - [x] Support configurable failures: 401, 408, 409/412, malformed XML and server timeout

- [x] CalDAV sync CRUD integration tests
  - [x] Run CRUD sync tests for at least two configured accounts
  - [x] Create task locally and verify remote vTODO is created
  - [x] Edit task locally and verify remote vTODO is updated with ETag
  - [x] Complete and uncomplete task locally and verify remote STATUS/COMPLETED fields
  - [x] Delete task locally and verify remote object is deleted
  - [x] Sync remote-created task into local cache
  - [x] Sync remote-updated task into local cache
  - [x] Sync remote-deleted task handling without duplicate resurrection
  - [x] Preserve due date, reminder VALARM, RRULE, priority and notes through sync

- [x] Offline and pending queue tests
  - [x] Queue create/update/delete while server is unavailable
  - [x] Retry queued changes successfully when server becomes available
  - [x] Keep pending create as pending when upload fails
  - [x] Keep pending update/delete recoverable when upload fails
  - [x] Ensure immediate CRUD-triggered sync does not lose local changes

- [x] Conflict and failure behavior tests
  - [x] Create UID conflict resolves to refreshed remote task when same UID exists
  - [x] Update ETag conflict surfaces a task-specific warning
  - [x] Delete ETag conflict surfaces a task-specific warning
  - [x] Authentication failure shows reconnect/account guidance
  - [x] HTTP 408 timeout logs useful details and shows failure toast
  - [x] Malformed CalDAV XML fails safely without corrupting cache

- [x] UI workflow tests with sync
  - [x] Show and switch between two CalDAV accounts in the home/settings shell
  - [x] Add/edit/complete/delete from UI using fake CalDAV sync service
  - [x] Verify success, warning and failure SnackBars use Material 3 styling
  - [x] Verify Settings > About logs include sync request method/path/status/duration
  - [x] Verify problematic task title appears in conflict/warning messages
  - [x] Verify completed filter and Lists view stay correct after sync refresh

## V1 Design System Compliance

Bring the app into line with the refreshed `docs/DESIGN.md`, implemented by
`lib/app/theme/app_theme.dart`. Visual reference: `docs/design_system/design-system.html`.

- [x] Theme foundation
  - [x] Add `google_fonts` to `pubspec.yaml`
  - [x] Drop in `lib/app/theme/app_theme.dart` (`OrlinTheme.light` / `.dark`)
  - [x] Wire `MaterialApp(theme: OrlinTheme.light, darkTheme: OrlinTheme.dark, themeMode: …)` with `useMaterial3: true`
  - [x] Persist `themeMode`, default `ThemeMode.system`, load before first frame
  - [x] Remove the old v0 theme / hand-picked hex setup
  - [ ] Fix the logo to be light/dark aware on the loading page
  - [ ] Fix the logo to be light/dark aware on the splash page

- [x] Colour compliance
  - [x] Audit widgets for `Color(0x…)` and `Colors.*`; replace with `Theme.of(context).colorScheme.<role>`
  - [x] Correct primary family — primary `#9FD3AD`, onPrimary `#07391E`, primaryContainer `#245132`, onPrimaryContainer `#BBF0C8` (no more `#7eb894` as dark primary)
  - [x] Map semantic colours to roles: overdue → `error`, account/teal → `tertiary` & `tertiaryContainer`, selected → `secondaryContainer`, completed → `primary`
  - [x] Use the surface-container tiers in order; remove custom `BoxShadow` elevation in dark mode (FAB resting shadow excepted)
  - [x] Verify the generated light scheme roles pass WCAG AA for onSurface/onSurfaceVariant and the error red

- [x] Typography
  - [x] Adopt the M3 `TextTheme` from the theme; stop setting `fontSize`/`fontWeight` inline
  - [x] Roboto Flex for display/headline/title, Roboto for body/label (via `google_fonts`)
  - [x] Page titles → `headlineMedium`; section headers → `headlineSmall`; task titles → `bodyLarge`/`bodyMedium`; metadata → `bodySmall`; buttons/chips → `labelLarge`; section tags → `labelSmall`
  - [x] Sentence case throughout (no Title Case)

- [x] Shape
  - [x] Standardise radii via shape themes, not per-widget values
  - [x] Cards / list-tile groups `12`, FAB `16`, chips/checkboxes `8`, text-field top `4`, bottom sheets & dialogs `28`, buttons stadium

- [x] Components → real M3 widgets
  - [x] Cards/groups → `Card`/`Material` on `surfaceContainer`
  - [x] Buttons: Filled (primary), tonal (secondaryContainer), Outlined, Text — height `40`
  - [x] FAB: `primary` background, `onPrimary` icon, 56dp; promote to rail top on medium/expanded
  - [x] Theme filters as `FilterChip` with `secondaryContainer` selected state
  - [ ] Apply themed filters at all call sites still flagged in `docs/reviews/`
  - [x] Theme text fields as M3 filled (`surfaceContainerHigh`, bottom indicator)
  - [ ] Apply themed text fields at all call sites still flagged in `docs/reviews/`
  - [x] `Checkbox` (radius 6, `error` border when overdue) and `Switch` themed
  - [x] Settings toggles → `SwitchListTile`; rows → `ListTile`
  - [ ] Ensure the edit screens use 24h for the time pickers when using 24h.

- [x] Navigation IA
  - [x] v1 tabs: **Today · Lists · Settings** — remove the Calendar tab/rail item
  - [x] `NavigationBar` < 600dp, `NavigationRail` 600–839dp, rail + list-detail ≥ 840dp
  - [x] Active item indicator uses `secondaryContainer` / `onSecondaryContainer`

- [x] Iconography
  - [x] Use Material Symbols **Rounded**, weight 300–400, optical size 24
  - [x] Filled variant for active nav and the brand mark only; outlined elsewhere

- [x] Motion
  - [x] Use `OrlinMotion` durations/curves (screen 300, state 200, sheet 250, complete 150)
  - [x] Task-completion animation only; respect system reduce-motion

- [x] Settings → Appearance
  - [x] 3-way `SegmentedButton<ThemeMode>` (System / Light / Dark) replacing the static row

- [ ] Verification pass
  - [ ] Compare screens against `design-system.html` and the updated mockup
  - [ ] Test light / dark / system matrix incl. a live OS switch, across phone / tablet / desktop widths
  - [ ] Verify the first-run flow in light mode, including muted text contrast

## V1 Product and Release Gaps

- [x] Reconnect account flow
  - [x] Replace placeholder reconnect action with real credential update
  - [x] Validate updated credentials before saving
  - [x] Trigger sync after reconnect succeeds

- [x] Sync visibility and recovery
  - [x] Show per-task sync state in list/detail views
  - [x] Add a clear conflict/review state for tasks that need user attention
  - [x] Add retry action for failed pending changes

- [ ] Data portability
  - [ ] Export tasks as iCalendar `.ics`
  - [ ] Export tasks as JSON
  - [ ] Document export/privacy behavior in README

- [ ] Accessibility and keyboard polish
  - [ ] Keyboard traversal for nav rail, task list, dialogs and settings
  - [ ] Screen reader labels for icon-only controls
  - [ ] High contrast check for dark and light themes

- [ ] On-device task notifications
  - [x] MVP
    - [x] Evaluate `flutter_local_notifications` first as the default local notification library for Android, iOS and Windows
    - [x] Confirm Windows support uses native toast notifications shown through the OS notification center/taskbar
    - [x] Confirm package/platform limitations that affect v1 scope, especially Windows package identity/MSIX requirements and platform scheduling limits
    - [x] Document the package decision and platform constraints in `docs/ARCHITECTURE.md`
    - [x] Define v1 notification rules based on existing task data
    - [x] Support explicit task reminders first, then due-date fallback rules where no reminder exists
    - [x] Decide default behaviour for date-only due tasks, overdue tasks and completed tasks
    - [x] Keep all notification generation and scheduling on-device only
    - [x] Reuse existing task due-date/reminder fields where possible before adding new local-only fields
    - [x] Preserve CalDAV/vTODO interoperability and avoid introducing notification data that cannot round-trip safely
    - [x] Add a notification service abstraction separated from widgets and CalDAV code
    - [x] Add a scheduler/reconciliation layer that maps local tasks to pending OS notifications
    - [x] Use stable notification IDs derived from local task identity so updates replace existing alerts cleanly
    - [x] Rebuild scheduled notifications after task create/edit/complete/delete and after sync refreshes
    - [x] Cancel notifications immediately when a task is completed, deleted or no longer eligible
    - [x] Request notification permissions using platform best practice and only when needed
    - [x] Configure Android channels/categories with sensible defaults for task reminders
    - [x] Configure Windows toast activation payloads so tapping a notification can open the relevant task
    - [x] Add task editor controls for reminder date/time that match the app's current due-date UX
    - [x] Add unit tests for notification eligibility, fallback timing rules and notification ID generation
    - [x] Add repository/service tests for schedule, reschedule and cancel flows after task CRUD and sync

  - [x] Polish
    - [x] Add a Settings > Notifications screen using Material 3 components and existing theme tokens
    - [x] Add user-facing settings for notification enable/disable and default due-date reminder timing
    - [x] Provide clear copy for permissions, disabled OS notifications and unsupported platform behaviour
    - [x] Add in-app feedback for notification scheduling failures without exposing technical jargon
    - [x] If local-only notification preferences are needed, store them outside CalDAV-owned task fields
    - [x] Configure iOS/macOS foreground/background notification handling as required by the chosen plugin
    - [x] Handle app startup rehydration so local notifications are restored after restart/device reboot where supported
    - [x] Add widget tests for notification settings, task reminder editing and permission guidance states

  - [ ] Release hardening
    - [x] Confirm Windows packaging/release steps needed for reliable toast behaviour in production builds
    - [x] Add Windows-focused manual verification steps for toast display, click-through and cleared/completed task behaviour
    - [ ] Run a cross-platform verification pass for notification permissions, schedule accuracy and completed-task cancellation behaviour

- [x] Windows release checklist
  - [x] Document release build steps
  - [x] Confirm bundled SQLite/native assets in release build
  - [x] Confirm Windows icon in executable, taskbar and Alt-Tab
  - [x] Document icon cache troubleshooting
  - [x] Create a docs/BUILD.md that documents how to setup Github for daily/alpha/beta/prod builds of the app
  - [x] Create a docs/CONTRIBUTING.md that documents how to contribute to the project, include that it needs to follow the design, architecture etc. and have tests
  - [x] Create a docs/GIT.md that details how we should use git to support the decisions above
  - [x] Create a docs/WINGET.md that details what we need to do get the app available via winget
  - [x] Create a docs/VERSIONING.md that details how we should manage version naming/etc.
  - [x] Update the readme to include links and relevant content for the various .md files

# UI/Design/Material 3 Review Backlog

Detailed screen and theme review checklists live in `docs/reviews/` so the
workboard does not duplicate review text that can drift. Use these files as the
current backlog for UI, Material 3 and copy polish:

- `docs/reviews/first-run-splash.md`
- `docs/reviews/first-run-account-setup.md`
- `docs/reviews/today.md`
- `docs/reviews/lists.md`
- `docs/reviews/settings.md`
- `docs/reviews/cross-cutting.md`
- `docs/archive/reviews/beta/theme-code.md`
