# Check a client export offline

[Batch 6AZ](../TODO/CALDAV-COMPLIANCE.md#6az--client-exports) needs exports
created by each client. Use a disposable list with fictional data. Keep the
original and sanitised files outside the repository. The test reads only
the files you select and the three synthetic controls. It uses an in-memory
HTTP client and never connects to an account.

## Prepare one example

Export the list or save the synced CalDAV resource from the test collection.
Keep one VTODO in its VCALENDAR, including the original alarms and time zones.
Remove personal details from the calendar header, task, alarms and extension
fields. Replace identifiers and references consistently. Check folded lines,
links, email addresses and attachments before running the test.

| Client | Scenario to compare with the synthetic sample |
| --- | --- |
| [Thunderbird](../test/fixtures/caldav_6av_thunderbird.ics) | Use a start, zoned deadline and display reminder. Snooze it and check for `X-MOZ-LASTACK` and `X-MOZ-SNOOZE-TIME`. |
| [Apple Reminders](../test/fixtures/caldav_6av_apple_reminders.ics) | Use an all-day daily repeat with a start, deadline, excluded date and `X-APPLE-SORT-ORDER`. |
| [Nextcloud](../test/fixtures/caldav_6av_nextcloud.ics) | Use a subtask with a parent, categories and `X-OC-HIDESUBTASKS`. Keep the child task and its parent reference. |

If the client omits a field, record that difference. Adding it by hand
would conceal what the client wrote.

## Run from the project root

Set only the variables for the files you have. In PowerShell, for example,
use a temporary shell session with these settings.

```powershell
$env:ORLIN_THUNDERBIRD_EXPORT = "$HOME/orlin-checks/thunderbird.ics"
$env:ORLIN_APPLE_REMINDERS_EXPORT = "$HOME/orlin-checks/reminders.ics"
$env:ORLIN_NEXTCLOUD_EXPORT = "$HOME/orlin-checks/nextcloud.ics"
flutter test --no-pub test/infrastructure/caldav/caldav_client_export_test.dart
```

In Bash, prefix the same variable names with `export` and omit the spaces
around `=`.

Each supplied file must cover the fields in its scenario. The test compares
the original with a conditional PUT after one title edit, a verification GET
and a fresh REPORT. It allows revision timestamps to change and the known
one-day start correction for equal all-day Reminders dates. It checks the
remaining properties, time zones and child components after unfolding.

Record the client version, platform, capture method and result for each
`supplied export` test separately. A skipped test or a passing synthetic
control leaves that client's verification open.
