#!/bin/bash
# Baut dist/Diktat.dmg zum Weitergeben und dist/Einladung.dmg, in das der Einladungsserver je Person den Code schreibt.
#   DIKTAT_DEVELOPER_ID="Developer ID Application: Name (TEAM)" ./dmg.sh     signiert und von Apple geprueft
#   ./dmg.sh                                                                 nur zum Testen: macOS warnt andere davor
# Einmalig vorher: xcrun notarytool store-credentials diktat   (fragt Apple-ID, Team und app-spezifisches Passwort ab)
set -euo pipefail
cd "$(dirname "$0")"
[ -n "${DIKTAT_GEBAUT:-}" ] || ./install.sh --nur-bauen
APP=dist/Diktat.app; DMG=dist/Diktat.dmg; ID="${DIKTAT_DEVELOPER_ID:-}"
if [ -n "$ID" ]; then
  codesign --force --timestamp --options runtime --sign "$ID" --identifier de.skael.diktat.whisper "$APP/Contents/Helpers/whisper-cli"
  codesign --force --timestamp --options runtime --entitlements Paket/Diktat.entitlements --sign "$ID" --identifier de.skael.diktat "$APP"
fi
# Nichts Persoenliches im Paket
if grep -raqE "sk-or-v1-[0-9a-f]{20}|dk_[A-Za-z0-9_-]{43}|/Users/[a-z]+/" "$APP"; then echo "Schluessel oder Benutzerpfad im Paket, breche ab"; exit 1; fi
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
cp -R "$APP" "$D/"; mkdir "$D/.hintergrund"; cp Paket/dmg.png "$D/.hintergrund/bild.png"; cp Paket/dmg.DS_Store "$D/.DS_Store"
# hdiutil scheitert ab und zu mit „Resource busy“, direkt danach geht es
image() {
  for n in 1 2 3; do rm -f "$2"; hdiutil create -volname Diktat -fs HFS+ -srcfolder "$D" -format "$1" "$2" >/dev/null && return; sleep 3; done
  echo "$2 liess sich nicht bauen"; exit 1
}
image ULMO "$DMG"
if [ -n "$ID" ]; then
  codesign --timestamp --sign "$ID" "$DMG"
  xcrun notarytool submit "$DMG" --keychain-profile diktat --wait
  xcrun stapler staple "$DMG"; xcrun stapler staple "$APP"; spctl --assess --type open --context context:primary-signature -v "$DMG"
else echo "ACHTUNG: ohne Developer ID, nur zum Testen"; fi
# Unkomprimiert und ohne Pruefsummen, damit der Code an seiner Stelle ausgetauscht werden kann. Der Vermerk haengt an der App und gehoert
# nicht zur Signatur. Schreibgeschuetzt (UDRO), sonst oeffnet der Finder das Fenster nach dem Doppelklick nicht.
rm -rf "$D/Diktat.app"; cp -R "$APP" "$D/"
xattr -w de.skael.einladung "dk_$(printf 'X%.0s' {1..43})" "$D/Diktat.app"; codesign --verify --strict --deep "$D/Diktat.app"
image UDRO dist/Einladung.dmg
/usr/bin/python3 - dist/Einladung.dmg <<'PY'
import plistlib, struct, sys
b = bytearray(open(sys.argv[1], "rb").read()); k = len(b) - 512; koly = b[k:]; off, n = struct.unpack(">QQ", koly[216:232]); x = plistlib.loads(bytes(b[off:off + n]))
assert koly[:4] == b"koly" and off + n == k and b.count(b"dk_" + b"X" * 43) == 1
for e in x["resource-fork"]["blkx"]: d = bytearray(e["Data"]); d[64:200] = bytes(136); e["Data"] = bytes(d)
new = plistlib.dumps(x); koly[80:216] = koly[352:488] = bytes(136); koly[224:232] = struct.pack(">Q", len(new))
open(sys.argv[1], "wb").write(b[:off] + new + koly)
PY
ditto -c -k --keepParent "$APP" dist/Diktat.zip      # daraus aktualisieren sich installierte Apps
ls -lh "$DMG" | awk '{print $5, $9}'; shasum -a 256 "$DMG"
