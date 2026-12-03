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
  # Newest DerivedData folder built from this checkout: a worktree or another
  # clone has its own folder, whose strings would overwrite these.
  while IFS= read -r candidate; do
    ws="$(/usr/libexec/PlistBuddy -c 'Print :WorkspacePath' "$candidate/info.plist" 2>/dev/null || true)"
    if [[ "$ws" == "$root/"* ]]; then dd="$candidate"; break; fi
  done < <(ls -dt "$HOME"/Library/Developer/Xcode/DerivedData/MLXBits_Image_Studio-* 2>/dev/null)
fi
[[ -d "$dd" ]] || { echo "error: no DerivedData folder for $root; build first or pass one" >&2; exit 1; }

# One configuration only: the DMG and App Store builds compile the same
# sources, and a stale configuration would mark live strings as stale. Take the
# folder whose newest .stringsdata is newest (a folder's own mtime lags a rebuild).
objects=""
newest=0
for d in "$dd"/Build/Intermediates.noindex/*.build/*/MLXBits\ Image\ Studio.build/Objects-normal; do
  [[ -d "$d" ]] || continue
  t="$(find "$d" -name '*.stringsdata' -exec stat -f %m {} + 2>/dev/null | sort -n | tail -1)"
  if [[ -n "$t" && "$t" -gt "$newest" ]]; then newest="$t"; objects="$d"; fi
done
[[ -d "$objects" ]] || { echo "error: no build intermediates in $dd" >&2; exit 1; }

# Only sources that still exist: a deleted file's .stringsdata stays in the
# build folder and would keep its strings alive.
sources="$(cd "$root" && git ls-files --cached --others --exclude-standard '*.swift' \
  | while IFS= read -r f; do if [[ -f "$f" ]]; then basename "$f" .swift; fi; done | sort -u)"
files=()
while IFS= read -r -d '' f; do
  name="$(basename "$f" .stringsdata)"
  grep -qxF "$name" <<<"$sources" && files+=(--stringsdata "$f")
done < <(find "$objects" -name '*.stringsdata' -print0)
[[ ${#files[@]} -gt 0 ]] || { echo "error: no .stringsdata under $objects (SWIFT_EMIT_LOC_STRINGS off?)" >&2; exit 1; }

xcrun xcstringstool sync "$catalog" "${files[@]}"
echo "Synced $(( ${#files[@]} / 2 )) stringsdata files into ${catalog#"$root"/}"
