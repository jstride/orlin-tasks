[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('x64', 'arm64')]
    [string]$Architecture,

    [Parameter(Mandatory = $true)]
    [string]$Version,

    [Parameter(Mandatory = $true)]
    [string]$OutputDirectory,

    [string]$ReleaseDirectory
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($ReleaseDirectory)) {
    $ReleaseDirectory = Join-Path $PSScriptRoot "..\..\build\windows\$Architecture\runner\Release"
}
$releaseDirectory = [System.IO.Path]::GetFullPath($ReleaseDirectory)
if (-not (Test-Path -LiteralPath $releaseDirectory -PathType Container)) {
    throw "Windows release directory was not found: $releaseDirectory"
}

$requiredPaths = @(
    'orlin_tasks.exe',
    'dartjni.dll',
    'flutter_windows.dll',
    'sqlite3.dll',
    'flutter_secure_storage_windows_plugin.dll',
    'flutter_local_notifications_windows.dll',
    'data\app.so',
    'data\icudtl.dat',
    'data\flutter_assets'
)

foreach ($relativePath in $requiredPaths) {
    $path = Join-Path $releaseDirectory $relativePath
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Required Windows bundle path is missing: $relativePath"
    }
}

New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$archiveName = "orlin-tasks-$Version-windows-$Architecture-portable.zip"
$archivePath = Join-Path $OutputDirectory $archiveName
if (Test-Path -LiteralPath $archivePath) {
    Remove-Item -LiteralPath $archivePath -Force
}

Compress-Archive -Path (Join-Path $releaseDirectory '*') -DestinationPath $archivePath -CompressionLevel Optimal
$hash = Get-FileHash -LiteralPath $archivePath -Algorithm SHA256
"$($hash.Hash.ToLowerInvariant())  $archiveName" | Set-Content -LiteralPath "$archivePath.sha256" -Encoding ascii

Write-Host "Created $archivePath"

