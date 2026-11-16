#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 4 ]]; then
  echo "usage: $0 <app-path> <architecture> <version> <output-directory>" >&2
  exit 64
fi

app_path=$1
architecture=$2
version=$3
output_directory=$4

: "${APPLE_DEVELOPER_ID_APPLICATION:?APPLE_DEVELOPER_ID_APPLICATION is required}"
: "${APPLE_API_KEY_ID:?APPLE_API_KEY_ID is required}"
: "${APPLE_API_ISSUER_ID:?APPLE_API_ISSUER_ID is required}"
: "${APPLE_API_PRIVATE_KEY_PATH:?APPLE_API_PRIVATE_KEY_PATH is required}"

[[ -d "${app_path}" ]] || { echo "app not found: ${app_path}" >&2; exit 1; }
mkdir -p "${output_directory}"

while IFS= read -r -d '' item; do
  codesign --force --timestamp --options runtime \
    --sign "${APPLE_DEVELOPER_ID_APPLICATION}" "${item}"
done < <(find "${app_path}/Contents" -depth \( -name '*.framework' -o -name '*.dylib' \) -print0)

codesign --force --timestamp --options runtime \
  --entitlements macos/Runner/Release.entitlements \
  --sign "${APPLE_DEVELOPER_ID_APPLICATION}" "${app_path}"

codesign --verify --deep --strict --verbose=2 "${app_path}"

binary="${app_path}/Contents/MacOS/orlin tasks"
file "${binary}" | tee "${output_directory}/macos-${architecture}-architecture.txt"
expected_arch=${architecture/x64/x86_64}
file "${binary}" | grep -q "${expected_arch}"

dmg="${output_directory}/orlin-tasks-${version}-macos-${architecture}.dmg"
hdiutil create -volname "orlin tasks" -srcfolder "${app_path}" -ov -format UDZO "${dmg}"
codesign --force --timestamp --sign "${APPLE_DEVELOPER_ID_APPLICATION}" "${dmg}"

xcrun notarytool submit "${dmg}" --wait \
  --key "${APPLE_API_PRIVATE_KEY_PATH}" \
  --key-id "${APPLE_API_KEY_ID}" \
  --issuer "${APPLE_API_ISSUER_ID}"
xcrun stapler staple "${dmg}"
xcrun stapler validate "${dmg}"
spctl --assess --type open --context context:primary-signature --verbose=2 "${dmg}"
shasum -a 256 "${dmg}" > "${dmg}.sha256"

