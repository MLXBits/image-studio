#!/usr/bin/env bash
# Merges the strings the compiler extracted on the last build into
# Resources/Localizable.xcstrings. Xcode does this itself on an IDE build; a
# command-line build (xcodebuild, CI, agents) does not, so run this after one.
#
#   scripts/sync-strings.sh [derived-data-dir]
#
# With no argument it uses the newest DerivedData folder for this project.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
catalog="$root/Resources/Localizable.xcstrings"
dd="${1:-}"
if [[ -z "$dd" ]]; then
  dd="$(ls -dt "$HOME"/Library/Developer/Xcode/DerivedData/MLXBits_Image_Studio-* 2>/dev/null | head -1 || true)"
fi
[[ -d "$dd" ]] || { echo "error: no DerivedData folder found; build first or pass one" >&2; exit 1; }

# One configuration only: the DMG and App Store builds compile the same
# sources, and a stale configuration would mark live strings as stale.
objects="$(ls -dt "$dd"/Build/Intermediates.noindex/*.build/*/MLXBits\ Image\ Studio.build/Objects-normal 2>/dev/null | head -1 || true)"
[[ -d "$objects" ]] || { echo "error: no build intermediates in $dd" >&2; exit 1; }

files=()
while IFS= read -r -d '' f; do files+=(--stringsdata "$f"); done \
  < <(find "$objects" -name '*.stringsdata' -print0)
[[ ${#files[@]} -gt 0 ]] || { echo "error: no .stringsdata under $objects (SWIFT_EMIT_LOC_STRINGS off?)" >&2; exit 1; }

xcrun xcstringstool sync "$catalog" "${files[@]}"
echo "Synced $(( ${#files[@]} / 2 )) stringsdata files into ${catalog#"$root"/}"
