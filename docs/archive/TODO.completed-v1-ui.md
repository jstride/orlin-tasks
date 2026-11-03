# Completed V1 UI and Core Milestones

This archive preserves completed checklist detail that used to live in
`TODO.md`. Keep `TODO.md` focused on active and near-term work.

Primary design references:

- `docs/DESIGN.md`
- `docs/orlin todo app design.pdf`
- `docs/App Design/Orlin Todo App.dc.html`

## Completed Foundation

- [x] Replace default Flutter counter app
- [x] Add Riverpod
- [x] Add application shell
- [x] Create theme system
- [x] Apply initial orlin design tokens
- [x] Create core domain models and repository interfaces
- [x] Create secure credential storage abstraction
- [x] Create account setup flow
- [x] Discover CalDAV task lists
- [x] Load CalDAV vTODO tasks from discovered task lists
- [x] Store non-secret account metadata locally
- [x] Store CalDAV task lists and tasks locally

## Windows Adaptive Design Pass

- [x] Add startup decision flow
  - [x] Load local account metadata on launch
  - [x] Show onboarding/setup when no account exists
  - [x] Open cached task app shell when account exists
- [x] Implement wide onboarding / first-run screen
  - [x] orlin identity block
  - [x] CalDAV/open-standards value copy
  - [x] Connect account CTA
- [x] Refine account setup for the wide design
  - [x] Use settings/account visual language from the design
  - [x] Show connection and sync status after success
  - [x] Navigate to home after successful setup and initial sync
- [x] Build adaptive wide app shell for Windows
  - [x] Apply the design in the TODOS.MATERIAL.md
  - [x] 96px navigation rail
  - [x] Main content pane
  - [x] Optional task detail pane
  - [x] Tabs: Today, Lists, Settings
- [x] Build Today home screen
  - [x] Header with date and task count
  - [x] List filter chips
  - [x] Overdue, today and completed groups
  - [x] Task selection
  - [x] Empty detail state
  - [x] Task detail pane
- [x] Build Lists screen
  - [x] CalDAV task collection cards
  - [x] Smart lists: Today, Upcoming, Flagged
  - [x] Single-list task preview
- [x] Build Settings screen
  - [x] Connected account card
  - [x] Last sync status
  - [x] Account setup/reconnect form
  - [x] Appearance/theme placeholder

## Core Todo Functionality

- [x] Create task
  - [x] Wide add-task dialog
  - [x] Title, list, due date and notes fields
  - [x] Save locally with pending create sync state
  - [x] Create remote vTODO via CalDAV
- [x] Edit task
  - [x] Editable title
  - [x] Editable list, due date and notes
  - [x] Save locally with pending update sync state
  - [x] Update remote vTODO via CalDAV with ETag handling
- [x] Complete and uncomplete task
  - [x] Local state update
  - [x] Calm completion treatment
  - [x] Remote vTODO status sync
- [x] Delete task
  - [x] Confirm destructive action
  - [x] Queue/delete local record safely
  - [x] Delete remote vTODO via CalDAV
- [x] Manual sync
  - [x] Refresh task lists
  - [x] Refresh remote tasks
  - [x] Push pending local changes
  - [x] Show friendly sync failures

## Standards-Based VTODO Features

- [x] Upcoming smart list from vTODO due dates
- [x] Flagged smart list using vTODO `PRIORITY`
- [x] Reminder support using iCalendar `VALARM`
- [x] Recurring task support using iCalendar `RRULE`
- [x] Task due-date calendar view

## Testing Checklist

- [x] Fix brand icon looking pixelated
- [x] Startup routing with and without saved account metadata
- [x] Account setup success and failure paths
- [x] Task grouping: overdue, today, completed and upcoming
- [x] List filtering
- [x] Task create/update/delete repository behavior
- [x] Sync state transitions
- [x] CalDAV vTODO create/update/delete serialization
- [x] Wide Windows layout smoke tests

## App Polishing

- [x] Date Time Update
  - [x] Set timezone in user settings (default to system timezone if possible)
  - [x] Allow local setting of date/time format (default to system if possible)
- [x] Completed Tasks
  - [x] Hide completed tasks from the today screen
  - [x] Add completed as a smart filter to show them
- [x] Pull calendar settings from CalDAV
  - [x] Add a setting switch that defaults to "Adjust calendar colours to theme"
  - [x] Implement the colour provided by the calendar and alter it to match Material 3
  - [x] Ensure the Lists section of the app uses the calendar colours
- [x] Lists
  - [x] When clicking a list, show the list of tasks instead of editing a task
  - [x] Show completed tasks at bottom of list view
