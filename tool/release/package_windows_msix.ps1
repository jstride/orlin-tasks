[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('x64', 'arm64')]
    [string]$Architecture,

    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string]$Version,

    [string]$ReleaseDirectory,

    [Parameter(Mandatory = $true)]
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'

function Find-MakeAppx {
    $kitsRoot = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
    if (-not (Test-Path -LiteralPath $kitsRoot)) {
        throw "Windows SDK bin directory not found: $kitsRoot"
    }

    $hostToolArchitecture = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') {
        'arm64'
    } else {
        'x64'
    }
    $candidates = @(Get-ChildItem -Path "$kitsRoot\*\$hostToolArchitecture\makeappx.exe" -File)
    if ($candidates.Count -eq 0 -and $hostToolArchitecture -ne 'x64') {
        $candidates = @(Get-ChildItem -Path "$kitsRoot\*\x64\makeappx.exe" -File)
    }
    if ($candidates.Count -eq 0) {
        throw 'MakeAppx.exe was not found in the Windows SDK'
    }

    return $candidates |
        Sort-Object { [version]$_.Directory.Parent.Name } -Descending |
        Select-Object -First 1
}

function Write-ScaledPng {
    param(
        [Parameter(Mandatory = $true)]
        [System.Drawing.Image]$Source,
        [Parameter(Mandatory = $true)]
        [int]$Width,
        [Parameter(Mandatory = $true)]
        [int]$Height,
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $bitmap = [System.Drawing.Bitmap]::new($Width, $Height, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try {
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        try {
            $graphics.Clear([System.Drawing.Color]::Transparent)
            $graphics.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceOver
            $graphics.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
            $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
            $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
            $graphics.DrawImage($Source, 0, 0, $Width, $Height)
        } finally {
            $graphics.Dispose()
        }
        $bitmap.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $bitmap.Dispose()
    }
}

if ([string]::IsNullOrWhiteSpace($Version)) {
    $versionMatch = Get-Content -LiteralPath 'pubspec.yaml' |
        Select-String '^version: (\d+\.\d+\.\d+)\+\d+$' |
        Select-Object -First 1
    if ($null -eq $versionMatch) {
        throw 'Could not read the semantic version from pubspec.yaml'
    }
    $Version = $versionMatch.Matches[0].Groups[1].Value
}

$semverParts = @($Version.Split('.') | ForEach-Object { [int]$_ })
if ($semverParts.Count -ne 3 -or $semverParts[0] -gt 65534 -or
    $semverParts[1] -gt 65535 -or $semverParts[2] -gt 65535) {
    throw "Version cannot be represented as a Microsoft Store package version: $Version"
}
$storeVersion = '{0}.{1}.{2}.0' -f ($semverParts[0] + 1), $semverParts[1], $semverParts[2]

if ([string]::IsNullOrWhiteSpace($ReleaseDirectory)) {
    $ReleaseDirectory = "build/windows/$Architecture/runner/Release"
}
$releasePath = [System.IO.Path]::GetFullPath($ReleaseDirectory)
if (-not (Test-Path -LiteralPath $releasePath -PathType Container)) {
    throw "Windows release directory not found: $releasePath"
}
foreach ($required in @('orlin_tasks.exe', 'flutter_windows.dll', 'data')) {
    if (-not (Test-Path -LiteralPath (Join-Path $releasePath $required))) {
        throw "Windows release bundle is missing $required"
    }
}

$manifestTemplate = [System.IO.Path]::GetFullPath('windows/store/AppxManifest.xml.in')
$iconSource = [System.IO.Path]::GetFullPath(
    'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_1024.png'
)
foreach ($requiredSource in @($manifestTemplate, $iconSource)) {
    if (-not (Test-Path -LiteralPath $requiredSource -PathType Leaf)) {
        throw "MSIX source file not found: $requiredSource"
    }
}

$outputPath = [System.IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Path $outputPath -Force | Out-Null
$stagePath = Join-Path ([System.IO.Path]::GetTempPath()) ("orlin-msix-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stagePath | Out-Null

try {
    Copy-Item -Path (Join-Path $releasePath '*') -Destination $stagePath -Recurse -Force
    Get-ChildItem -LiteralPath $stagePath -Recurse -File |
        Where-Object { $_.Extension -in @('.pdb', '.exp', '.lib', '.ilk') } |
        Remove-Item -Force

    $manifest = [System.IO.File]::ReadAllText($manifestTemplate)
    $manifest = $manifest.Replace('__STORE_VERSION__', $storeVersion)
    $manifest = $manifest.Replace('__ARCHITECTURE__', $Architecture)
    [System.IO.File]::WriteAllText(
        (Join-Path $stagePath 'AppxManifest.xml'),
        $manifest,
        [System.Text.UTF8Encoding]::new($false)
    )

    Add-Type -AssemblyName System.Drawing
    $assetsPath = Join-Path $stagePath 'Assets'
    New-Item -ItemType Directory -Path $assetsPath | Out-Null
    $sourceImage = [System.Drawing.Image]::FromFile($iconSource)
    try {
        $assets = @(
            @('Square44x44Logo.png', 44, 44),
            @('Square44x44Logo.scale-200.png', 88, 88),
            @('Square44x44Logo.scale-400.png', 176, 176),
            @('Square150x150Logo.png', 150, 150),
            @('Square150x150Logo.scale-200.png', 300, 300),
            @('Square150x150Logo.scale-400.png', 600, 600),
            @('StoreLogo.png', 50, 50),
            @('StoreLogo.scale-200.png', 100, 100),
            @('StoreLogo.scale-400.png', 200, 200)
        )
        foreach ($asset in $assets) {
            Write-ScaledPng -Source $sourceImage -Width $asset[1] -Height $asset[2] `
                -Path (Join-Path $assetsPath $asset[0])
        }
        foreach ($targetSize in @(16, 24, 32, 48, 256)) {
            foreach ($suffix in @('', '_altform-unplated')) {
                Write-ScaledPng -Source $sourceImage -Width $targetSize -Height $targetSize `
                    -Path (Join-Path $assetsPath "Square44x44Logo.targetsize-$targetSize$suffix.png")
            }
        }
    } finally {
        $sourceImage.Dispose()
    }

    $packagePath = Join-Path $outputPath "orlin-tasks-$Version-windows-$Architecture-store.msix"
    $makeAppx = Find-MakeAppx
    & $makeAppx.FullName pack /o /h SHA256 /d $stagePath /p $packagePath
    if ($LASTEXITCODE -ne 0) {
        throw "MakeAppx failed with exit code $LASTEXITCODE"
    }
    if (-not (Test-Path -LiteralPath $packagePath -PathType Leaf)) {
        throw "MakeAppx did not create $packagePath"
    }
    Write-Host "Created unsigned Microsoft Store package: $packagePath (identity version $storeVersion)"
} finally {
    if (Test-Path -LiteralPath $stagePath) {
        Remove-Item -LiteralPath $stagePath -Recurse -Force
    }
}
