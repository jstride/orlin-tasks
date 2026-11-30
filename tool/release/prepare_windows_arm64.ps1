$ErrorActionPreference = 'Stop'
if ($env:PROCESSOR_ARCHITECTURE -ne 'ARM64') {
  throw "Expected a native ARM64 runner, got $env:PROCESSOR_ARCHITECTURE"
}
$flutterRoot = $env:FLUTTER_ROOT
if (-not $flutterRoot -or -not (Test-Path -LiteralPath "$flutterRoot\bin\internal\update_dart_sdk.ps1")) {
  throw "Flutter SDK root is invalid: $flutterRoot"
}
Remove-Item -LiteralPath "$flutterRoot\bin\cache\engine-dart-sdk.stamp" -Force -ErrorAction SilentlyContinue
& "$flutterRoot\bin\internal\update_dart_sdk.ps1"
if ($LASTEXITCODE -ne 0) { throw 'ARM64 Dart SDK update failed' }
$dartVersion = & "$flutterRoot\bin\dart.bat" --version 2>&1 | Out-String
Write-Host $dartVersion
if ($dartVersion -notmatch 'windows_arm64') {
  throw "Expected an ARM64 Dart SDK, got: $dartVersion"
}
# flutter-action installed an x64 SDK, including an x64
# flutter_tools.snapshot. Rebuild that snapshot with the native
# ARM64 Dart VM before invoking any Flutter command.
Remove-Item -LiteralPath "$flutterRoot\bin\cache\flutter_tools.snapshot" -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath "$flutterRoot\bin\cache\flutter_tools.stamp" -Force -ErrorAction SilentlyContinue
& "$flutterRoot\bin\flutter.bat" precache --windows
if ($LASTEXITCODE -ne 0) { throw 'ARM64 Flutter engine precache failed' }
