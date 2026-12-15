# Contributing

orlin tasks is a privacy-focused Flutter task manager built around CalDAV and
iCalendar vTODO. Contributions should keep version 1 small, reliable and aligned
with the repository rules in `AGENTS.md`.

## Before You Start

Read these documents:

- `AGENTS.md`
- `docs/ARCHITECTURE.md`
- `docs/DESIGN.md`
- `docs/BUILD.md`
- `docs/DEVELOPMENT.md`
- `TODO.md`

Keep changes focused. Do not add future modules such as calendar, notes,
contacts, collaboration or AI features while version 1 is still stabilising.

## Development Setup

Install Flutter with Windows desktop support when working on the Windows app.
From the repository root:

```powershell
flutter pub get
flutter analyze
flutter test
flutter run -d windows
```

The helper scripts in `dev_scripts/` can run the clean, get, analyze, test and
run workflow for Bash or PowerShell.

## Code Standards

- Keep UI, state, domain logic, repositories, sync services and storage separate.
- Keep CalDAV implementation details out of widgets.
- Prefer simple Dart and Flutter patterns over new abstractions.
- Use Riverpod for state management and dependency injection.
- Preserve cross-platform support for iOS, Android, Windows and macOS.
- Do not introduce telemetry, analytics, advertising SDKs or proprietary cloud
  sync.

## Design Standards

Use the Material 3 design system documented in `docs/DESIGN.md`.

- Reuse app theme tokens from `lib/app/theme/app_theme.dart`.
- Prefer Material controls over custom controls where practical.
- Maintain dark mode, accessibility, keyboard navigation and contrast.
- Add or update widget tests for user-facing flows.

## Dependency Changes

New dependencies require explicit justification. Before adding one, document:

- Why the dependency is needed.
- Whether Flutter or Dart already provides the capability.
- Platform support for iOS, Android, Windows and macOS.
- Maintenance status, licence and security considerations.
- Whether it introduces telemetry, cloud dependency or platform lock-in.

Avoid native dependencies unless they are necessary and isolated behind app
abstractions.

## Testing Expectations

Run:

```powershell
flutter analyze
flutter test
```

Add tests for business logic, data models, repositories, providers, CalDAV sync,
authentication flows, date handling and security-sensitive code. UI changes should
include widget tests when behaviour changes.

## Pull Requests

A pull request should include:

- A concise description of the change.
- Any privacy, security or data portability impact.
- Screenshots for meaningful UI changes.
- Test evidence.
- Documentation updates when behaviour, workflows or architecture change.

## Licence of Contributions

Unless explicitly agreed otherwise before submission, contributions are
provided under the Mozilla Public License 2.0, the same licence that governs
the project. Contributors must have the right to submit their work and must
preserve applicable third-party copyright and licence notices.
