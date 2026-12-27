#!/bin/bash
# Baut dist/Diktat.dmg zum Weitergeben.
#   DIKTAT_DEVELOPER_ID="Developer ID Application: Name (TEAM)" ./dmg.sh     signiert und von Apple geprueft
#   ./dmg.sh                                                                 nur zum Testen: macOS warnt andere davor
# Einmalig vorher: xcrun notarytool store-credentials diktat   (fragt Apple-ID, Team und app-spezifisches Passwort ab)
set -euo pipefail
cd "$(dirname "$0")"
./install.sh --nur-bauen
APP=dist/Diktat.app; DMG=dist/Diktat.dmg; ID="${DIKTAT_DEVELOPER_ID:-}"
if [ -n "$ID" ]; then
  codesign --force --timestamp --options runtime --sign "$ID" --identifier de.skael.diktat.whisper "$APP/Contents/Helpers/whisper-cli"
  codesign --force --timestamp --options runtime --entitlements Paket/Diktat.entitlements --sign "$ID" --identifier de.skael.diktat "$APP"
fi
# Nichts Persoenliches im Paket
if grep -raqE "sk-or-v1-[0-9a-f]{20}|dk_[A-Za-z0-9_-]{43}|/Users/[a-z]+/" "$APP"; then echo "Schluessel oder Benutzerpfad im Paket, breche ab"; exit 1; fi
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
cp -R "$APP" "$D/"; ln -s /Applications "$D/Programme"
# hdiutil scheitert ab und zu mit „Resource busy“, direkt danach geht es
for n in 1 2 3; do
  rm -f "$DMG"; hdiutil create -volname Diktat -srcfolder "$D" -format ULMO "$DMG" >/dev/null && break
  [ $n = 3 ] && { echo "DMG liess sich nicht bauen"; exit 1; }; sleep 3
done
if [ -n "$ID" ]; then
  codesign --timestamp --sign "$ID" "$DMG"
  xcrun notarytool submit "$DMG" --keychain-profile diktat --wait
  xcrun stapler staple "$DMG"; xcrun stapler staple "$APP"; spctl --assess --type open --context context:primary-signature -v "$DMG"
else echo "ACHTUNG: ohne Developer ID, nur zum Testen"; fi
ditto -c -k --keepParent "$APP" dist/Diktat.zip      # daraus aktualisieren sich installierte Apps
ls -lh "$DMG" | awk '{print $5, $9}'; shasum -a 256 "$DMG"
