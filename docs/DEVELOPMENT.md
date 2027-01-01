# Development

Local setup, validation and run workflows for orlin tasks. For the project
overview see the [README](../README.md); for release builds and signing see
[BUILD.md](BUILD.md).

Supported platforms are iOS, Android, Windows desktop and macOS desktop. Linux
is intentionally out of scope. A minimal `web/` directory is present only because
Flutter keeps web metadata with the project; web is not a supported target.

The Flutter version is pinned: `pubspec.yaml` requires Flutter 3.50 or newer
and CI uses 3.50.0.

## macOS Development and Release Builds

Install Xcode, select its command-line tools and confirm Flutter detects macOS:

```bash
sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer
flutter doctor
flutter devices
```

The first build also needs an Apple Development signing identity because the
app uses Keychain-backed credential storage. Open `macos/Runner.xcworkspace`,
select the Runner target, enable **Automatically manage signing**, and choose
your team under **Signing & Capabilities**. If Xcode reports no signing
certificate, create an Apple Development certificate from **Xcode → Settings →
Accounts → Manage Certificates**.

For a full local clean, validation and debug run:

```bash
./dev_scripts/bash/clean_validate_run.sh macos
```

To create an optimized local release bundle without launching it:

```bash
flutter clean
flutter pub get
flutter analyze
flutter test
flutter build macos --release
```

The resulting application is
`build/macos/Build/Products/Release/orlin tasks.app`. A build intended for
distribution to other Macs must additionally be Developer ID signed, notarized
and stapled; local release builds are not a substitute for that release process.

## Windows Development Setup

Enable Windows Developer Mode so Flutter can create plugin symlinks during Windows
desktop builds:

```powershell
Start-Process "ms-settings:developers"
```

Turn on **Developer Mode** in the settings window.

Install Flutter for Windows and make sure `flutter` is available in PowerShell:

```powershell
flutter doctor
```

Install Visual Studio Build Tools 2022 with the C++ desktop workload. From an
administrator PowerShell:

```powershell
winget install --id Microsoft.VisualStudio.2022.BuildTools -e --override "--wait --passive --add Microsoft.VisualStudio.Workload.NativeDesktop --includeRecommended"
```

Then open Visual Studio Installer, modify **Build Tools 2022**, and confirm these
Individual components are installed:

- C++ CMake tools for Windows
- Windows 10 SDK
- Windows 11 SDK

Get the correct versions for your architecture:

- C++ ATL for latest v143 build tools (ARM64/ARM64EC)
- C++ ATL for latest v143 build tools (x86 & x64)
- MSVC v143 - VS 2022 C++ ARM64/ARM64EC build tools (Latest)
- MSVC v143 - VS 2022 C++ (x86 & x64) build tools (Latest)

And the Workload:

- Desktop development with C++

From the repository root, resolve packages and run the Windows app:

```powershell
flutter pub get
flutter run -d windows
```

Useful checks:

```powershell
flutter analyze
flutter test
```

### Restart Windows offline

Build and launch once while connected, then disconnect before making offline
edits. Close Orlin and reopen the existing debug build from the repository
root while still offline. For Windows x64, run this in PowerShell.

```powershell
.\build\windows\x64\runner\Debug\orlin_tasks.exe
```

Keep the executable with its DLLs and `data` directory. For ARM64, replace
`x64` with `arm64`. Check the edits before reconnecting. Orlin attempts to
sync configured accounts on startup.

Avoid the clean script during this check. Cleaning removes the build and
cached native assets, including SQLite. Even with `--no-pub`, a rebuild
can need a download. If the executable is missing, keep Orlin closed,
reconnect and run `flutter build windows --debug --no-pub` with the existing
package configuration. Disconnect again before opening the executable.
Never use `-ResetAppData` while changes are queued.

### Optional Local Credential Files

Local credential files are allowed only for development and live smoke tests.
They are gitignored, should use disposable accounts or app-specific passwords,
and must never contain production user credentials.

To prefill the first-run CalDAV form during a local debug run, copy:

```text
.env.credentials.example -> .env.credentials
```

Then fill these keys:

```dotenv
ORLIN_DEV_CALDAV_SERVER_URL=https://caldav.example.com/
ORLIN_DEV_CALDAV_USERNAME=user@example.com
ORLIN_DEV_CALDAV_PASSWORD=app-password
```

The values are passed to Flutter with `--dart-define-from-file` only when the
local script is run with its explicit dev-credential switch in debug mode. The
app reads this prefill only through debug assertions, so profile and release
builds do not access it. The normal setup flow still validates the account
before saving credentials through OS secure storage.

The normal test suite uses local fakes and does not need network credentials. To
run a read-only smoke test against a real CalDAV server, either keep using this
gitignored legacy JSON file:

```text
test/fixtures/caldav_credentials.local.json
```

```json
{
  "serverUrl": "https://caldav.example.com/",
  "username": "user@example.com",
  "password": "app-password",
  "accountId": "live-caldav-test"
}
```

Use a disposable test account or app-specific password. Do not commit this file.
The current live smoke test validates the account, discovers task lists and loads
tasks; it does not create, update or delete server data.

Or copy:

```text
.env.credentials.testing.example -> .env.credentials.testing
```

Then fill:

```dotenv
ORLIN_LIVE_CALDAV_SERVER_URL=https://caldav.example.com/
ORLIN_LIVE_CALDAV_USERNAME=user@example.com
ORLIN_LIVE_CALDAV_PASSWORD=app-password
ORLIN_LIVE_CALDAV_ACCOUNT_ID=live-caldav-test
```

Run just the live smoke test:

```powershell
$env:ORLIN_RUN_LIVE_CALDAV = "true"
flutter test test/infrastructure/caldav/live_caldav_smoke_test.dart
Remove-Item Env:\ORLIN_RUN_LIVE_CALDAV
```

Without `ORLIN_RUN_LIVE_CALDAV=true`, the live smoke test is skipped even when
the local credentials file exists, so normal `flutter test` runs remain local and
repeatable.

If Visual Studio components change or plugin build errors persist, clean and rebuild:

```powershell
flutter clean
flutter pub get
flutter run -d windows
```

### Loopback CalDAV TLS tests

The [TLS tests](../test/infrastructure/caldav/caldav_tls_integration_test.dart)
always simulate a failed handshake to check the error message and confirm
that discovery stops after one attempt. Three optional tests use a temporary
HTTPS listener on IPv4 loopback. They verify that an untrusted certificate
or a certificate for the wrong host stops the request before credentials
reach the server. A matching trusted certificate permits discovery. All
three cases check log redaction.

Set `ORLIN_CALDAV_OPENSSL` to an OpenSSL executable supporting `req -addext`
to enable the three handshakes. Each test generates a fresh key and
certificate in memory. Only the test client trusts that certificate. The
tests bypass proxies, use synthetic credentials and leave the system trust
store unchanged.

From the repository root with OpenSSL on the path, run

```bash
ORLIN_CALDAV_OPENSSL=openssl \
  flutter test --no-pub test/infrastructure/caldav/caldav_tls_integration_test.dart
```

With Git for Windows in its default location, run

```powershell
$env:ORLIN_CALDAV_OPENSSL = 'C:\Program Files\Git\usr\bin\openssl.exe'
try {
    flutter test --no-pub test/infrastructure/caldav/caldav_tls_integration_test.dart
} finally {
    Remove-Item Env:\ORLIN_CALDAV_OPENSSL
}
```

### Disposable Radicale integration test

The [Radicale test](../test/infrastructure/caldav/radicale_integration_test.dart)
starts its own server on IPv4 loopback, with a generated password, two VTODO
lists and temporary storage. It never reads live credentials or accepts a
server URL. The test transport maps one HTTPS origin to the local HTTP
listener. TLS and the app UI are outside this check.

Install Radicale in a separate Python environment. The test is skipped until
`ORLIN_RADICALE_PYTHON` points to that environment's interpreter. From the
repository root on Linux or macOS, run

```bash
python3 -m venv "$HOME/.venvs/orlin-radicale"
"$HOME/.venvs/orlin-radicale/bin/python" -m pip install "Radicale==3.9.4"
ORLIN_RADICALE_PYTHON="$HOME/.venvs/orlin-radicale/bin/python" \
  flutter test --no-pub test/infrastructure/caldav/radicale_integration_test.dart
```

For Windows Flutter with Radicale available to `python3` in the default WSL
distribution, run

```powershell
$env:ORLIN_RADICALE_PYTHON = 'wsl'
try {
    flutter test --no-pub test/infrastructure/caldav/radicale_integration_test.dart
} finally {
    Remove-Item Env:\ORLIN_RADICALE_PYTHON
}
```

The test checks discovery, creation, editing, completion, reopening, moving
and deletion against fresh server reads. It also revokes write access to one
list, reopens SQLite after a refused edit and syncs a change to the other
list. Once access returns, the queued edit waits for an explicit retry. A
second refusal checks that a pending deletion survives while the writable
list clears. The test checks status, duration and redaction in the app log
store. Closing the fixture removes its temporary server data.

### Disposable Baïkal and Nextcloud integration tests

The [PHP server tests](../test/infrastructure/caldav/php_caldav_integration_test.dart)
run the same task lifecycle and restart checks as Radicale. Each uses a fresh
SQLite database, generated credentials and the server's own DAV entry point.
The [fixture](../test/infrastructure/caldav/php_caldav_fixture.py) changes
the access level of a shared calendar in the temporary server database.
The Baïkal fixture requires Digest authentication and returns HTTP 403 for
refused writes. Nextcloud returns HTTP 404 for the same requests while the
task remains readable. The tests use HTTP on IPv4 loopback.
They do not exercise TLS, the UI or multiple calendar homes.

Use Python 3.12 and PHP CLI 8.3 with SQLite, PDO SQLite, XML, cURL, GD,
intl, mbstring and zip. On Windows use these tools inside the default WSL
distribution. Allow about 1 GB of temporary space for Nextcloud. Download
one or both release archives outside the repository and leave them compressed.
The fixture checks each SHA-256 digest before extraction.

* [Baïkal 0.13.1 release ZIP](https://github.com/sabre-io/Baikal/releases/download/0.13.1/baikal-0.13.1.zip)
* [Nextcloud 33.0.12 release tarball](https://download.nextcloud.com/server/releases/nextcloud-33.0.12.tar.bz2)

From the repository root on Linux or macOS, run

```bash
ORLIN_BAIKAL_ARCHIVE="$HOME/Downloads/baikal-0.13.1.zip" \
ORLIN_NEXTCLOUD_ARCHIVE="$HOME/Downloads/nextcloud-33.0.12.tar.bz2" \
  flutter test --no-pub test/infrastructure/caldav/php_caldav_integration_test.dart
```

For Windows Flutter use paths visible to WSL, for example

```powershell
$env:ORLIN_BAIKAL_ARCHIVE = '/tmp/baikal-0.13.1.zip'
$env:ORLIN_NEXTCLOUD_ARCHIVE = '/tmp/nextcloud-33.0.12.tar.bz2'
try {
    flutter test --no-pub test/infrastructure/caldav/php_caldav_integration_test.dart
} finally {
    Remove-Item Env:\ORLIN_BAIKAL_ARCHIVE, Env:\ORLIN_NEXTCLOUD_ARCHIVE
}
```

Each test skips when its archive variable is unset. To use a specific
interpreter, set `ORLIN_CALDAV_PHP` to its absolute path in the environment
that runs the fixture. The tests neither download servers nor read live
account credentials.

## Windows Release Build

Build and validate Windows releases from a Windows Flutter environment:

```powershell
flutter clean
flutter pub get
flutter analyze
flutter test
flutter build windows --release
```

The release bundle is written to:

```text
build\windows\<x64|arm64>\runner\Release\
```

Distribute the whole architecture-specific `Release` directory, not only
`orlin_tasks.exe`. The bundle
must include `orlin_tasks.exe`, `flutter_windows.dll`, `data\`,
`flutter_secure_storage_windows_plugin.dll` and `sqlite3.dll`. The `data` directory
contains the AOT library, ICU data and Flutter assets, including bundled fonts and
branding images.

The Windows executable icon is sourced from
`windows\runner\resources\app_icon.ico`. `windows\runner\Runner.rc` embeds it as
`IDI_APP_ICON`, and `windows\runner\win32_window.cpp` loads that icon for the
window class used by the executable, taskbar and Alt-Tab.

If Windows keeps showing an old icon after rebuilding:

- Close all running copies of orlin.
- Run `flutter clean`, then rebuild the release bundle.
- Unpin and repin any taskbar or Start menu shortcuts.
- Restart Windows Explorer from Task Manager, or sign out and back in.
- If the old icon still appears, clear the Windows icon cache with Disk Cleanup or
  delete the user icon cache after closing Explorer.

If Flutter SDK shell scripts pick up CRLF endings, repair the SDK checkout:

```powershell
.\dev_scripts\windows\repair_flutter_sdk_line_endings.ps1
```

```bash
./dev_scripts/bash/repair_flutter_sdk_line_endings.sh
```

The repair scripts default to a sibling Flutter SDK checkout at `../flutter`. They
set SDK-local Git line-ending config, force `*.sh` to LF in the SDK
`.gitattributes`, and normalize tracked SDK shell launchers/scripts. They do not
clear or rebuild the Flutter SDK cache. Keep Windows and WSL Flutter SDK caches
separate when possible.

## Time zone data

Orlin ships the [full IANA database](https://pub.dev/packages/timezone#database-variants)
with the app. The current lockfile selects `timezone` 0.11.2 (tzdb 2026e).
Updates ship with an app release. There is no runtime download.

1. When time zone rules change, check the [IANA releases](https://www.iana.org/time-zones)
   and the package changelog. Review the dependency and lockfile change
   using the repository checklist. Record the bundled tzdb version here.
2. Check [Windows mappings](../lib/infrastructure/caldav/windows_time_zones.dart)
   against [Unicode CLDR](https://github.com/unicode-org/cldr/blob/main/common/supplemental/windowsZones.xml)
   territory `001`. Keep current IANA spellings and confirm that every target
   resolves. Keep the [version 7 lookup set](../lib/infrastructure/caldav/legacy_time_zones.dart)
   frozen. It identifies clocks the old app could read during cache repair.
3. Check for rule or alias changes that affect cached instants with unchanged
   server ETags. If needed, add a guarded cache migration and tests for
   pending changes. Keep embedded calendar definitions authoritative.
4. Run `flutter analyze`, `flutter test` and the
   [H03–H05 device checks](../TODO/CALDAV-COMPLIANCE.md#batch-6b-time-zones).
   Verify both sides of a seasonal change and an offline restart.

## Development Scripts

Developer scripts live under `dev_scripts/`:

- Bash scripts: `dev_scripts/bash/`
- Windows PowerShell scripts: `dev_scripts/windows/`

Clean, validate and run the app locally:

```powershell
.\dev_scripts\windows\clean_validate_run.ps1
```

```bash
./dev_scripts/bash/clean_validate_run.sh
```

The Bash target menu is displayed on stderr so only the selected device ID is
passed to Flutter. Press Enter to use the displayed default.

Both scripts ask which Flutter target to run and then execute:

- `flutter clean`
- `flutter pub get`
- `flutter analyze`
- `flutter test`
- `flutter run -d <target>`

You can pass the target directly:

```powershell
.\dev_scripts\windows\clean_validate_run.ps1 -Target windows
```

```bash
./dev_scripts/bash/clean_validate_run.sh windows
```

On macOS, use the Bash script to clean, validate and launch the iOS app on an
available simulator or connected device:

```bash
./dev_scripts/bash/clean_validate_run.sh ios
```

Use `--profile` after `ios` for a profile run. To run the macOS desktop app:

```bash
./dev_scripts/bash/clean_validate_run.sh macos
```

The script is a local validation workflow and intentionally does not create
release archives.

Keep the Flutter SDK and dependencies current with `--upgrade` / `-Upgrade`. It
runs `flutter upgrade` and `flutter pub upgrade --major-versions` instead of
`flutter pub get`, so `pubspec.yaml` and `pubspec.lock` change; review the diff
against the dependency checklist in `AGENTS.md` and commit the result. Without
the switch the scripts resolve the committed lockfile. `pubspec.yaml` requires
the Flutter release the lockfile was resolved with, so an older SDK stops at
`flutter pub get` with an SDK-constraint error instead of silently downgrading
the lockfile. If the SDK checkout only carries the line-ending repair edits (see
below), the upgrade discards them with `--force`; any other local change in the
SDK checkout stops the script instead:

```powershell
.\dev_scripts\windows\clean_validate_run.ps1 -Target windows -Upgrade
```

```bash
./dev_scripts/bash/clean_validate_run.sh windows --upgrade
```

You can skip tests when needed:

```powershell
.\dev_scripts\windows\clean_validate_run.ps1 -Target windows -SkipTests
```

```bash
./dev_scripts/bash/clean_validate_run.sh windows --skip-tests
```

For Windows targets, the scripts stop the running `orlin_tasks` app process by
default before cleaning. To also stop leftover `dart` and `flutter` dev
processes, opt in explicitly:

```powershell
.\dev_scripts\windows\clean_validate_run.ps1 -Target windows -StopDevProcesses
```

```bash
./dev_scripts/bash/clean_validate_run.sh windows --stop-dev-processes
```

If `.env.credentials` is present, the scripts automatically pass it to local
debug runs to prefill the first-run account form. Empty values are allowed. You
can also pass the explicit switch to require the file and fail fast if it is
missing:

```powershell
.\dev_scripts\windows\clean_validate_run.ps1 -Target windows -UseDevCredentials
```

```bash
./dev_scripts/bash/clean_validate_run.sh windows --use-dev-credentials
```

If `.env.credentials.testing` is present, the scripts automatically expose it to
the optional live CalDAV smoke test and set `ORLIN_RUN_LIVE_CALDAV=true`. Empty
values are allowed; the live smoke test remains skipped when no complete live
credential set is provided. You can also pass the explicit switch to require the
file and fail fast if it is missing:

```powershell
.\dev_scripts\windows\clean_validate_run.ps1 -Target windows -LiveCalDavTests
```

```bash
./dev_scripts/bash/clean_validate_run.sh windows --live-caldav-tests
```

To leave the live smoke test out even though `.env.credentials.testing` exists,
pass the opt-out switch. It also overrides `ORLIN_RUN_LIVE_CALDAV` if you had
already set it, and it cannot be combined with the switch above:

```powershell
.\dev_scripts\windows\clean_validate_run.ps1 -Target windows -SkipLiveCalDavTests
```

```bash
./dev_scripts/bash/clean_validate_run.sh windows --skip-live-caldav-tests
```

The Windows script sets the live-test variables only for the test run and then
restores them, so they do not stay set in your terminal afterwards.

These local scripts reject release mode. Use the Windows Release Build commands
above for release bundles and production promotion.

The local scripts also clear inherited MSBuild environment variables such as
`Configuration` and `Platform` before running Flutter. Those variables can make
CMake's Windows probe try an invalid Debug/ARM64 project configuration even
when Flutter is being launched in another local run mode.

Windows builds also require Visual Studio 2022 Build Tools with ATL headers
because the secure storage and local notification plugins compile native C++.
Install:

- Desktop development with C++
- C++ ATL for latest v143 build tools
- C++ ATL for latest v143 build tools (ARM64/ARM64EC)

You can also reset app data before rebuilding. This removes the local SQLite
cache, encrypted Windows credential file and other app-support files for the
selected target before running the normal clean/validate/run workflow:

```powershell
.\dev_scripts\windows\clean_validate_run.ps1 -Target windows -ResetAppData
```

```bash
./dev_scripts/bash/clean_validate_run.sh windows --reset-app-data
```

On Windows, the current Flutter support directory is under
`%APPDATA%\com.sindorin.orlin.tasks\orlin tasks`.
