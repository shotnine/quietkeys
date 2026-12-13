#!/usr/bin/env bash
# Bumps the version (0.1.N, build N) and builds two release IPAs:
#   QuietKeys-<ver>.ipa         with NFC tag reading (needs a signing team that allows NFC)
#   QuietKeys-<ver>-no-nfc.ipa  without the NFC entitlement (for free Apple ID installs)
#   ./build.sh          bump patch and build
#   ./build.sh --same   rebuild without bumping
set -euo pipefail
cd "$(dirname "$0")"
export PATH=~/.local/share/swiftly/bin:$HOME/.local/bin:$PATH
plist=Support/Info.plist
pb() { python3 -c 'import plistlib,sys;p=sys.argv[1];d=plistlib.load(open(p,"rb"))
if len(sys.argv)>2:
    d["CFBundleShortVersionString"]=sys.argv[2];d["CFBundleVersion"]=sys.argv[3];plistlib.dump(d,open(p,"wb"))
print(d["CFBundleShortVersionString"],d["CFBundleVersion"])' "$@"; }
read ver build < <(pb "$plist")
if [[ "${1:-}" != "--same" ]]; then
  IFS=. read major minor patch <<<"$ver"
  patch=$((patch + 1)); build=$((build + 1))
  ver="$major.$minor.$patch"
  pb "$plist" "$ver" "$build" >/dev/null
fi
pb Support/Keyboard-Info.plist "$ver" "$build" >/dev/null   # the keyboard's version must match the app's
echo "Building QuietKeys $ver ($build)…"
xtool dev build --ipa -c release
cp xtool/QuietKeys.ipa "xtool/QuietKeys-$ver.ipa"
# Same build, app entitlements without NFC.
cp xtool.yml xtool/xtool.yml.bak
trap 'mv xtool/xtool.yml.bak xtool.yml' EXIT
sed -i 's|entitlementsPath: Support/QuietKeys.entitlements|entitlementsPath: Support/QuietKeys-noNFC.entitlements|' xtool.yml
xtool dev build --ipa -c release
cp xtool/QuietKeys.ipa "xtool/QuietKeys-$ver-no-nfc.ipa"
echo "Wrote xtool/QuietKeys-$ver.ipa and xtool/QuietKeys-$ver-no-nfc.ipa"
