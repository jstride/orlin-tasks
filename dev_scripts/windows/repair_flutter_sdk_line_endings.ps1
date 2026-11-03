param(
    [string]$SdkPath
)

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = (Resolve-Path (Join-Path $scriptDir "..\..")).Path

if (-not $SdkPath) {
    $SdkPath = Join-Path (Split-Path -Parent $repoRoot) "flutter"
}

$resolvedSdkPath = (Resolve-Path $SdkPath).Path

if (-not (Test-Path (Join-Path $resolvedSdkPath ".git"))) {
    throw "Flutter SDK git checkout not found: $resolvedSdkPath"
}

Write-Host "Repairing Flutter SDK line endings at: $resolvedSdkPath"

git -C $resolvedSdkPath config core.autocrlf false
git -C $resolvedSdkPath config core.eol lf
git -C $resolvedSdkPath config core.safecrlf warn

function Convert-ToLf {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (-not (Test-Path $Path)) {
        return
    }

    $content = [System.IO.File]::ReadAllText($Path)
    $content = $content -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($Path, $content, [System.Text.UTF8Encoding]::new($false))
}

$attributesPath = Join-Path $resolvedSdkPath ".gitattributes"
if (Test-Path $attributesPath) {
    Convert-ToLf -Path $attributesPath
    $attributes = [System.IO.File]::ReadAllText($attributesPath)
    $attributes = $attributes -replace "(?m)^\*\.sh\s+text$", "*.sh     text eol=lf"
    [System.IO.File]::WriteAllText(
        $attributesPath,
        $attributes,
        [System.Text.UTF8Encoding]::new($false)
    )
}

$trackedFiles = git -C $resolvedSdkPath ls-files "*.sh" "bin/flutter" "bin/flutter-dev" "bin/dart"
foreach ($trackedFile in $trackedFiles) {
    Convert-ToLf -Path (Join-Path $resolvedSdkPath $trackedFile)
}

Write-Host "Done. Keep Windows and WSL Flutter SDK caches separate when possible."
