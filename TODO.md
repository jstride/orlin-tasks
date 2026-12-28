# orlin — TODO

Source of truth: [`docs/DESIGN.md`](docs/DESIGN.md). Detailed review history and the
current checklist live in `TODO/TODO.md`; earlier checklists are archived in
`TODO/archive/`. Drift between the app and the published design system
(`../orlin-design-system/`) is tracked in
`docs/reviews/design-system-alignment.md`.

## Task rows and selection

- [x] Show a bell beside a reminder time when the task has no deadline.
- [x] Close task detail and clear its highlight when selection starts.
- [x] Add Delete to the selection menu with a count and a warning for repeats.
- [ ] [Check reminder and selection behaviour on device](TODO/TODO.md#17-task-rows-and-selection).
- [ ] Offer a choice between deleting one occurrence and the entire series.
      Delete currently removes the whole series after confirmation.

## CalDAV compliance

See [batches 6AK–6AM](TODO/CALDAV-COMPLIANCE.md#batches-6ak6am) for device zone checks, partial progress and the final occurrence of a repeat.

- [ ] Work through the [CalDAV compliance checklist](TODO/CALDAV-COMPLIANCE.md).
      Phase 1 and Batches 2A–2E, 3A–3C and 4A–4F passed local checks.
      Phase 4 covers safe retries, server errors, authentication, calendar
      homes and log privacy. Phase 5 covers attachment previews, explicit
      downloads and saving copies (C23), imported starts and calculated
      deadlines (R17), and device time zones and reminder checks (R18).
      [Phase 5 device checks](TODO/CALDAV-COMPLIANCE.md#phase-5-device-checks)
      still need per-client alert times and file picker coverage on Android,
      iOS and macOS.
      [Batch 6A](TODO/CALDAV-COMPLIANCE.md#batch-6a-recurring-tasks)
      verified H02 simultaneous completions. Reminders still showed an
      earlier H01 deadline than Orlin and Betterbird. The earlier
      [reminder checks](TODO/CALDAV-COMPLIANCE.md#repeat-compatibility)
      remain open where delivery times or client results are missing.
      [Batch 6B](TODO/CALDAV-COMPLIANCE.md#batch-6b-time-zones) covers
      legacy and Windows zone names. H03–H05 passed the offline Perth–Sydney
      round trip. On Windows, Orlin switched from Sydney to Hobart while
      running, even though both zones had the same UTC offset.
      [Batch 6C](TODO/CALDAV-COMPLIANCE.md#batch-6c-reminders-comparison)
      confirmed that Orlin and Betterbird agree on all four first open
      deadlines. Reminders showed H06–H08 one day earlier and agreed on
      H09. [Batch 6D](TODO/CALDAV-COMPLIANCE.md#batch-6d-reminders-completion)
      confirmed that Reminders recorded H10's excluded deadline as
      completed. H11 advanced correctly.
      [Batch 6E](TODO/CALDAV-COMPLIANCE.md#batch-6e-editing-the-returned-series)
      verified locally that Orlin can rename H10 and finish both remaining
      occurrences. [Batch 6F](TODO/CALDAV-COMPLIANCE.md#batch-6f-verifying-a-repaired-repeat)
      checks that a saved rename cannot hide a rejected start correction.
      [Batch 6G](TODO/CALDAV-COMPLIANCE.md#batch-6g-recovering-a-blocked-rename)
      recovers a pending title when the server corrects H07's dates.
      [Batch 6H](TODO/CALDAV-COMPLIANCE.md#batch-6h-recovering-repeat-details)
      also recovers notes and priority while preserving newer server edits.
      [Batch 6I](TODO/CALDAV-COMPLIANCE.md#batch-6i-reverting-blocked-details)
      clears the error after all edits are undone and the server copy is verified.
      [Batch 6J](TODO/CALDAV-COMPLIANCE.md#batch-6j-utc-timed-exceptions)
      skips excluded and completed UTC occurrences through offline edits and retries.
      [Batch 6K](TODO/CALDAV-COMPLIANCE.md#batch-6k-local-timed-exceptions)
      covers floating and named-zone repeats across daylight saving and travel.
      [Batch 6L](TODO/CALDAV-COMPLIANCE.md#batch-6l-additional-dates)
      includes extra dates when completing a repeat and verifies them after sync.
      [Batch 6M](TODO/CALDAV-COMPLIANCE.md#batch-6m-monthly-weekdays)
      advances imported monthly rules such as the third Monday and keeps
      fixed alarms at their original time.
      [Batch 6N](TODO/CALDAV-COMPLIANCE.md#batch-6n-multiple-monthly-weekdays)
      handles several matching weekdays in the same month and checks
      offline completions against the server's copy.
      [Batch 6O](TODO/CALDAV-COMPLIANCE.md#batch-6o-monthly-calendar-days)
      advances monthly schedules with several numbered days, including
      days counted from the end of the month and weekday filters.
      [Batches 6P to 6R](TODO/CALDAV-COMPLIANCE.md#batches-6p-to-6r-selected-months-and-yearly-repeats)
      cover selected months, yearly weekday patterns and numbered days
      of the year. H15–H17 passed the Windows and Betterbird date checks.
      [Batches 6S to 6U](TODO/CALDAV-COMPLIANCE.md#batches-6s-to-6u-daily-and-weekly-filters)
      cover daily and weekly filters and positions within a week.
      H18–H20 passed the Windows and Betterbird date checks.
      [Batches 6V to 6X](TODO/CALDAV-COMPLIANCE.md#batches-6v-to-6x-missing-times-multiple-times-and-week-numbers)
      cover missing local times, multiple times per day and numbered weeks.
      H21–H23 passed in Orlin. Betterbird showed H23 one week late
      after the second completion. Check the stored series before editing it.
      [Batches 6Y to 6AA](TODO/CALDAV-COMPLIANCE.md#batches-6y-to-6aa-time-positions-and-filtered-weeks)
      cover time positions across a day or longer period and calendar
      filters on numbered weeks. H24–H26 passed the date and history checks.
      Betterbird's H25 summary disagreed with the stored weekly rule.
      [6AB–6AD](TODO/CALDAV-COMPLIANCE.md#batches-6ab-to-6ad) recheck
      missing uploads, protect explicit repeat dates and handle daylight
      saving gaps in time positions. H27–H29 passed in Orlin and Betterbird.
      Batches 6AE to 6AG protect repeated clock times, recurring alarms and
      task metadata. [H30–H32](TODO/CALDAV-COMPLIANCE.md#live-check-for-h30h32)
      passed the Windows and Betterbird checks.
      [Batches 6AH to 6AJ](TODO/CALDAV-COMPLIANCE.md#batches-6ah-to-6aj)
      verify alarm details, starts on one-off tasks with deadlines and
      whether recurring dates use UTC, floating time or a named zone.
      [H33–H35](TODO/CALDAV-COMPLIANCE.md#live-check-for-h33h35)
      passed the Windows and Betterbird export comparison.
      R20 stays open for the ambiguous exclusion and differences between clients.

## Open: device checks and store submission

Cannot be closed from the codebase — they need real devices, an OS or a store
console. Detail in `TODO/TODO.md` §16.

- [ ] Windows startup splash: run a Windows build once, watch the first frames.
- [ ] Android adaptive icon: check under the OS mask shapes (and themed icons).
- [ ] macOS Dock icon: check next to other icons; regenerate with the
      continuous-corner curve if it reads off.
- [ ] iOS icons on a device; no alpha warning on archive validation.
- [ ] Re-check each store's current icon and graphic specs before uploading.
- [ ] Review the Play feature graphic (the one asset with real design freedom).
- [ ] Microsoft Store logos — only if that store becomes a channel.
- [ ] First run on an iPhone with a larger text size: header no longer clips
      ("Todav"), Periodic refresh shows as a menu, the permission prompt reads
      "orlin tasks" (DESIGN.md §first run, v9.44).
- [ ] Settings on an iPhone: scrolling a section collapses the title beside
      the back arrow, Default reminder time is a menu, About shows the real
      build version (check a CI build shows its run number) (DESIGN.md v9.45).
- [ ] Today and a list (e.g. Gifts) on an iPhone: Today's title, sync and ⋮
      stay pinned while the date and chips scroll away; a list's back and ⋮
      stay pinned while its title collapses; a short list never collapses
      when pulled; long-press selection shows "N selected" in the pinned row
      (DESIGN.md v9.47).
- [ ] iPhone: task-row checkbox and list dot sit centred on two-line rows; no
      + button on Settings; Accounts shows the account, Add account, then
      Periodic refresh (DESIGN.md v9.48).
- [ ] iPhone pickers and rotation: the Schedule sheet keeps Clear date /
      Cancel / Save on screen while the calendar scrolls; a picker opened in
      landscape fits its dialog and still fits after rotating back; the rail
      in landscape scrolls; account status lines wrap under the switch at a
      large text size (DESIGN.md v9.50).
- [ ] iPhone list page (e.g. Divorce): + is bottom-right and opens New task
      with that list selected; the last row scrolls clear of it (DESIGN.md
      v9.51).
- [ ] iPhone Today and a list: checkboxes and OVERDUE / ACTIVE headers start
      under the "T" of the title, dividers run from there to under the ⋮,
      long titles show more before "…"; a long-press highlight reaches 8dp
      from the screen edges (DESIGN.md v9.52).
- [ ] iPhone reminders with the app closed: a reminder set in the app fires
      while it is closed; with many dated tasks, later reminders still fire
      after the app has been opened since (reminder budget, ARCHITECTURE.md).

## Fixes from the v8.6 update (task-detail completion)

- [x] **Remove the duplicate "Mark complete"/"Mark incomplete" app-bar pill**
      on the task-detail screen. The title checkbox is now the sole completion
      control (§completing a task — detail page). Move any "mark complete"
      affordance still wanted into the `more_vert` overflow menu instead.
- [x] **Fix the completion state-sync bug**: on the compact/medium full-screen
      detail route, ticking the checkbox didn't repaint the header control or
      the checkbox itself, even though the task was actually completed
      underneath (confirmed: reopening at an expanded width showed it
      correctly completed). Full-screen route and side-pane must read from one
      shared completion state and repaint immediately on either.
- [x] **Wire the 150ms `Easing.standard` checkbox-fill + strikethrough
      transition** on the detail screen to match the list-row acknowledgement
      (changelog 8.4/8.5).
