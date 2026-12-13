#!/usr/bin/env bash
# Publishes the current build: GitHub release with both IPAs, then the AltStore / SideStore source.
#   ./release.sh notes.md     (build first with ./build.sh)
set -euo pipefail
cd "$(dirname "$0")"
notes=${1:?usage: ./release.sh notes.md}
read ver build < <(python3 -c 'import plistlib;d=plistlib.load(open("Support/Info.plist","rb"));print(d["CFBundleShortVersionString"],d["CFBundleVersion"])')
ipa="xtool/QuietKeys-$ver.ipa"; ipa2="xtool/QuietKeys-$ver-no-nfc.ipa"
[[ -f "$ipa" && -f "$ipa2" ]] || { echo "Missing $ipa or $ipa2: run ./build.sh first"; exit 1; }
git diff --quiet && git diff --cached --quiet || { echo "Commit your changes first"; exit 1; }
git push -q
gh release create "v$ver" "$ipa" "$ipa2" --title "QuietKeys $ver" --notes-file "$notes"
python3 altstore/update_source.py "$ver" "$build" "$ipa2" "$notes"
git add altstore/source.json
git commit -q -m "AltStore source: $ver"
git push -q
# Refresh the combined "shotnine" source (github.com/shotnine/altstore) right away.
gh workflow run merge.yml -R shotnine/altstore || echo "Combined source will update within the hour."
echo "Released $ver. Source: https://raw.githubusercontent.com/shotnine/quietkeys/main/altstore/source.json"
