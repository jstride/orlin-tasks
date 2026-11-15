[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string]$Version,

    [Parameter(Mandatory = $true)]
    [string]$X64Package,

    [Parameter(Mandatory = $true)]
    [string]$Arm64Package,

    [Parameter(Mandatory = $true)]
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'

function Find-MakeAppx {
    $kitsRoot = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
    $candidates = @(Get-ChildItem -Path "$kitsRoot\*\x64\makeappx.exe" -File)
    if ($candidates.Count -eq 0) {
        throw 'The x64 MakeAppx.exe was not found in the Windows SDK'
    }
    return $candidates |
        Sort-Object { [version]$_.Directory.Parent.Name } -Descending |
        Select-Object -First 1
}

$packages = @{
    x64 = [System.IO.Path]::GetFullPath($X64Package)
    arm64 = [System.IO.Path]::GetFullPath($Arm64Package)
}
foreach ($architecture in $packages.Keys) {
    $path = $packages[$architecture]
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "$architecture MSIX package not found: $path"
    }
    if ([System.IO.Path]::GetExtension($path) -ne '.msix') {
        throw "$architecture package must have the .msix extension: $path"
    }
}

$outputPath = [System.IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Path $outputPath -Force | Out-Null
$stagePath = Join-Path ([System.IO.Path]::GetTempPath()) ("orlin-msix-bundle-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stagePath | Out-Null

try {
    Copy-Item -LiteralPath $packages.x64 -Destination (Join-Path $stagePath 'orlin-tasks-x64.msix')
    Copy-Item -LiteralPath $packages.arm64 -Destination (Join-Path $stagePath 'orlin-tasks-arm64.msix')
    $bundlePath = Join-Path $outputPath "orlin-tasks-$Version-windows-store.msixbundle"
    $makeAppx = Find-MakeAppx
    & $makeAppx.FullName bundle /o /d $stagePath /p $bundlePath
    if ($LASTEXITCODE -ne 0) {
        throw "MakeAppx bundle failed with exit code $LASTEXITCODE"
    }
    if (-not (Test-Path -LiteralPath $bundlePath -PathType Leaf)) {
        throw "MakeAppx did not create $bundlePath"
    }
    Write-Host "Created unsigned Microsoft Store bundle: $bundlePath"
} finally {
    if (Test-Path -LiteralPath $stagePath) {
        Remove-Item -LiteralPath $stagePath -Recurse -Force
    }
}
