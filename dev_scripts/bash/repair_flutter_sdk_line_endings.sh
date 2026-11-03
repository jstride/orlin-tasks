#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_SDK_PATH="$(cd -- "${SCRIPT_DIR}/../../.." && pwd)/flutter"
SDK_PATH="${1:-${DEFAULT_SDK_PATH}}"

if [[ ! -d "${SDK_PATH}/.git" ]]; then
  printf 'Flutter SDK git checkout not found: %s\n' "${SDK_PATH}" >&2
  printf 'Usage: %s [path-to-flutter-sdk]\n' "$0" >&2
  exit 2
fi

printf 'Repairing Flutter SDK line endings at: %s\n' "${SDK_PATH}"

git -C "${SDK_PATH}" config core.autocrlf false
git -C "${SDK_PATH}" config core.eol lf
git -C "${SDK_PATH}" config core.safecrlf warn

if [[ -f "${SDK_PATH}/.gitattributes" ]]; then
  perl -0pi -e 's/\r\n/\n/g; s/^\*\.sh[ \t]+text$/\*.sh     text eol=lf/m' \
    "${SDK_PATH}/.gitattributes"
fi

(
  cd "${SDK_PATH}"
  git ls-files -z '*.sh' bin/flutter bin/flutter-dev bin/dart |
    xargs -0 perl -0pi -e 's/\r\n/\n/g'
)

printf 'Done. If using WSL, keep a Linux Flutter SDK cache separate from a Windows cache.\n'
