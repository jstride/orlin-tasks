<p align="center">
  <img src="assets/branding/orlin-icon.png" alt="orlin tasks icon" width="96">
</p>

# orlin tasks

[![CI](https://github.com/jstride/orlin-tasks/actions/workflows/ci.yml/badge.svg)](https://github.com/jstride/orlin-tasks/actions/workflows/ci.yml)
[![Licence: MPL 2.0](https://img.shields.io/badge/licence-MPL%202.0-blue.svg)](LICENSE)

A calm, privacy-focused task manager for iOS, Android, Windows and macOS that
stores your tasks on **your own CalDAV server**, using open standards, with no
accounts, tracking or cloud service of ours in between.

orlin tasks is built with Flutter. It reads and writes standard iCalendar
`VTODO` items over CalDAV, so the same tasks show up in other clients such as
Thunderbird, Apple Reminders and Nextcloud Tasks.

> **Status: alpha (0.1.x).** orlin tasks is under active development and has
> not had a production release yet. Expect rough edges, and keep your server
> backed up as you would with any new sync client. Feedback and bug reports are
> very welcome.

## Why orlin tasks

- **Your data stays yours.** Tasks live on the CalDAV server you choose. There
  is no orlin service, no sign-up and no telemetry, analytics, advertising or
  crash-reporting SDK. The only network traffic is to the CalDAV servers you
  configure.
- **Open standards.** CalDAV, WebDAV and iCalendar (RFC 4791, RFC 5545). Nothing
  proprietary, so you can leave at any time.
- **Works offline.** Tasks are cached in a local SQLite database. Changes made
  offline are queued and synced safely when you reconnect.
- **Calm by design.** Material Design 3, light and dark themes, large touch
  targets, screen reader and keyboard support, and dynamic text scaling.

## Features

- One or more CalDAV accounts, with task list discovery
- Create, edit, delete, complete and uncomplete tasks
- Due dates (date-only or timed) and on-device reminders
- Repeating tasks with a suggested due date for compatibility with Apple
  Reminders. Existing undated repeats stay undated until you schedule them.
  Completing a supported repeat keeps the finished occurrence in Completed
  and moves the active task to its next date, even offline.
- Quick add with natural-language dates, for example `Call Ada tomorrow 9am`
  (English only; parsed entirely on the device)
- Manual sync and a configurable periodic refresh
- Credentials held in the operating system's secure store (Keychain on iOS and
  macOS, Keystore on Android, Credential Manager on Windows)
- Unmodelled `VTODO` properties, alarms and time zones written by other clients
  are kept when you edit a task

Anything that cannot be represented as a `VTODO` is out of scope for version 1:
there is no calendar, notes, contacts, sharing or collaboration, and no
local-only (serverless) mode yet. A CalDAV account is required.

## Getting started

### Download a test build

Alpha builds are published as GitHub prereleases:

1. Open the [Releases](https://github.com/jstride/orlin-tasks/releases) page.
2. Under **Assets**, download the Android APK or the Windows portable ZIP for
   your architecture (x64 or ARM64).

Notes on the alpha builds:

- **Android:** the APK is signed with an alpha key. You will need to allow
  installing from your browser or file manager.
- **Windows:** the ZIPs are unsigned, so Windows SmartScreen may warn you.
  Extract the whole archive and run `orlin_tasks.exe`; do not move the `.exe`
  out of its folder.
- iOS and macOS builds are not distributed yet. You can build them from source
  (below).

### Connect an account

On first run, enter your CalDAV server URL, username and password. Use an
app-specific password if your provider supports one. orlin tasks validates the
account, discovers your task lists and loads your tasks.

orlin tasks follows the CalDAV and iCalendar standards rather than targeting a
single vendor. Compatibility with servers such as Radicale, Baikal and
Nextcloud, and with clients such as Thunderbird and Apple Reminders, is a design
goal and is still being tested. If a server misbehaves, please
[open an issue](https://github.com/jstride/orlin-tasks/issues) with the server
software and version, and remove personal details from any logs.

## Build from source

You will need the [Flutter SDK](https://docs.flutter.dev/get-started/install)
(3.50 or newer; CI pins 3.50.0) with the toolchain for your target platform.

```bash
git clone https://github.com/jstride/orlin-tasks.git
cd orlin-tasks
flutter pub get
flutter analyze
flutter test
flutter run -d <windows|macos|ios|android>
```

Platform-specific setup (Visual Studio Build Tools on Windows, Xcode signing on
macOS), the helper scripts in `dev_scripts/` and optional live CalDAV smoke
tests are covered in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md). The normal test
suite uses local fakes and needs no network or credentials.

Linux is intentionally out of scope. A minimal `web/` directory exists only
because Flutter keeps web metadata with the project; web is not a supported
target.

## Privacy and security

- No telemetry, analytics, advertising or tracking. No outbound requests other
  than to the CalDAV servers you configure. Fonts are bundled, not downloaded.
- Passwords are stored only in the operating system's secure credential store,
  never in the database, preferences or logs.
- Tasks and sync state are cached in a local SQLite database on your device.
  That database is not separately encrypted by the app; it relies on your
  operating system's device and account protections.
- Removing an account removes its local data. It does not delete anything on
  your CalDAV server.

See [PRIVACY.md](PRIVACY.md) (currently a draft) for more detail.

**Reporting a vulnerability:** please use GitHub's
[private vulnerability reporting](https://github.com/jstride/orlin-tasks/security/advisories/new)
and do not post credentials, task data or exploit details in a public issue. See
[SECURITY.md](SECURITY.md).

## Contributing

Bug reports, server compatibility reports and pull requests are welcome. orlin
tasks deliberately keeps version 1 small, so please open an issue to discuss a
larger change or new feature before investing time in it.

- [docs/CONTRIBUTING.md](docs/CONTRIBUTING.md) describes contribution standards.
- [AGENTS.md](AGENTS.md) holds the repository rules (architecture, dependency
  policy, privacy and security requirements). It is written for AI coding
  assistants but applies equally to human contributors.
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains the layers, sync model
  and CalDAV serialization rules.
- [docs/DESIGN.md](docs/DESIGN.md) is the Material 3 design system and branding.
- [TODO.md](TODO.md) tracks the current milestone.

## Documentation

| Document | Contents |
| --- | --- |
| [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) | Local setup, scripts and live smoke tests |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Architecture and CalDAV notes |
| [docs/DESIGN.md](docs/DESIGN.md) | Design system and branding |
| [docs/BUILD.md](docs/BUILD.md) | CI and release build expectations |
| [docs/GIT.md](docs/GIT.md) | Branching, commits and release tags |
| [docs/VERSIONING.md](docs/VERSIONING.md) | Version names, build numbers and tags |
| [docs/WINGET.md](docs/WINGET.md), [docs/WINDOWS-STORE.md](docs/WINDOWS-STORE.md) | Windows distribution plans |
| [docs/CODE-SIGNING-POLICY.md](docs/CODE-SIGNING-POLICY.md) | Windows code signing controls |
| [docs/STORE-RELEASE-CHECKLIST.md](docs/STORE-RELEASE-CHECKLIST.md) | Store release tasks |

## Licence

orlin tasks is open-source software licensed under the
[Mozilla Public License 2.0](LICENSE). Third-party licences are listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Official signed builds may be sold through app stores; recipients retain the MPL
rights to the corresponding source code. The MPL does not grant rights to the
Orlin or Sindorin names, logos or other project branding, so forks must use their
own name and artwork.
