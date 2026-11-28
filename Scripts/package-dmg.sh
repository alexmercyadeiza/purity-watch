#!/bin/bash
set -euo pipefail
if [[ $# != 3 ]]; then
  echo "Usage: $0 /path/to/PurityWatch.app 'Developer ID Application: …'|--notarized-app output.dmg" >&2
  exit 2
fi
app="$1"
identity="$2"
output="$3"
repo="$(cd "$(dirname "$0")/.." && pwd)"
[[ -d "$app/Contents" ]] || { echo 'App bundle not found' >&2; exit 1; }
[[ "$identity" == --notarized-app || "$identity" == 'Developer ID Application:'* ]] || { echo 'A Developer ID Application identity is required.' >&2; exit 1; }
/usr/bin/codesign --verify --deep --strict "$app"
/usr/bin/codesign -dvv "$app" 2>&1 | /usr/bin/grep 'Authority=Developer ID Application:' >/dev/null || {
  echo 'The app itself must first be exported with Developer ID signing.' >&2; exit 1;
}
if [[ "$identity" == --notarized-app ]]; then
  /usr/bin/xcrun stapler validate "$app"
  /usr/sbin/spctl --assess --type execute --verbose=2 "$app"
fi
[[ ! -e "$output" ]] || { echo 'Refusing to overwrite an existing release artifact.' >&2; exit 1; }
mkdir -p "$(dirname "$output")"
stage="$(mktemp -d "${TMPDIR:-/tmp}/puritywatch-dmg.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
/usr/bin/ditto "$app" "$stage/PurityWatch.app"
ln -s /Applications "$stage/Applications"
cp "$repo/README.md" "$stage/READ ME.md"
cp "$repo/Docs/INSTALL.txt" "$stage/INSTALL.txt"
cp "$repo/LICENSE" "$repo/NOTICE" "$stage/"
mkdir -p "$stage/SafeSearch/Scripts" "$stage/SafeSearch/Config" "$stage/Licenses"
cp "$repo/Scripts/configure-safe-search.py" "$stage/SafeSearch/Scripts/"
cp "$repo/Config/safe-search-routing.json" "$stage/SafeSearch/Config/"
cp "$repo/ThirdParty/HaGeZi/LICENSE" "$stage/Licenses/HaGeZi-GPL-3.0.txt"
cp "$repo/ThirdParty/HaGeZi/NOTICE.txt" "$stage/Licenses/HaGeZi-NOTICE.txt"
cp "$repo/ThirdParty/OISD/OISD-LICENSE.txt" "$repo/ThirdParty/OISD/OISD-NOTICE.txt" "$stage/Licenses/"
/usr/bin/hdiutil create -volname 'Purity Watch' -srcfolder "$stage" -format UDZO "$output"
if [[ "$identity" == --notarized-app ]]; then
  echo "Created DMG containing a Developer ID-signed, notarized and stapled app: $output"
  echo 'The disk image container is not separately signed or notarized.'
else
  /usr/bin/codesign --force --timestamp --sign "$identity" "$output"
  /usr/bin/codesign --verify --strict "$output"
  echo "Created signed DMG: $output"
  echo 'DMG notarization and stapling are still required before public release.'
fi
