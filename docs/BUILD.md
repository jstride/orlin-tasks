# Build and Release

This document describes the intended release setup for orlin tasks. Version 1
ships as a Flutter app for iOS, Android, Windows and macOS. Windows and macOS
release packaging have different signing and distribution requirements.

The manual account, signing and store work is tracked in
`docs/STORE-RELEASE-CHECKLIST.md`. A green build is not evidence that a store
account, signature, notarization or live installation has been verified.

## Automated Workflows

- `.github/workflows/ci.yml` runs analyze and tests for pull requests and `main`.
- `.github/workflows/package.yml` performs short-lived package rehearsals without
  production credentials. It runs on pushes to `main`, weekly and on demand.
  Successful Android, Windows and macOS packages from `main` pushes are also
  published to the rolling `dev` prerelease. Microsoft Store MSIX packaging
  runs in weekly and manual rehearsals.
- `.github/workflows/release.yml` runs on release tags. Alpha tags publish tester
  downloads with a signed Android APK and labelled unsigned Windows ZIPs. Beta
  and production builds use protected signing and distribution jobs.

All workflows pin Flutter 3.50.0 and GitHub Actions by commit SHA. Dependency
resolution must not modify `pubspec.lock`. Pull-request jobs never receive
release credentials.

Flutter does not publish a complete Windows ARM64 SDK archive. The Windows ARM
job therefore installs the official x64 archive under emulation, removes its
Dart architecture stamp and lets Flutter fetch the native ARM64 Dart SDK and
engine before building. Keep the x64 and ARM64 Flutter caches separate.

Android enables core-library desugaring and compiles against API 37 because
scheduled notifications require them. The Android build uses AGP 9.3.1, Gradle
9.5.0 and Kotlin 2.4.20 to match the Flutter 3.50 project template and satisfy
the notification plugin's AGP 9.1.1 minimum. The Windows notification plugin
builds as C++20 and no longer needs the former C++/WinRT warning suppression.

### Developer downloads

Open the public [Developer build](https://github.com/jstride/orlin-tasks/releases/tag/dev)
and choose the Android APK, Windows portable ZIP or macOS app ZIP for your device.
The release notes identify the source commit and link to that build's downloads
and SHA-256 checksums. Each successful publication replaces the previous set of
downloads. The current set remains available after the seven-day Actions
artifacts expire.

The `dev` tag moves with each publication. GitHub must allow updates to this tag
and to the release's assets for the workflow to publish new builds. Keep the
`dev/` tag namespace empty so Git can create the plain `dev` tag.

Android APKs use a disposable signing key. To replace an app signed with a
different key, you may need to uninstall it, which removes its local app data.
Windows executables are unsigned and macOS apps are not notarized. The unsigned
iOS build is available as an Actions artifact for verification.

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
fast if the corresponding file is missing. `-SkipLiveCalDavTests` /
`--skip-live-caldav-tests` leaves the live smoke test out even when
`.env.credentials.testing` exists (it cannot be combined with the switch that
requires it).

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
build\windows\<x64|arm64>\runner\Release\
```

Release packaging must include the whole `Release` directory. Do not distribute
only `orlin_tasks.exe`.

Required Windows bundle files:

- `orlin_tasks.exe`
- `flutter_windows.dll`
- `sqlite3.dll`
- `flutter_secure_storage_windows_plugin.dll`
- `dartjni.dll`
- `flutter_local_notifications_windows.dll`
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

Version 1 produces separate ARM64 and Intel DMGs. The release workflow checks
the Mach-O architecture before naming an artifact. Intel remains supported for
v1 but is a compatibility target with a documented retirement checkpoint.

## GitHub Release Environments

Set up GitHub environments with explicit protection rules:

- `daily`: automated, no manual approval, short artifact retention.
- `alpha`: one approval for Android signing and public test downloads.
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

- Trigger from `alpha/<version>` tags after the signing setup below.
- Publish a signed APK, unsigned Windows x64 and ARM64 portable ZIPs, and
  SHA-256 checksums as a GitHub prerelease for testers.
- Require passing analyze, tests and builds for Windows and Android. Apple,
  Microsoft Store, WinGet and SignPath are handled by the other release paths.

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

### Alpha signing setup

In **Settings → Environments**, configure `alpha` with `jstride` as the required
reviewer and allow that reviewer to approve their own tag push. Add the following
environment secrets using the long-lived Android app-signing keystore for test
downloads. [Android app signing](https://developer.android.com/studio/publish/app-signing)

- `ANDROID_KEYSTORE_BASE64` contains the base64-encoded keystore file.
- `ANDROID_KEY_ALIAS` identifies the key in the keystore.
- `ANDROID_KEY_PASSWORD` and `ANDROID_STORE_PASSWORD` unlock the key and keystore.

Generate and back up the keystore and its password outside the repository. Use
the same key for later APKs so Android can install them as updates. A PKCS#12
keystore created with `keytool` uses the same password for both secrets. Use the
[tagging steps](GIT.md#publish-a-test-build) once these secrets are in place.

## Windows Packaging

GitHub Actions builds x64 on `windows-2025` and ARM64 on `windows-11-arm` with a
pinned Flutter version. Each architecture job:

- The Windows runner target requests C++20 so current C++/WinRT headers use the
  standard `<coroutine>` implementation supported by current MSVC toolchains.
- Flutter currently supplies the Windows SDK archive as x64. On the native
  ARM64 runner the workflow installs the matching ARM64 Dart SDK, invalidates
  the cached x64 Flutter tool snapshot, rebuilds it natively and then precaches
  the ARM64 Windows engine.

1. Check out the repository.
2. Install or cache Flutter.
3. Run `flutter pub get`.
4. Run `flutter analyze`.
5. Run `flutter test`.
6. Run `flutter build windows --release`.
7. Verify the required release bundle files exist.
8. Submit the whole bundle to SignPath and reject missing or invalid signatures.
9. Archive the signed `build\windows\<architecture>\runner\Release\` directory.
10. Generate a checksum for the archive.

SignPath signing is isolated to protected release jobs. The free SignPath
Foundation programme makes SignPath Foundation the certificate publisher. The
Microsoft Store separately re-signs accepted Store MSIX packages. Direct public
Windows artifacts must never be promoted from the unsigned rehearsal workflow.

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
5. Click the toast and confirm orlin tasks opens and selects the task.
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

### Apple local notification verification

Use a debug macOS app or iOS simulator/device build with the existing bundle
identifier. No APNs account, push entitlement, or remote notification mode is
required for local reminders.

1. Launch with task reminders off; confirm no notification prompt appears.
2. Enable Settings > Notifications > Task reminders; wait at least 10 seconds
   before allowing alert and sound access. Confirm no premature timeout occurs. Confirm dependent controls become available.
3. Send a test notification with the app in the foreground, then verify a
   scheduled reminder with the app in the background.
4. Tap a task reminder and confirm the matching task opens; repeat with the
   app closed.
5. Edit, complete, and delete scheduled tasks; confirm obsolete reminders are
   cancelled.
6. Deny notification access in system settings. Enable reminders again and
   confirm the switch stays off with guidance to system settings; repeat to
   ensure denial is not cached as success.
7. Grant access in system settings and retry without restarting the app.
   Confirm test delivery and scheduling recover.

Focus modes and system alert/sound settings can suppress visible delivery even
when authorization is granted. Record device checks separately from automated
tests; method-channel tests cannot establish OS delivery.
