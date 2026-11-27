param(
    [ValidateSet("windows", "android", "ios")]
    [string]$Target,
    [ValidateSet("debug", "profile", "release")]
    [string]$RunMode = "debug",
    [ValidateSet("windows-arm64", "windows-x64")]
    [string]$WindowsTargetPlatform,
    [switch]$SoftwareRendering,
    [switch]$SkipTests,
    [switch]$Upgrade,
    [switch]$ResetAppData,
    [switch]$StopDevProcesses,
    [switch]$UseDevCredentials,
    [switch]$LiveCalDavTests,
    [switch]$SkipLiveCalDavTests
)

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Resolve-Path (Join-Path $scriptDir "..\..")
Set-Location $repoRoot

if ($RunMode -eq "release") {
    throw "This local cleanup script only supports debug/profile runs. Use documented release commands for release builds."
}

if ($UseDevCredentials -and $RunMode -ne "debug") {
    throw "Local dev credential prefill is debug-only and cannot be used with -RunMode $RunMode."
}

if ($LiveCalDavTests -and $SkipLiveCalDavTests) {
    throw "-LiveCalDavTests and -SkipLiveCalDavTests cannot be used together."
}

if (-not [string]::IsNullOrWhiteSpace($WindowsTargetPlatform)) {
    throw "-WindowsTargetPlatform is not supported by this Flutter SDK for Windows builds."
}

function Clear-MsBuildEnvironment {
    $variableNames = @("Configuration", "Platform", "PlatformTarget")
    foreach ($variableName in $variableNames) {
        if (Test-Path -LiteralPath "Env:\$variableName") {
            Write-Host "Clearing inherited MSBuild environment variable: $variableName"
            Remove-Item -LiteralPath "Env:\$variableName"
        }
    }
}

# The git checkout that provides the `flutter` command, or $null when Flutter is
# not a git checkout.
function Get-FlutterSdkRoot {
    $command = Get-Command flutter -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        return $null
    }

    $root = Split-Path -Parent (Split-Path -Parent $command.Source)
    if (Test-Path -LiteralPath (Join-Path $root ".git")) {
        return $root
    }
    return $null
}

# True when every local change in the SDK checkout is something the line-ending
# repair script produces: CR-only differences, or the single `*.sh text` ->
# `*.sh text eol=lf` edit to .gitattributes. Git on Windows also flags some
# byte-identical files as modified; those pass because they have no diff.
function Test-SdkOnlyHasLineEndingRepairs {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SdkRoot
    )

    foreach ($line in (git -C $SdkRoot status --porcelain)) {
        if ($line.Substring(0, 2) -ne " M") {
            return $false
        }

        $path = $line.Substring(3)
        git -C $SdkRoot diff --ignore-cr-at-eol --quiet -- $path
        if ($LASTEXITCODE -eq 0) {
            continue
        }

        if ($path -ne ".gitattributes") {
            return $false
        }

        $changed = @(
            git -C $SdkRoot diff --ignore-cr-at-eol -U0 -- .gitattributes |
                Where-Object { $_ -match '^[+-][^+-]' } |
                ForEach-Object { $_ -replace '\s+', ' ' }
        )
        if (($changed -join "|") -ne "-*.sh text|+*.sh text eol=lf") {
            return $false
        }
    }

    return $true
}

function Clear-WindowsBuildState {
    $windowsBuildPath = Join-Path $repoRoot "build\windows"
    Remove-DirectoryIfPresent -Path $windowsBuildPath
}

function Get-CredentialDefineArgs {
    $path = Join-Path $repoRoot ".env.credentials"
    if (-not (Test-Path -LiteralPath $path)) {
        if ($UseDevCredentials) {
            throw "Missing .env.credentials. Copy .env.credentials.example and fill it locally, or remove -UseDevCredentials."
        }
        return @()
    }

    if ($RunMode -ne "debug") {
        if ($UseDevCredentials) {
            throw "Local dev credential prefill is debug-only and cannot be used with -RunMode $RunMode."
        }
        return @()
    }

    Write-Host "Using .env.credentials for local debug prefill."
    return @(
        "--dart-define-from-file=$path",
        "--dart-define=ORLIN_LOCAL_DEV_PREFILL=true"
    )
}

$liveCalDavEnvironmentNames = @(
    "ORLIN_RUN_LIVE_CALDAV",
    "ORLIN_LIVE_CALDAV_CREDENTIALS_FILE"
)

# Sets up the live CalDAV smoke test for the test run and returns the previous
# values so Restore-LiveCalDavTestEnvironment can put them back. Environment
# variables set by a script outlive it in the calling terminal, so without the
# restore a later plain `flutter test` would also hit the live server.
#
# Default: the live tests run when .env.credentials.testing exists.
# -SkipLiveCalDavTests turns them off, even if the file exists or the variables
# were already set. -LiveCalDavTests fails fast if the file is missing.
function Enable-LiveCalDavTestCredentials {
    $previous = @{}
    foreach ($name in $liveCalDavEnvironmentNames) {
        $previous[$name] = [Environment]::GetEnvironmentVariable($name, "Process")
    }

    if ($SkipLiveCalDavTests) {
        Write-Host "Skipping live CalDAV smoke tests (-SkipLiveCalDavTests)."
        foreach ($name in $liveCalDavEnvironmentNames) {
            [Environment]::SetEnvironmentVariable($name, $null, "Process")
        }
        return $previous
    }

    $path = Join-Path $repoRoot ".env.credentials.testing"
    if (-not (Test-Path -LiteralPath $path)) {
        if ($LiveCalDavTests) {
            throw "Missing .env.credentials.testing. Copy .env.credentials.testing.example and fill it locally, or remove -LiveCalDavTests."
        }
        return $previous
    }

    Write-Host "Using .env.credentials.testing for optional live CalDAV smoke tests (pass -SkipLiveCalDavTests to leave them out)."
    $env:ORLIN_RUN_LIVE_CALDAV = "true"
    $env:ORLIN_LIVE_CALDAV_CREDENTIALS_FILE = $path
    return $previous
}

function Restore-LiveCalDavTestEnvironment {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$Previous
    )

    foreach ($name in $liveCalDavEnvironmentNames) {
        [Environment]::SetEnvironmentVariable($name, $Previous[$name], "Process")
    }
}

function Stop-WindowsDevProcesses {
    if ($StopDevProcesses) {
        Write-Host "Stopping running Windows app and Flutter dev processes..."
    } else {
        Write-Host "Stopping running Windows app process..."
    }

    Get-Process -Name "orlin_tasks" -ErrorAction SilentlyContinue | Stop-Process -Force
    if ($StopDevProcesses) {
        Get-Process -Name "dart" -ErrorAction SilentlyContinue | Stop-Process -Force
        Get-Process -Name "flutter" -ErrorAction SilentlyContinue | Stop-Process -Force
    }
    Start-Sleep -Seconds 2
}

function Test-WindowsAtlHeaders {
    $visualStudioRoot = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\2022"
    if (-not (Test-Path -LiteralPath $visualStudioRoot)) {
        throw "Visual Studio 2022 Build Tools were not found. Install the Desktop development with C++ workload before building the Windows app."
    }

    $atlHeader = Get-ChildItem `
        -LiteralPath $visualStudioRoot `
        -Filter "atlbase.h" `
        -Recurse `
        -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -like "*\VC\Tools\MSVC\*\atlmfc\include\atlbase.h" } |
        Select-Object -First 1
    $atlStringHeader = Get-ChildItem `
        -LiteralPath $visualStudioRoot `
        -Filter "atlstr.h" `
        -Recurse `
        -ErrorAction SilentlyContinue |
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
}

$windowsAppDataRelativePaths = @(
    "com.sindorin\orlin.tasks",
    "com.sindorin.orlin.tasks\orlin tasks",
    "com.sindorin.orlin.tasks\orlin_tasks",
    "com.sindorin.orlin-tasks\orlin_tasks",
    "com.sindorin.orlin_tasks\orlin_tasks",
    "com.sindorin\orlin_tasks",
    "com.example\orlin_tasks",
    "orlin_tasks"
)

function Remove-DirectoryIfPresent {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (Test-Path -LiteralPath $Path) {
        Write-Host "Removing $Path"
        $attemptCount = 0
        $maxAttempts = 5

        while ($true) {
            try {
                Remove-Item -LiteralPath $Path -Recurse -Force
                break
            }
            catch {
                $attemptCount++
                if ($attemptCount -ge $maxAttempts) {
                    throw @"
Could not remove $Path because one or more files are still locked.

Close any running Orlin windows, then stop leftover dev processes:
  Get-Process orlin_tasks,dart,flutter -ErrorAction SilentlyContinue | Stop-Process -Force

If it still fails, identify the locking process in Resource Monitor:
  1. Run: resmon
  2. Open CPU
  3. Search Associated Handles for: orlin_tasks.sqlite

Original error: $($_.Exception.Message)
"@
                }

                Start-Sleep -Milliseconds 500
            }
        }
    }
}

function Reset-WindowsAppData {
    Stop-WindowsDevProcesses

    $roots = @($env:APPDATA, $env:LOCALAPPDATA) |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        Select-Object -Unique

    foreach ($root in $roots) {
        foreach ($relativePath in $windowsAppDataRelativePaths) {
            Remove-DirectoryIfPresent -Path (Join-Path $root $relativePath)
        }
    }
}

function Reset-AndroidAppData {
    $packages = @(
        "com.sindorin.orlin.tasks",
        "com.sindorin.orlin_tasks",
        "com.example.orlin_tasks"
    )

    foreach ($package in $packages) {
        Write-Host "Clearing Android package data for $package if installed..."
        adb shell pm clear $package | Out-Null
    }
}

if (-not $Target) {
    Write-Host "Choose a Flutter target:"
    Write-Host "  1) windows"
    Write-Host "  2) android"
    Write-Host "  3) ios"
    $choice = Read-Host "Target [windows]"

    switch ($choice) {
        { $_ -eq "" -or $_ -eq "1" -or $_ -eq "windows" } { $Target = "windows"; break }
        { $_ -eq "2" -or $_ -eq "android" } { $Target = "android"; break }
        { $_ -eq "3" -or $_ -eq "ios" } { $Target = "ios"; break }
        default {
            throw "Unknown target: $choice"
        }
    }
}

if ($ResetAppData) {
    switch ($Target) {
        "windows" {
            Reset-WindowsAppData
        }
        "android" {
            Reset-AndroidAppData
        }
        "ios" {
            Write-Host "iOS app-data reset is not automated by this Windows script."
            Write-Host "Use the simulator/device uninstall flow, then rerun this script."
        }
    }
}

Clear-MsBuildEnvironment

Write-Host "Cleaning Flutter build artifacts..."
flutter clean

if ($Target -eq "windows") {
    Stop-WindowsDevProcesses
    Test-WindowsAtlHeaders
    Clear-WindowsBuildState
}

if ($Upgrade) {
    Write-Host "Upgrading the Flutter SDK to the latest release on its channel..."
    $upgradeArgs = @()
    $sdkRoot = Get-FlutterSdkRoot
    if ($null -ne $sdkRoot -and @(git -C $sdkRoot status --porcelain).Count -gt 0) {
        if (Test-SdkOnlyHasLineEndingRepairs -SdkRoot $sdkRoot) {
            Write-Host "The Flutter SDK checkout only carries line-ending repair edits; discarding them so it can upgrade."
            $upgradeArgs += "--force"
        } else {
            git -C $sdkRoot status --short
            throw @"
The Flutter SDK checkout has local changes beyond the line-ending repair edits,
so flutter upgrade would erase them. Commit or stash them in the SDK checkout and
rerun.
"@
        }
    }

    flutter upgrade @upgradeArgs
    if ($LASTEXITCODE -ne 0) {
        throw "flutter upgrade failed; see the output above."
    }

    Write-Host "Upgrading dependencies to the latest versions (pubspec.yaml and pubspec.lock change)..."
    flutter pub upgrade --major-versions
    if ($LASTEXITCODE -ne 0) {
        throw "flutter pub upgrade --major-versions failed."
    }
    Write-Host "Review the pubspec.yaml and pubspec.lock changes against the dependency checklist in AGENTS.md before committing."
} else {
    Write-Host "Resolving dependencies..."
    flutter pub get
    if ($LASTEXITCODE -ne 0) {
        throw @"
flutter pub get failed. If it reports that this Flutter SDK is older than
pubspec.yaml requires, rerun with -Upgrade to move the SDK and dependencies to
the latest release.
"@
    }
}

Write-Host "Running analyzer..."
flutter analyze

$previousLiveCalDavEnvironment = Enable-LiveCalDavTestCredentials
try {
    if ($SkipTests) {
        Write-Host "Skipping tests."
    } else {
        Write-Host "Running tests..."
        flutter test
    }
}
finally {
    Restore-LiveCalDavTestEnvironment -Previous $previousLiveCalDavEnvironment
}

Write-Host "Launching $Target $RunMode build..."
$runArgs = @("run", "-d", $Target, "--$RunMode")
$runArgs += Get-CredentialDefineArgs
if ($Target -eq "windows" -and $SoftwareRendering) {
    $runArgs += "--enable-software-rendering"
}
flutter @runArgs
