#!/bin/bash
# Erststart echt proben, auf dem Mac: ./erststart.sh dk_…   Die App laeuft dabei unter anderem Namen, mit eigener Kennung und eigenem
# Ordner. macOS kennt sie nicht, also fehlt jede Freigabe wie bei einem neuen Nutzer. Das eigene Diktat bleibt unberuehrt.
set -uo pipefail
cd "$(dirname "$0")"
N=DiktatProbe L=de.skael.diktatprobe A=~/Downloads/DiktatProbe.app H=/Applications/DiktatProbe.app D=~/Library/Application\ Support/DiktatProbe S=~/Library/Application\ Support/Diktat/Signatur
idle() { ioreg -c IOHIDSystem -d 4 | awk -F= '/HIDIdleTime/ {print int($2/1e9); exit}'; }
running() { pgrep -x -f "$H/Contents/MacOS/Diktat"; }
clean() { local p; p=$(running) && kill "$p"; tccutil reset All $L >/dev/null 2>&1; defaults delete $L 2>/dev/null; rm -rf "$A" "$H" "$D"; }
[ "$(idle)" -ge "${RUHE:-45}" ] || { echo "Der Mac wird gerade benutzt, das Fenster wuerde stoeren."; exit 3; }
clean; trap clean EXIT
cp -R dist/Diktat.app "$A"
plutil -replace CFBundleIdentifier -string $L "$A/Contents/Info.plist"; plutil -replace CFBundleName -string $N "$A/Contents/Info.plist"
codesign --force --sign - --entitlements Paket/Diktat.entitlements --identifier $L "$A" 2>/dev/null
warned() { pgrep -f universalAccessAuthWarn; }
before=$(warned)
open -g "$A"; sleep 5
[ -n "$(running)" ] && echo "ok: ist nach Programme umgezogen und laeuft" || echo "FEHLER: laeuft nicht in Programme"
open -g -a "$H" "diktat://einladung/kaputt"; sleep 1; [ -e "$D/openrouter.key" ] && echo "FEHLER: kaputter Link angenommen" || echo "ok: kaputter Link aendert nichts"
open -g -a "$H" "diktat://einladung/$1"; sleep 3
[ "$(stat -f %Lp "$D/openrouter.key" 2>/dev/null)" = 600 ] && echo "ok: Einladung uebernommen, nur fuer den Nutzer lesbar" || echo "FEHLER: Einladung nicht uebernommen"
grep -q "weiter zu microphone" "$D/diktat.log" && echo "ok: von selbst weiter zum Mikrofon" || echo "FEHLER: haengt am Zugang"
[ "$(warned)" = "$before" ] && echo "ok: kein Dialog von macOS ungefragt" || echo "FEHLER: macOS fragt ungefragt nach der Freigabe"
grep -q "$1" "$D/diktat.log" && echo "FEHLER: Code im Protokoll"
sed 's/^[^ ]* /    /' "$D/diktat.log"
