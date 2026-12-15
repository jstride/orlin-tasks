# AGENTS.md

## Project Overview

This project is a cross-platform productivity application built with Flutter.

The current project is a task management application built around the CalDAV standard and the iCalendar vTODO specification.

Primary target platforms:

* iOS
* Android
* Windows desktop
* macOS desktop

This repository currently only covers the task management application.

Future applications or modules may eventually include:

* Calendar (based on CalDAV and iCalendar events)
* Notes
* Contacts (based on CardDAV)
* Additional sync and interoperability services

These future modules are not currently in scope and should not influence implementation decisions for version 1.

The long-term goal is to build a privacy-focused productivity ecosystem based on open standards.

The immediate goal is to build a simple, reliable task management application with CalDAV support.

Version 1 features should be constrained by what can be represented and synchronized using CalDAV and the iCalendar vTODO specification.

Do not optimise for future features until the first product is stable.

---

## Core Philosophy

This project prioritises long-term maintainability over rapid feature delivery.

Core principles:

* User data belongs to the user.
* Open standards should always be preferred over proprietary APIs.
* Privacy is a product feature.
* Security is mandatory.
* Interoperability is more important than vendor lock-in.
* Sync should use open protocols whenever possible.
* The application should remain resilient even when offline.
* The architecture must allow future local-only storage.
* Avoid unnecessary complexity.
* Build the smallest useful product first.

If uncertain, choose the simpler and more maintainable solution.

---

## Open Standards First

This project strongly prefers interoperable open standards.

Preferred protocols and formats:

* CalDAV
* CardDAV
* WebDAV
* IMAP
* SMTP
* iCalendar (.ics)
* vCard (.vcf)
* Markdown
* SQLite
* JSON
* CSV
* Local filesystem storage

Avoid proprietary APIs unless explicitly approved.

Do not introduce dependencies on:

* Firebase
* Google proprietary cloud services
* Apple CloudKit
* Microsoft Graph
* Closed source sync providers
* Proprietary task APIs
* Proprietary calendar APIs

Optional integrations are allowed only if they do not compromise the architecture.

---

## Storage and Sync Model

Version 1 uses CalDAV as the primary storage and synchronization mechanism.

Version 1 requirements:

* One or more CalDAV accounts
* At least one CalDAV account is required
* Local database exists for caching and offline resilience

Architecture must allow future support for:

* Local-only account mode
* Import/export
* Additional sync protocols

Version 1 architecture must not assume CalDAV is the only long-term storage option.

Future local-only mode must be possible without significant architecture redesign.

For version 1:

The configured CalDAV accounts are the primary sources of truth.

Local storage acts as:

* Offline cache
* Sync queue
* Temporary source when offline
* Recovery layer

The local database must be designed so future local-only mode can become a primary source of truth.

---

## CalDAV Version 1 Requirements

Version 1 must support CalDAV task synchronization.

Requirements:

* Support one or more CalDAV accounts
* Securely store credentials
* Support manual server URL entry
* Support service discovery where practical
* Support account authentication
* Support task list discovery
* Support creating tasks
* Support editing tasks
* Support deleting tasks
* Support complete and uncomplete task state
* Support due dates
* Preserve server object identifiers
* Preserve sync metadata
* Detect remote changes
* Avoid duplicate task creation
* Handle sync failures gracefully
* Handle authentication failures gracefully
* Support offline edits where practical
* Queue changes while offline
* Retry synchronization safely

CalDAV implementation must be isolated from UI code.

UI code must never directly communicate with CalDAV services.

---

## Privacy Requirements

Privacy is a core product feature.

Default behaviour:

* No telemetry
* No analytics
* No advertising SDKs
* No tracking SDKs
* No unnecessary outbound network requests
* No crash reporting services unless explicitly approved
* No cloud storage outside user-configured sync accounts

User data must never be transmitted to third-party services without explicit user intent.

No user behavioural tracking should exist anywhere in the application.

---

## Security Requirements

Security must follow best practices.

Requirements:

* Encrypt sensitive user data at rest
* Never store passwords in plain text
* Never store tokens in plain text
* Never store credentials in SharedPreferences
* Use operating system secure credential storage
* Use secure encryption for local cached data where practical
* Avoid storing secrets in logs
* Avoid exposing credentials in debug output
* Avoid insecure default configurations
* Validate imported data
* Sanitize external data inputs

Secure credential storage requirements:

* iOS -> Keychain
* Android -> Keystore
* Windows -> Credential Manager or equivalent
* macOS -> Keychain

All security-sensitive decisions should be documented.

Avoid introducing packages with known security vulnerabilities.

---

## Data Portability

Users must own their data.

Users should always be able to export data using open formats.

Preferred export formats:

* JSON
* CSV
* Markdown
* SQLite backup
* iCalendar (.ics)

Avoid proprietary internal data formats.

Never intentionally trap user data.

Imported and exported data should preserve structure where practical.

---

## Cross Platform Dependency Policy

All dependencies must be evaluated carefully.

All packages must support:

* iOS
* Android
* Windows desktop
* macOS desktop

Before adding any dependency verify:

* Platform support
* Maintenance status
* Open issues
* Recent release history
* Security concerns
* Licence compatibility
* Package popularity
* Whether pure Dart alternatives exist
* Whether transitive dependencies create platform lock-in

Prefer pure Dart packages whenever practical.

Avoid native wrappers unless necessary.

Packages with limited platform support must not be added unless:

* Platform limitations are documented
* Package is isolated behind an abstraction
* A replacement strategy exists
* Architecture decision is documented

Never assume a Flutter package supports all platforms.

Cross-platform compatibility is mandatory.

---

## Technology Choices

Framework:

* Flutter

Language:

* Dart

Design system:

* Material Design 3
* Calm, minimal, low-stimulation interaction

State management:

* Riverpod

Architecture:

* Feature-based architecture
* Repository pattern
* Service layer separation
* Clear separation of UI, state, domain logic and storage

Navigation:

* GoRouter unless unnecessary for current scope

Storage:

* SQLite local cache

Serialization:

* Explicit typed serialization

Testing:

* Flutter test framework

Linting:

* Flutter recommended lint rules with strict typing

Networking:

* Use lightweight networking libraries when needed

---

## Riverpod Rules

Use Riverpod as the default state management and dependency injection system.

Rules:

* Keep providers simple
* Business logic should live outside widgets
* Providers should be testable
* Avoid global mutable state
* Avoid unnecessary provider complexity
* Repositories manage data access
* Widgets should observe state, not implement business logic

Do not introduce:

* BLoC
* GetX
* Redux
* Alternative state management frameworks

Do not change architecture patterns casually.

---

## Design System

Use Material Design 3 and review docs/DESIGN.md for the details of the design system.

---

## Accessibility

Accessibility is mandatory.

Support:

* Screen readers
* Semantic labels
* Keyboard navigation
* Dynamic font scaling
* High contrast support
* Sufficient colour contrast
* Large touch targets
* Clear focus indicators

Avoid custom UI controls when native accessible controls already exist.

Accessibility should not be deferred.

---

## Performance Requirements

Applications must perform well on modest hardware.

Rules:

* Avoid unnecessary widget rebuilds
* Keep widgets small
* Avoid heavy dependencies
* Keep background work deliberate, bounded and user-configurable
* Keep startup time fast
* Avoid loading unnecessary data into memory
* Use lazy loading where appropriate
* Database access should be efficient

Optimise for responsiveness.

Avoid unnecessary complexity.

---

## Coding Standards

General rules:

* Prefer simple code over clever code
* Prefer composition over inheritance
* Use descriptive names
* Keep files reasonably small
* Avoid unnecessary abstraction
* Avoid hidden side effects
* Prefer immutable models
* Avoid dynamic typing unless unavoidable
* Keep business logic outside UI widgets
* Avoid deep widget nesting

Do not implement future features prematurely.

Only build what is required for the current milestone.

---

## Architecture Boundaries

Maintain clear boundaries between:

* UI
* State management
* Domain logic
* Repositories
* Sync services
* Storage layer
* Platform integrations

Widgets must not:

* Access databases directly
* Call CalDAV services directly
* Perform network requests directly
* Store credentials
* Implement complex business logic

Repositories abstract storage.

Services abstract sync protocols.

Sync logic must be isolated from UI.

Storage implementation must be replaceable.

---

## Dependency Approval Checklist

Before adding any dependency answer:

1. Why is this dependency required?
2. Does Flutter already provide this capability?
3. Does it support iOS, Android, Windows and macOS?
4. Is it actively maintained?
5. What licence does it use?
6. Does it introduce tracking or telemetry?
7. Does it create cloud dependency?
8. Is a pure Dart alternative available?
9. Can it be isolated behind an interface?
10. What happens if the package is abandoned?

If these questions cannot be answered, do not add the dependency.

---

## Prohibited Defaults

Do not add the following without explicit approval:

* Firebase
* Google Analytics
* Crashlytics
* Ads SDKs
* Tracking SDKs
* Mandatory cloud sync
* Mandatory user accounts
* Closed source sync providers
* Proprietary storage backends
* Platform-specific dependencies without fallback
* Large unnecessary UI frameworks
* AI integrations
* Social features
* Collaboration features
* Team productivity features
* Payment systems

Keep the application simple.

---

## Current Version Scope

Version 1 goals:

* CalDAV account setup
* Multiple CalDAV accounts
* Secure credential storage
* Authenticate with CalDAV server
* Discover task lists
* Load tasks from server
* Create task
* Edit task
* Delete task
* Complete and uncomplete task
* Due dates, reminders and basic vTODO RRULE preservation
* Local cache for offline support
* Sync state management
* Reliable synchronization
* Manual sync and periodic refresh
* On-device notifications for task reminders
* Clean UI
* Light, dark and system theme support
* Works on iOS, Android, Windows and macOS

---

## Explicitly Out of Scope

Do not work on these until version 1 is stable:

* Local-only account mode
* Calendar module
* Notes module
* Contacts module
* Team collaboration
* Sharing
* AI features
* Payments
* Server-side push notifications
* Background sync beyond the bounded v1 periodic refresh

Do not build future features early.

---

## Error Handling Rules

Errors must be handled deliberately.

Requirements:

* Show user-friendly errors
* Avoid application crashes
* Avoid silent failure
* Log enough detail for debugging
* Never log sensitive user data
* Handle malformed remote data gracefully
* Handle authentication failures clearly
* Handle sync conflicts safely

Failure should never corrupt user data.

---

## Testing Requirements

Add tests for:

* Data models
* Repository logic
* State providers
* CalDAV sync logic
* Authentication flows
* Import/export logic
* Date handling
* Security-sensitive code

Do not skip tests for business logic.

Critical logic must be testable.

---

## Development Scripts

Repository development scripts live under:

* `dev_scripts/bash/`
* `dev_scripts/windows/`

Keep Bash and Windows scripts functionally equivalent when adding or changing
developer workflows.

The local clean, validate and run workflow is:

* `flutter clean`
* `flutter pub get`
* `flutter analyze`
* `flutter test`
* `flutter run -d <target>`

The scripts' optional `--upgrade` / `-Upgrade` switch replaces `flutter pub get`
with `flutter upgrade` and `flutter pub upgrade --major-versions`. It is opt-in:
the default workflow must keep resolving the committed `pubspec.lock`, and any
resulting `pubspec.yaml` / `pubspec.lock` change goes through the dependency
approval checklist below.

This local workflow must stay limited to debug/profile validation on the local
machine. Production or release builds belong in the documented release workflow,
not in the local cleanup script.

The Flutter SDK line-ending repair workflow is:

* Set SDK-local `core.autocrlf=false`
* Set SDK-local `core.eol=lf`
* Set SDK-local `core.safecrlf=warn`
* Ensure SDK `.gitattributes` treats `*.sh` as `text eol=lf`
* Normalize tracked SDK shell launchers and scripts to LF

Update `docs/DEVELOPMENT.md` when adding, renaming or changing developer scripts.

---

## Documentation Requirements

Maintain:

* README.md -> public project overview and landing page for the GitHub repository
* AGENTS.md -> AI assistant instructions
* docs/ARCHITECTURE.md -> architecture decisions
* docs/BUILD.md -> local and release build expectations
* docs/DEVELOPMENT.md -> local setup, developer scripts and live smoke tests
* docs/CONTRIBUTING.md -> contribution standards
* docs/DESIGN.md -> Material 3 design system and product branding
* docs/GIT.md -> branch, commit and release tag workflow
* docs/VERSIONING.md -> version names, build numbers and release tags
* docs/WINGET.md -> Windows package publication requirements
* TODO.md -> high-level current milestone workboard
* TODO/ -> focused work-item checklists and archived completed work items

Fonts are bundled as app assets (`assets/fonts/`, registered in `pubspec.yaml`).
There is no `google_fonts` dependency and nothing may fetch a font at runtime, so
startup makes no outbound font requests.

Architecture changes must update documentation.

Documentation should evolve with the project.

---

## AI Assistant Instructions

When assisting with this repository:

Read this file before making changes.

Always prioritise:

* Cross-platform compatibility
* Open standards
* Privacy
* Security
* Maintainability
* Simplicity

Rules:

* Make small focused changes
* Explain tradeoffs before major changes
* Do not introduce dependencies casually
* Do not introduce proprietary APIs
* Do not introduce cloud services
* Do not add telemetry
* Do not add analytics
* Do not add platform-specific code unless necessary
* Preserve cross-platform compatibility
* Preserve privacy requirements
* Preserve security requirements
* Preserve architecture consistency

Do not optimise for speed of development over long-term maintainability.

If uncertain:

Choose the simpler, safer and more maintainable option.
