#!/bin/bash
# Baut, signiert, installiert nach /Applications und startet Diktat als Dienst. Beliebig oft wiederholbar.
set -euo pipefail
cd "$(dirname "$0")"
LABEL=de.skael.diktat
BASE="$HOME/Library/Application Support/Diktat"
SIGN="$BASE/Signatur"
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"

./build.sh
.build/Diktat --test
./whisper.sh

# Eigenes, selbst signiertes Zertifikat in eigenem Schluesselbund: so bleiben Mikrofon- und Bedienungshilfen-Freigabe
# nach jedem Neubau gueltig. Am Systemvertrauen wird nichts geaendert.
# ponytail: Schluessel und Passwort liegen im selben Ordner, ein Programm unter diesem Benutzer koennte sich damit als Diktat
# ausgeben. Ausweg: Developer-ID-Signatur, sobald Diktat auf andere Macs kommt.
if [ ! -f "$SIGN/fertig" ]; then
  rm -rf "$SIGN"; mkdir -p "$SIGN"; chmod 700 "$SIGN"
  (umask 077; openssl rand -hex 24 > "$SIGN/pw")
  openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -subj "/CN=Diktat lokal" \
    -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" \
    -keyout "$SIGN/k.pem" -out "$SIGN/c.pem" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$SIGN/k.pem" -in "$SIGN/c.pem" -out "$SIGN/id.p12" -passout "file:$SIGN/pw"
  security create-keychain -p "$(cat "$SIGN/pw")" "$SIGN/diktat.keychain-db"
  security set-keychain-settings "$SIGN/diktat.keychain-db"
  security unlock-keychain -p "$(cat "$SIGN/pw")" "$SIGN/diktat.keychain-db"
  security import "$SIGN/id.p12" -k "$SIGN/diktat.keychain-db" -P "$(cat "$SIGN/pw")" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$(cat "$SIGN/pw")" "$SIGN/diktat.keychain-db" >/dev/null
  openssl x509 -in "$SIGN/c.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g' > "$SIGN/fingerabdruck"
  rm -f "$SIGN/k.pem" "$SIGN/id.p12"
  touch "$SIGN/fertig"
fi

APP=dist/Diktat.app
rm -rf dist; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers" "$APP/Contents/Library/LaunchAgents"
cp .build/Diktat "$APP/Contents/MacOS/"; cp Paket/Info.plist "$APP/Contents/"
# Nur Pakete aus release.sh haben eine Versionsnummer und aktualisieren sich selbst.
if [ -n "${DIKTAT_BUILD:-}" ]; then
  plutil -replace CFBundleVersion -string "$DIKTAT_BUILD" "$APP/Contents/Info.plist"; plutil -insert DiktatUpdates -bool true "$APP/Contents/Info.plist"
fi
cp .whisper/whisper-cli "$APP/Contents/Helpers/"; cp Paket/autostart.plist "$APP/Contents/Library/LaunchAgents/$LABEL.plist"
cp Paket/Diktat.icns Paket/mikrofon.png Paket/liste.png "$APP/Contents/Resources/"
security unlock-keychain -p "$(cat "$SIGN/pw")" "$SIGN/diktat.keychain-db"
# codesign sucht nur in der Suchliste: fuer diesen einen Aufruf vorn eintragen, danach die alte Liste zurueck.
OLD=(); while IFS= read -r line; do OLD+=("$line"); done < <(security list-keychains -d user | sed -E 's/^ *"(.*)"$/\1/')
[ ${#OLD[@]} -gt 0 ] || { echo "Schluesselbund-Liste nicht lesbar, breche ab"; exit 1; }
trap 'security list-keychains -d user -s "${OLD[@]}"' EXIT
security list-keychains -d user -s "$SIGN/diktat.keychain-db" "${OLD[@]}"
# runtime: kein fremder Code in diesem Prozess, sonst erbte er Mikrofon und Bedienungshilfen.
codesign --force --options runtime --sign "$(cat "$SIGN/fingerabdruck")" --keychain "$SIGN/diktat.keychain-db" --identifier "$LABEL.whisper" "$APP/Contents/Helpers/whisper-cli"
codesign --force --options runtime --entitlements Paket/Diktat.entitlements --sign "$(cat "$SIGN/fingerabdruck")" --keychain "$SIGN/diktat.keychain-db" --identifier "$LABEL" "$APP"
security list-keychains -d user -s "${OLD[@]}"; trap - EXIT
codesign --verify --strict "$APP"
[ "${1:-}" = "--nur-bauen" ] && { echo "gebaut und signiert: $APP"; exit 0; }

# Nicht mitten in ein Diktat hinein neu starten, auch nicht, solange dessen Text noch entsteht.
if [ -n "$(find "$BASE/Aufnahmen" -name audio.wav -mtime -15s 2>/dev/null)" ]; then echo "Gerade laeuft oder endet eine Aufnahme. Danach nochmal."; exit 1; fi
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -rf /Applications/Diktat.app; cp -R "$APP" /Applications/
chmod 700 "$BASE" "$BASE/Aufnahmen" 2>/dev/null || true
mkdir -p "$HOME/Library/LaunchAgents"; cp "Paket/$LABEL.plist" "$AGENT"
for _ in 1 2 3 4 5; do launchctl bootstrap "gui/$(id -u)" "$AGENT" 2>/dev/null && break; sleep 1; done
sleep 1
launchctl print "gui/$(id -u)/$LABEL" | grep -E "^\s(state|pid) ="
