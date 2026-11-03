# Build and Release

This document describes the intended release setup for Orlin Tasks. Version 1
ships as a Flutter app for iOS, Android, Windows and macOS. Windows and macOS
release packaging have different signing and distribution requirements.

## Local Cleanup Script

Use `dev_scripts/windows/clean_validate_run.ps1` or
`dev_scripts/bash/clean_validate_run.sh` for local cleanup, validation and
debug/profile runs only. These scripts run `flutter clean`, `flutter pub get`,
`flutter analyze`, `flutter test` and `flutter run -d <target>`.

They intentionally reject release mode and do not produce production artifacts.
Use the release commands below for release bundles.

Pass `-Upgrade` / `--upgrade` to move the Flutter SDK and dependencies to the
latest release first: the script then runs `flutter upgrade` and
`flutter pub upgrade --major-versions` in place of `flutter pub get`, and
`pubspec.yaml` / `pubspec.lock` change. `pubspec.yaml` declares the minimum
Flutter release the committed lockfile was resolved with, so an older SDK fails
at `flutter pub get` rather than quietly rewriting the lockfile. Review the diff
against the dependency checklist in `AGENTS.md` and commit it deliberately.

The SDK line-ending repair scripts edit the SDK's tracked `.gitattributes`, which
`flutter upgrade` treats as a local change. `--upgrade` therefore checks that the
SDK checkout differs only by those repair edits (CR-at-end-of-line differences and
the one `*.sh text eol=lf` line) and then upgrades with `--force`; anything else
in the SDK checkout stops the script so nothing of yours is erased.

The scripts auto-detect ignored local credential files when present:

- `.env.credentials` prefills the first-run CalDAV form for local debug runs
  only. Empty values are accepted.
- `.env.credentials.testing` enables the optional live CalDAV smoke test when a
  complete live credential set is provided. Empty values are accepted and leave
  the smoke test skipped.

The `-UseDevCredentials` / `--use-dev-credentials` and `-LiveCalDavTests` /
`--live-caldav-tests` switches remain available when you want the script to fail
fast if the corresponding file is missing.

Credential files must use disposable accounts or app-specific passwords and
must never be committed.

## Local Release Gates

Run these checks before producing or promoting a release build:

```powershell
flutter clean
flutter pub get
flutter analyze
flutter test
flutter build windows --release
```

The Windows release output is:

```text
build\windows\x64\runner\Release\
```

Release packaging must include the whole `Release` directory. Do not distribute
only `orlin_tasks.exe`.

Required Windows bundle files:

- `orlin_tasks.exe`
- `flutter_windows.dll`
- `sqlite3.dll`
- `flutter_secure_storage_windows_plugin.dll`
- `data\app.so`
- `data\icudtl.dat`
- `data\flutter_assets\`

The executable icon is embedded from `windows\runner\resources\app_icon.ico` via
`windows\runner\Runner.rc`. The window class loads the same icon through
`IDI_APP_ICON`, so the executable, taskbar and Alt-Tab should use the same icon.

### macOS release gate

Run on macOS with the full Xcode toolchain selected:

```bash
flutter clean
flutter pub get
flutter analyze
flutter test
flutter build macos --release
```

To test Keychain access in a local signed build, open the macOS workspace in
Xcode and select your development team and Apple Development signing identity
for Runner. For a physical iOS device, select your team for Runner in the iOS
workspace. Keep those project edits local. The macOS rehearsal uses ad-hoc
signing, and the iOS release job takes its team from the protected
`APPLE_TEAM_ID` environment variable.

The application bundle is written to:

```text
build/macos/Build/Products/Release/orlin tasks.app
```

Local builds can use the signing configuration selected in Xcode. Public
distribution requires an Apple Developer ID Application certificate, hardened
runtime, notarization and stapling. Keep signing credentials outside the
repository and configure them only in the protected release workflow.

## GitHub Release Environments

Set up GitHub environments with explicit protection rules:

- `daily`: automated, no manual approval, short artifact retention.
- `alpha`: manual promotion, internal testing, prerelease artifacts.
- `beta`: manual approval, release-candidate testing, prerelease artifacts.
- `prod`: protected approval, signed artifacts when signing is configured.

Environment secrets must be limited to release infrastructure such as code
signing certificates. Do not add telemetry keys, analytics keys or cloud-service
credentials.

## Suggested Workflow Channels

Daily builds:

- Trigger from a scheduled workflow and optional manual dispatch.
- Build from the integration branch.
- Use a version suffix based on the date and GitHub run number.
- Upload artifacts to GitHub Actions only.
- Retain artifacts briefly, for example 7 to 14 days.

Alpha builds:

- Trigger manually or from `alpha/*` tags.
- Publish as GitHub prereleases.
- Use for early internal validation of incomplete release candidates.
- Require passing analyze, tests and platform builds.

Beta builds:

- Trigger from `beta/*` tags or a protected manual dispatch.
- Publish as GitHub prereleases with release notes.
- Use for builds that are intended to become production with minimal changes.
- Require the Windows bundle verification listed above.

Production builds:

- Trigger from `vX.Y.Z` tags.
- Require approval through the `prod` GitHub environment.
- Publish a GitHub Release.
- Attach the complete Windows release archive and checksums.
- Submit or update the winget manifest after the GitHub Release is available.

## Windows Packaging

For GitHub Actions, use a Windows runner and a pinned Flutter version. The
workflow should:

1. Check out the repository.
2. Install or cache Flutter.
3. Run `flutter pub get`.
4. Run `flutter analyze`.
5. Run `flutter test`.
6. Run `flutter build windows --release`.
7. Verify the required release bundle files exist.
8. Archive the whole `build\windows\x64\runner\Release\` directory.
9. Generate a checksum for the archive.

When code signing is introduced, keep signing isolated to release workflows and
document the certificate storage and rotation process before enabling production
signing.

### Windows Toast Verification

Windows reminders use native toast notifications. For the most reliable
production behaviour, especially activation, cancellation and notification
history, package Windows releases with a stable package identity such as MSIX or
equivalent installer identity. Portable release folders can still run the app,
but Windows may treat toast activation and notification history less
predictably.

Before promoting a Windows build:

1. Install or run the release build from a clean output directory.
2. Enable task reminders in Settings > Notifications.
3. Create a task with a reminder a few minutes in the future.
4. Confirm a native Windows toast appears at the expected time.
5. Click the toast and confirm Orlin Tasks opens and selects the task.
6. Create another reminder, then complete the task before it fires.
7. Confirm the completed task does not show a stale reminder.
8. Delete a task with a pending reminder and confirm no stale reminder appears.
9. Restart the app and confirm pending reminders are reconciled from the local
   cache.
10. If toast icons or activation behave inconsistently, rebuild with package
    identity and clear Windows notification/icon cache before retesting.

## App Icons And Store Assets

Platform icons are generated, not edited by hand. From a checkout of the
design system next to this repo:

```sh
node ../orlin-design-system/tools/export-icons.mjs .
```

This rewrites the iOS icon set (full-bleed, RGB with no alpha channel, as the
App Store requires), the macOS squircle icons, and the Android adaptive icon and
legacy launcher PNGs from the brand rings. It also refreshes the store listing
set in the design system's `assets/store/`. It needs Microsoft Edge (or `EDGE=`
set to a Chromium path) and no npm packages. The in-app mark and wordmark are
painted from `lib/app/brand/` (no bitmaps); `assets/branding/*.svg` are the
source copies a test checks that geometry against.

## Release Promotion

Promote builds by rebuilding from the tagged source, not by moving artifacts
between channels. A production release should be traceable to:

- A Git tag.
- A GitHub Actions run.
- A release archive checksum.
- The `pubspec.yaml` version.
- Release notes describing user-visible changes.
