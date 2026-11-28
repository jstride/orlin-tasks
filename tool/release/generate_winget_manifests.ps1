[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string]$Version,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$Tag,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$Publisher,

    [Parameter(Mandatory = $true)]
    [string]$X64Archive,

    [Parameter(Mandatory = $true)]
    [string]$Arm64Archive,

    [Parameter(Mandatory = $true)]
    [string]$OutputDirectory,

    [ValidatePattern('^[A-Za-z0-9]+(?:\.[A-Za-z0-9]+)+$')]
    [string]$PackageIdentifier = 'Sindorin.OrlinTasks',

    [ValidatePattern('^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$')]
    [string]$Repository = 'jstride/orlin-tasks'
)

$ErrorActionPreference = 'Stop'

function Resolve-Archive([string]$Path, [string]$Architecture) {
    $resolved = [System.IO.Path]::GetFullPath($Path)
    if (-not (Test-Path -LiteralPath $resolved -PathType Leaf)) {
        throw "Windows $Architecture archive was not found: $resolved"
    }
    if ([System.IO.Path]::GetExtension($resolved) -ne '.zip') {
        throw "Windows $Architecture archive must be a zip file: $resolved"
    }
    $expectedSuffix = "-windows-$Architecture-portable.zip"
    if (-not [System.IO.Path]::GetFileName($resolved).EndsWith($expectedSuffix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Windows $Architecture archive name must end with $expectedSuffix"
    }
    return $resolved
}

function Write-Utf8NoBom([string]$Path, [string]$Content) {
    [System.IO.File]::WriteAllText(
        $Path,
        $Content.Replace("`r`n", "`n").TrimEnd() + "`n",
        [System.Text.UTF8Encoding]::new($false)
    )
}

$x64Path = Resolve-Archive $X64Archive 'x64'
$arm64Path = Resolve-Archive $Arm64Archive 'arm64'
if ($Tag -ne "v$Version") {
    throw "Production WinGet tag must be v$Version, got $Tag"
}
$outputPath = [System.IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Path $outputPath -Force | Out-Null

$repositoryUrl = "https://github.com/$Repository"
$repositoryOwner = $Repository.Split('/')[0]
$releaseUrl = "$repositoryUrl/releases/download/$Tag"
$x64Name = [System.IO.Path]::GetFileName($x64Path)
$arm64Name = [System.IO.Path]::GetFileName($arm64Path)
$x64Hash = (Get-FileHash -LiteralPath $x64Path -Algorithm SHA256).Hash
$arm64Hash = (Get-FileHash -LiteralPath $arm64Path -Algorithm SHA256).Hash

$versionManifest = @"
# yaml-language-server: `$schema=https://aka.ms/winget-manifest.version.1.12.0.schema.json
PackageIdentifier: $PackageIdentifier
PackageVersion: $Version
DefaultLocale: en-US
ManifestType: version
ManifestVersion: 1.12.0
"@

$installerManifest = @"
# yaml-language-server: `$schema=https://aka.ms/winget-manifest.installer.1.12.0.schema.json
PackageIdentifier: $PackageIdentifier
PackageVersion: $Version
InstallerType: zip
NestedInstallerType: portable
UpgradeBehavior: uninstallPrevious
Commands:
  - orlin-tasks
Installers:
  - Architecture: x64
    InstallerUrl: $releaseUrl/$x64Name
    InstallerSha256: $x64Hash
    NestedInstallerFiles:
      - RelativeFilePath: orlin_tasks.exe
        PortableCommandAlias: orlin-tasks
  - Architecture: arm64
    InstallerUrl: $releaseUrl/$arm64Name
    InstallerSha256: $arm64Hash
    NestedInstallerFiles:
      - RelativeFilePath: orlin_tasks.exe
        PortableCommandAlias: orlin-tasks
ManifestType: installer
ManifestVersion: 1.12.0
"@

$localeManifest = @"
# yaml-language-server: `$schema=https://aka.ms/winget-manifest.defaultLocale.1.12.0.schema.json
PackageIdentifier: $PackageIdentifier
PackageVersion: $Version
PackageLocale: en-US
Publisher: $Publisher
PublisherUrl: https://github.com/$repositoryOwner
PublisherSupportUrl: $repositoryUrl/issues
PackageName: orlin tasks
PackageUrl: $repositoryUrl
License: MPL-2.0
LicenseUrl: $repositoryUrl/blob/$Tag/LICENSE
ShortDescription: Privacy-first CalDAV task management.
Description: orlin tasks is a privacy-first task application that synchronizes directly with user-selected CalDAV servers.
Moniker: orlin-tasks
Tags:
  - caldav
  - privacy
  - productivity
  - tasks
ReleaseNotesUrl: $repositoryUrl/releases/tag/$Tag
ManifestType: defaultLocale
ManifestVersion: 1.12.0
"@

Write-Utf8NoBom (Join-Path $outputPath "$PackageIdentifier.yaml") $versionManifest
Write-Utf8NoBom (Join-Path $outputPath "$PackageIdentifier.installer.yaml") $installerManifest
Write-Utf8NoBom (Join-Path $outputPath "$PackageIdentifier.locale.en-US.yaml") $localeManifest

Write-Host "Created WinGet manifests in $outputPath"
