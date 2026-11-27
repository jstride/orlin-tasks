#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/../.." && pwd)"

cd "${REPO_ROOT}"

skip_tests=false
upgrade=false
reset_app_data=false
target_arg=""
run_mode="debug"
windows_target_platform=""
software_rendering=false
stop_dev_processes=false
use_dev_credentials=false
live_caldav_tests=false
skip_live_caldav_tests=false

for arg in "$@"; do
  case "${arg}" in
    --skip-tests)
      skip_tests=true
      ;;
    --upgrade)
      upgrade=true
      ;;
    --reset-app-data)
      reset_app_data=true
      ;;
    --software-rendering)
      software_rendering=true
      ;;
    --stop-dev-processes)
      stop_dev_processes=true
      ;;
    --use-dev-credentials)
      use_dev_credentials=true
      ;;
    --skip-live-caldav-tests)
      skip_live_caldav_tests=true
      ;;
    --live-caldav-tests)
      live_caldav_tests=true
      ;;
    --windows-target-platform=windows-arm64 | --windows-target-platform=windows-x64)
      windows_target_platform="${arg#*=}"
      ;;
    --debug)
      run_mode="debug"
      ;;
    --profile)
      run_mode="profile"
      ;;
    --release)
      run_mode="release"
      ;;
    windows | android | ios | macos)
      if [[ -n "${target_arg}" ]]; then
        printf 'Target already set: %s\n' "${target_arg}" >&2
        exit 2
      fi
      target_arg="${arg}"
      ;;
    *)
      printf 'Unknown argument: %s\n' "${arg}" >&2
      exit 2
      ;;
  esac
done

if [[ "${run_mode}" == "release" ]]; then
  printf 'This local cleanup script only supports debug/profile runs. Use documented release commands for release builds.\n' >&2
  exit 2
fi

if [[ "${use_dev_credentials}" == "true" && "${run_mode}" != "debug" ]]; then
  printf 'Local dev credential prefill is debug-only and cannot be used with --%s.\n' "${run_mode}" >&2
  exit 2
fi

if [[ "${live_caldav_tests}" == "true" && "${skip_live_caldav_tests}" == "true" ]]; then
  printf -- '--live-caldav-tests and --skip-live-caldav-tests cannot be used together.\n' >&2
  exit 2
fi

if [[ -n "${windows_target_platform}" ]]; then
  printf 'The --windows-target-platform option is not supported by this Flutter SDK for Windows builds.\n' >&2
  exit 2
fi

select_platform() {
  local platform="${1:-}"
  local default_platform="windows"

  if [[ "$(uname -s)" == "Darwin" ]]; then
    default_platform="macos"
  fi

  if [[ -n "${platform}" ]]; then
    printf '%s\n' "${platform}"
    return
  fi

  # Keep the menu out of stdout, which the caller captures as the device ID.
  cat >&2 <<'PROMPT'
Choose a Flutter target:
  1) windows
  2) android
  3) ios
  4) macos
PROMPT

  read -r -p "Target [${default_platform}]: " choice
  if [[ -z "${choice}" ]]; then
    printf '%s\n' "${default_platform}"
    return
  fi

  case "${choice}" in
    1 | windows) printf '%s\n' "windows" ;;
    2 | android) printf '%s\n' "android" ;;
    3 | ios) printf '%s\n' "ios" ;;
    4 | macos) printf '%s\n' "macos" ;;
    *)
      printf 'Unknown target: %s\n' "${choice}" >&2
      exit 2
      ;;
  esac
}

target="$(select_platform "${target_arg}")"

resolve_ios_device() {
  if [[ "$(uname -s)" != "Darwin" ]]; then
    printf 'iOS builds require macOS with the full Xcode toolchain installed.\n' >&2
    exit 2
  fi

  if ! xcrun --find simctl >/dev/null 2>&1; then
    cat >&2 <<'ERROR'
The iOS Simulator tools were not found. Install the full Xcode application,
select it with `sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer`,
open Xcode once to finish setup, and install an iOS Simulator runtime from
Xcode > Settings > Components.
ERROR
    exit 2
  fi

  local device_id
  device_id="$(
    flutter devices --machine 2>/dev/null |
      awk -F '"' '/"id":/ { id = $4 } /"targetPlatform": "ios"/ { print id; exit }'
  )"
  if [[ -n "${device_id}" ]]; then
    printf '%s\n' "${device_id}"
    return
  fi

  device_id="$(
    xcrun simctl list devices booted 2>/dev/null |
      sed -nE 's/.*\(([0-9A-Fa-f-]{36})\) \(Booted\).*/\1/p' |
      head -n 1
  )"

  if [[ -z "${device_id}" ]]; then
    cat >&2 <<'ERROR'
No booted iOS Simulator was found. Start an iPhone simulator from Xcode or
Simulator, then rerun this script. Alternatively, connect and trust a physical
iOS device and confirm that it appears in `flutter devices`.
ERROR
    exit 2
  fi

  printf '%s\n' "${device_id}"
}

flutter_target="${target}"
if [[ "${target}" == "ios" ]]; then
  flutter_target="$(resolve_ios_device)"
fi

run_flutter() {
  env -u Configuration -u Platform -u PlatformTarget flutter "$@"
}

# The git checkout that provides the `flutter` command, or nothing when Flutter
# is not a git checkout (a package-manager install, for example).
flutter_sdk_root() {
  local flutter_bin
  flutter_bin="$(command -v flutter)" || return 1
  flutter_bin="$(realpath "${flutter_bin}" 2>/dev/null || printf '%s' "${flutter_bin}")"
  local root
  root="$(dirname -- "$(dirname -- "${flutter_bin}")")"
  [[ -d "${root}/.git" ]] && printf '%s\n' "${root}"
}

# True when every local change in the SDK checkout is something the line-ending
# repair script produces: CR-only differences, or the single `*.sh text` ->
# `*.sh text eol=lf` edit to .gitattributes. Git on Windows also flags some
# byte-identical files as modified; those pass because they have no diff.
sdk_only_has_line_ending_repairs() {
  local sdk="$1" line status path changed
  while IFS= read -r line; do
    status="${line:0:2}"
    path="${line:3}"
    [[ "${status}" == " M" ]] || return 1
    if git -C "${sdk}" diff --ignore-cr-at-eol --quiet -- "${path}"; then
      continue
    fi
    [[ "${path}" == ".gitattributes" ]] || return 1
    changed="$(
      git -C "${sdk}" diff --ignore-cr-at-eol -U0 -- .gitattributes |
        grep -E '^[+-][^+-]' | sed -E 's/[[:space:]]+/ /g'
    )"
    [[ "${changed}" == $'-*.sh text\n+*.sh text eol=lf' ]] || return 1
  done < <(git -C "${sdk}" status --porcelain)
}

credential_define_args() {
  local path="${REPO_ROOT}/.env.credentials"

  if [[ ! -f "${path}" ]]; then
    if [[ "${use_dev_credentials}" == "true" ]]; then
      printf 'Missing .env.credentials. Copy .env.credentials.example and fill it locally, or remove --use-dev-credentials.\n' >&2
      exit 2
    fi
    return
  fi

  if [[ "${run_mode}" != "debug" ]]; then
    if [[ "${use_dev_credentials}" == "true" ]]; then
      printf 'Local dev credential prefill is debug-only and cannot be used with --%s.\n' "${run_mode}" >&2
      exit 2
    fi
    return
  fi

  printf 'Using .env.credentials for local debug prefill.\n' >&2
  printf '%s\n' "--dart-define-from-file=${path}"
  printf '%s\n' "--dart-define=ORLIN_LOCAL_DEV_PREFILL=true"
}

# Default: the live tests run when .env.credentials.testing exists.
# --skip-live-caldav-tests turns them off, even if the file exists or the
# variables were already set. --live-caldav-tests fails fast if the file is
# missing. The variables are exported only inside this script's process.
load_live_caldav_test_credentials() {
  local path="${REPO_ROOT}/.env.credentials.testing"

  if [[ "${skip_live_caldav_tests}" == "true" ]]; then
    printf 'Skipping live CalDAV smoke tests (--skip-live-caldav-tests).\n'
    unset ORLIN_RUN_LIVE_CALDAV ORLIN_LIVE_CALDAV_CREDENTIALS_FILE
    return
  fi

  if [[ ! -f "${path}" ]]; then
    if [[ "${live_caldav_tests}" == "true" ]]; then
      printf 'Missing .env.credentials.testing. Copy .env.credentials.testing.example and fill it locally, or remove --live-caldav-tests.\n' >&2
      exit 2
    fi
    return
  fi

  printf 'Using .env.credentials.testing for optional live CalDAV smoke tests (pass --skip-live-caldav-tests to leave them out).\n'
  export ORLIN_RUN_LIVE_CALDAV=true
  export ORLIN_LIVE_CALDAV_CREDENTIALS_FILE="${path}"
}

stop_windows_dev_processes() {
  if command -v powershell.exe >/dev/null 2>&1; then
    if [[ "${stop_dev_processes}" == "true" ]]; then
      powershell.exe -NoProfile -ExecutionPolicy Bypass -Command '
$ErrorActionPreference = "Stop"
Write-Host "Stopping running Windows app and Flutter dev processes..."
Get-Process -Name "orlin_tasks" -ErrorAction SilentlyContinue | Stop-Process -Force
Get-Process -Name "dart" -ErrorAction SilentlyContinue | Stop-Process -Force
Get-Process -Name "flutter" -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 2
'
    else
      powershell.exe -NoProfile -ExecutionPolicy Bypass -Command '
$ErrorActionPreference = "Stop"
Write-Host "Stopping running Windows app process..."
Get-Process -Name "orlin_tasks" -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 2
'
    fi
    return
  fi

  pkill -f "orlin_tasks" 2>/dev/null || true
  if [[ "${stop_dev_processes}" == "true" ]]; then
    pkill -f "dart" 2>/dev/null || true
    pkill -f "flutter" 2>/dev/null || true
  fi
  sleep 2
}

check_windows_atl_headers() {
  if ! command -v powershell.exe >/dev/null 2>&1; then
    return
  fi

  powershell.exe -NoProfile -ExecutionPolicy Bypass -Command '
$ErrorActionPreference = "Stop"
$visualStudioRoot = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\2022"
if (-not (Test-Path -LiteralPath $visualStudioRoot)) {
  throw "Visual Studio 2022 Build Tools were not found. Install the Desktop development with C++ workload before building the Windows app."
}

$atlHeader = Get-ChildItem -LiteralPath $visualStudioRoot -Filter "atlbase.h" -Recurse -ErrorAction SilentlyContinue |
  Where-Object { $_.FullName -like "*\VC\Tools\MSVC\*\atlmfc\include\atlbase.h" } |
  Select-Object -First 1
$atlStringHeader = Get-ChildItem -LiteralPath $visualStudioRoot -Filter "atlstr.h" -Recurse -ErrorAction SilentlyContinue |
  Where-Object { $_.FullName -like "*\VC\Tools\MSVC\*\atlmfc\include\atlstr.h" } |
  Select-Object -First 1

if ($null -eq $atlHeader -or $null -eq $atlStringHeader) {
  throw @"
Missing Visual Studio ATL headers required by Windows Flutter plugins.

Install these Visual Studio 2022 Build Tools components:
- Desktop development with C++
- C++ ATL for latest v143 build tools
- C++ ATL for latest v143 build tools (ARM64/ARM64EC)

Then rerun this script.
"@
}
'
}

reset_windows_app_data() {
  if command -v powershell.exe >/dev/null 2>&1; then
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command '
$ErrorActionPreference = "Stop"
$relativePaths = @(
  "com.sindorin\orlin.tasks",
  "com.sindorin.orlin.tasks\orlin tasks",
  "com.sindorin.orlin.tasks\orlin_tasks",
  "com.sindorin.orlin-tasks\orlin_tasks",
  "com.sindorin.orlin_tasks\orlin_tasks",
  "com.sindorin\orlin_tasks",
  "com.example\orlin_tasks",
  "orlin_tasks"
)
Get-Process -Name "orlin_tasks" -ErrorAction SilentlyContinue | Stop-Process -Force
$roots = @($env:APPDATA, $env:LOCALAPPDATA) |
  Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
  Select-Object -Unique
foreach ($root in $roots) {
  foreach ($relativePath in $relativePaths) {
    $path = Join-Path $root $relativePath
    if (Test-Path -LiteralPath $path) {
      Write-Host "Removing $path"
      Remove-Item -LiteralPath $path -Recurse -Force
    }
  }
}
'
    return
  fi

  local roots=()
  [[ -n "${APPDATA:-}" ]] && roots+=("${APPDATA}")
  [[ -n "${LOCALAPPDATA:-}" ]] && roots+=("${LOCALAPPDATA}")

  if [[ "${#roots[@]}" -eq 0 ]]; then
    printf 'No Windows app-data root was available to clean.\n'
    return
  fi

  local relative_paths=(
    "com.sindorin/orlin.tasks"
    "com.sindorin.orlin.tasks/orlin tasks"
    "com.sindorin.orlin.tasks/orlin_tasks"
    "com.sindorin.orlin-tasks/orlin_tasks"
    "com.sindorin.orlin_tasks/orlin_tasks"
    "com.sindorin/orlin_tasks"
    "com.example/orlin_tasks"
    "orlin_tasks"
  )

  stop_windows_dev_processes

  local root relative_path path
  for root in "${roots[@]}"; do
    for relative_path in "${relative_paths[@]}"; do
      path="${root}/${relative_path}"
      if [[ -d "${path}" ]]; then
        printf 'Removing %s\n' "${path}"
        rm -rf -- "${path}"
      fi
    done
  done
}

reset_android_app_data() {
  if ! command -v adb >/dev/null 2>&1; then
    printf 'adb was not found; Android app data was not reset.\n' >&2
    return
  fi

  local package
  for package in "com.sindorin.orlin.tasks" "com.sindorin.orlin_tasks" "com.example.orlin_tasks"; do
    printf 'Clearing Android package data for %s if installed...\n' "${package}"
    adb shell pm clear "${package}" >/dev/null || true
  done
}

reset_ios_app_data() {
  if ! command -v xcrun >/dev/null 2>&1; then
    printf 'xcrun was not found; iOS app data was not reset.\n' >&2
    return
  fi

  local bundle_id
  for bundle_id in "com.sindorin.orlin.tasks" "com.sindorin.orlin-tasks" "com.example.orlinTasks"; do
    printf 'Uninstalling iOS simulator app %s if installed...\n' "${bundle_id}"
    xcrun simctl uninstall booted "${bundle_id}" >/dev/null 2>&1 || true
  done
}

reset_macos_app_data() {
  printf 'macOS app-data reset is not automated; remove app data and Keychain credentials manually if required.\n' >&2
}

if [[ "${reset_app_data}" == "true" ]]; then
  case "${target}" in
    windows) reset_windows_app_data ;;
    android) reset_android_app_data ;;
    ios) reset_ios_app_data ;;
    macos) reset_macos_app_data ;;
  esac
fi

printf 'Cleaning Flutter build artifacts...\n'
if [[ "${target}" == "windows" ]]; then
  stop_windows_dev_processes
fi
run_flutter clean

if [[ "${target}" == "windows" && -d "build/windows" ]]; then
  printf 'Removing stale Windows CMake build state...\n'
  rm -rf -- "build/windows"
fi

if [[ "${target}" == "windows" ]]; then
  check_windows_atl_headers
fi

if [[ "${upgrade}" == "true" ]]; then
  printf 'Upgrading the Flutter SDK to the latest release on its channel...\n'
  upgrade_args=()
  sdk_root="$(flutter_sdk_root || true)"
  if [[ -n "${sdk_root}" && -n "$(git -C "${sdk_root}" status --porcelain)" ]]; then
    if sdk_only_has_line_ending_repairs "${sdk_root}"; then
      printf 'The Flutter SDK checkout only carries line-ending repair edits; discarding them so it can upgrade.\n'
      upgrade_args+=(--force)
    else
      cat >&2 <<'ERROR'
The Flutter SDK checkout has local changes beyond the line-ending repair edits,
so flutter upgrade would erase them. Commit or stash them in the SDK checkout and
rerun.
ERROR
      git -C "${sdk_root}" status --short >&2
      exit 1
    fi
  fi
  if ! run_flutter upgrade ${upgrade_args[@]+"${upgrade_args[@]}"}; then
    printf 'flutter upgrade failed; see the output above.\n' >&2
    exit 1
  fi

  printf 'Upgrading dependencies to the latest versions (pubspec.yaml and pubspec.lock change)...\n'
  run_flutter pub upgrade --major-versions
  printf 'Review the pubspec.yaml and pubspec.lock changes against the dependency checklist in AGENTS.md before committing.\n'
else
  printf 'Resolving dependencies...\n'
  if ! run_flutter pub get; then
    cat >&2 <<'ERROR'
flutter pub get failed. If it reports that this Flutter SDK is older than
pubspec.yaml requires, rerun with --upgrade to move the SDK and dependencies to
the latest release.
ERROR
    exit 1
  fi
fi

printf 'Running analyzer...\n'
run_flutter analyze

load_live_caldav_test_credentials

if [[ "${skip_tests}" == "true" ]]; then
  printf 'Skipping tests.\n'
else
  printf 'Running tests...\n'
  run_flutter test
fi

printf 'Launching %s %s build...\n' "${target}" "${run_mode}"
run_args=(run -d "${flutter_target}" "--${run_mode}")
while IFS= read -r define_arg; do
  run_args+=("${define_arg}")
done < <(credential_define_args)
if [[ "${target}" == "windows" ]]; then
  if [[ "${software_rendering}" == "true" ]]; then
    run_args+=(--enable-software-rendering)
  fi
fi
run_flutter "${run_args[@]}"
