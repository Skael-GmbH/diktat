#!/bin/bash
# „Fn antippen statt halten“ mit der echten App: Laeuft die Aufnahme nach dem Tippen weiter, und endet sie genau dann, wenn sie soll? Nur fuer frische Test-Macs.
H="$(cd "$(dirname "$0")" && pwd)"; D=~/Library/Application\ Support/Diktat; T="/Library/Application Support/com.apple.TCC/TCC.db"; schlecht=0; mkdir -p /tmp/bilder "$D"
sw_vers -productVersion; swiftc -O "$H/fenster.swift" -o /tmp/fenster 2>&1 | grep error; echo "dk_$(printf 'P%.0s' $(seq 43))" > "$D/openrouter.key"
for r in "$T|Accessibility" "$HOME$T|Microphone"; do IFS='|' read -r db was <<< "$r"
  sudo sqlite3 "$db" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags,last_modified) values ('kTCCService$was','de.skael.diktat',0,2,4,1,'UNUSED',0,strftime('%s','now'))"; done; sudo killall tccd; killall tccd; sleep 1
if [ "$NACH" = repo ]; then    # den Stand aus dem Repo pruefen, hier gebaut, ohne neues Release
  X=/Applications/Diktat.app; (cd "$H/.." && ./build.sh > /tmp/bau.txt 2>&1 && perl -e 'alarm 60; exec @ARGV' .build/Diktat --test > /tmp/test.txt 2>&1) && echo "ok: gebaut, Selbsttest" || { tail -20 /tmp/bau.txt /tmp/test.txt; exit 1; }
  rm "$X/Contents/MacOS/Diktat"; cp "$H/../.build/Diktat" "$X/Contents/MacOS/"; codesign --force --options runtime --entitlements "$H/../Paket/Diktat.entitlements" --sign - --identifier de.skael.diktat "$X" || exit 1
fi
starte() { launchctl bootout gui/$(id -u)/de.skael.diktat 2>/dev/null; pkill -x Diktat; sleep 1; defaults write de.skael.diktat fnAntippen -bool $1; perl -e 'alarm 20; exec @ARGV' open -g /Applications/Diktat.app; sleep 5; }
fn() { /tmp/fenster fn "$@" >/dev/null; }
laeuft() { grep -l '"recording"' "$D"/Aufnahmen/*/meta.json 2>/dev/null | wc -l | tr -d ' '; }
tipps() { /tmp/fenster tipps "$@"; }
# Beenden darf auf diesen Macs etwas dauern: Bis das Mikrofon zu ist, vergehen manchmal zwei Sekunden.
soll() { sleep "$3"; ist=$(laeuft); for _ in 1 2 3 4; do [ "$2$ist" = 01 ] || break; sleep .5; ist=$(laeuft); done; [ "$ist" = "$2" ] && echo "ok: $1" || { schlecht=1; echo "FEHLER: $1 (laufende Aufnahmen: $ist, soll $2)"; tail -6 /tmp/zeuge.txt | tr '\n' ' ' | sed 's/^/   Tasten: /'; echo; }; }
/tmp/fenster zeuge > /tmp/zeuge.txt & trap "kill $!" EXIT
if [ "$NACH" = repo ] || [ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' /Applications/Diktat.app/Contents/Info.plist)" -gt 96 ]; then
  perl -e 'alarm 30; exec @ARGV' open -n -g -W /Applications/Diktat.app --args --tasten /tmp/tasten.txt; cat /tmp/tasten.txt; grep -q ^ok /tmp/tasten.txt || schlecht=1; fi
starte true
if /tmp/fenster liste | grep -q "Diktat einrichten"; then    # macOS 27 nimmt die Mikrofon-Freigabe nur per Klick
  /tmp/fenster ax de.skael.diktat "Mikrofon erlauben" druecken; sleep 2.5; for p in UserNotificationCenter universalAccessAuthWarn CoreServicesUIAgent; do perl -e 'alarm 10; exec @ARGV' /tmp/fenster ax $p '^(Allow|Erlauben|OK)$' druecken; done; sleep 2; starte true; fi
fn .1; soll "ein Tap, laeuft weiter" 1 3; screencapture -x /tmp/bilder/laeuft.png; fn .1; soll "zweiter Tap beendet" 0 1.5
for _ in 1 2 3; do g=$(/tmp/fenster fn .4); [ "${g/./}" -lt 58 ] && break; echo "   Test-Mac hielt $g s, das ist kein Tap mehr"; sleep 2; done    # diese Macs stocken manchmal
soll "langsamer Tap ($g s), laeuft weiter" 1 2; osascript -e 'tell application "System Events" to key code 36'; soll "Enter beendet" 0 1.5
for n in 1 2 3; do /tmp/fenster stau $(pgrep -x Diktat); soll "Tap, waehrend der Mac stockt ($n), laeuft weiter" 1 1.5; [ "$(laeuft)" = 0 ] || { fn .1; soll "und endet mit einem Tap" 0 1.5; }; done
fn .1; soll "nach Enter startet der naechste Tap" 1 2; tipps .1 .1 .1; soll "doppelt beendet startet nicht neu" 0 1.5
tipps .1 .1 .1; soll "Doppel-Tap laeuft weiter" 1 2; fn .1; soll "und endet mit einem Tap" 0 1.5
(fn 3 & sleep 2; [ "$(laeuft)" = 1 ] && echo "ok: halten nimmt auf" || echo "FEHLER: halten nimmt nicht auf"; wait) | tee /tmp/halten; grep -q ^ok /tmp/halten || schlecht=1; soll "Loslassen beendet" 0 1.5
for n in 1 2 3; do fn .1 51; soll "Fn+Entf laesst nichts laufen ($n)" 0 1.5; done
starte false; fn .1; soll "ausgeschaltet: ein Tap sperrt nicht" 0 1.5; tipps .1 .1 .1; soll "ausgeschaltet: Doppel-Tap sperrt" 1 2; fn .1; soll "ausgeschaltet: ein Tap beendet" 0 1.5
# So schaltet man es wirklich ein: „…“ in der Notch, dann der Eintrag im Menue. Es gilt sofort, ohne Neustart.
sleep 1; B=$(osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSScreen.screens.js[0].frame.size.width'); /tmp/fenster maus $((B / 2)) 600; sleep 1; /tmp/fenster maus $((B / 2)) 0; sleep 3
perl -e 'alarm 15; exec @ARGV' /tmp/fenster ax de.skael.diktat "Zugang und Hilfe" druecken & sleep 2; screencapture -x /tmp/bilder/menue.png
osascript -e 'tell application "System Events"' -e 'keystroke "fn"' -e 'delay 0.5' -e 'key code 36' -e 'end tell'; sleep 1; screencapture -x /tmp/bilder/meldung.png; /tmp/fenster maus $((B / 2)) 600; sleep 1; screencapture -x /tmp/bilder/meldung-maus-weg.png
[ "$(defaults read de.skael.diktat fnAntippen)" = 1 ] && echo "ok: im Menue eingeschaltet" || { echo "FEHLER: im Menue nicht eingeschaltet"; schlecht=1; }
fn .1; soll "gilt sofort" 1 2; fn .1; soll "und beendet" 0 1.5
# Vergessen zu beenden: Nach zwei Minuten ohne Sprache ist von selbst Schluss, vorher nicht. Danach startet der naechste Tap wieder.
sleep 1; fn .1; soll "nach 95 s Stille laeuft es noch" 1 95; soll "nach gut zwei Minuten Stille ist Schluss" 0 50; screencapture -x /tmp/bilder/vergessen.png
fn .1; soll "danach startet ein Tap wieder" 1 2; fn .1; soll "und beendet sie" 0 1.5
pgrep -x Diktat >/dev/null || { echo "FEHLER: Diktat ist weg"; schlecht=1; }
tail -25 "$D/diktat.log"; exit $schlecht
