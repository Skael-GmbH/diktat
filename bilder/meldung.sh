#!/bin/bash
# Fehler -600, „Das Programm „Diktat“ ist nicht mehr geöffnet“: Er kommt, wenn der gerade geoeffnete Prozess verschwindet, bevor macOS mit dem Oeffnen fertig ist.
# Oeffnet Diktat oft hintereinander, nachdem es beendet wurde, und waehrend es laeuft. Nur fuer frische Test-Macs: aendert Freigaben.
O=/tmp/bilder; mkdir -p $O; H="$(cd "$(dirname "$0")" && pwd)"; D=~/Library/Application\ Support/Diktat; T="/Library/Application Support/com.apple.TCC/TCC.db"; schlecht=0
t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
sw_vers -productVersion; t 90 swiftc -O "$H/fenster.swift" -o /tmp/fenster 2>&1 | grep error; [ -x /tmp/fenster ] || { echo "FEHLER: Hilfsprogramm fehlt"; exit 1; }
darf() { sudo sqlite3 "$1" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags,last_modified) values ('$2','de.skael.diktat',0,2,4,1,'UNUSED',0,strftime('%s','now'))"; }
mkdir -p "$D/Zwischenablage"; echo "dk_$(printf 'P%.0s' $(seq 43))" > "$D/openrouter.key"
darf "$T" kTCCServiceAccessibility; darf "$HOME$T" kTCCServiceMicrophone; sudo killall tccd; killall tccd; sleep 1
defaults write de.skael.diktat eingerichtet -bool true
aus() { launchctl bootout "gui/$(id -u)/de.skael.diktat" 2>/dev/null; pkill -x Diktat; sleep "${1:-1}"; }
beende() { osascript -e 'tell application id "de.skael.diktat" to quit' >/dev/null 2>&1; sleep 1; pgrep -x Diktat >/dev/null && { pkill -x Diktat; sleep 1; }; }
rot=0; lauf() { a=$(t 15 open /Applications/Diktat.app 2>&1) && return; rot=$((rot + 1)); echo "   $1: $(echo "$a" | tr '\n' ' ' | cut -c1-160)"; }
fazit() { [ $rot = 0 ] && echo "ok: $1" || { echo "FEHLER: $1, $rot mal"; schlecht=1; }; rot=0; pgrep -x Diktat >/dev/null || { echo "FEHLER: $1, danach laeuft kein Diktat"; schlecht=1; }; }
lauf erster; sleep 6
for i in $(seq 12); do beende; lauf "nach Beenden $i"; sleep 1.5; done; sleep 4; fazit "Nach dem Beenden geoeffnet"
for i in $(seq 10); do lauf "laeuft schon $i"; sleep .3; done; sleep 2; fazit "Geoeffnet, waehrend es laeuft"
for i in $(seq 10); do beende; lauf "doppelt $i"; sleep "0.$((i * 9 % 10))"; lauf "doppelt, zweites Mal $i"; sleep 1.5; done; sleep 4; fazit "Zweimal kurz hintereinander geoeffnet"
for i in $(seq 6); do pkill -9 -x Diktat; sleep "0.$((i * 15 % 10))"; lauf "nach Absturz $i"; sleep 2; done; sleep 10; fazit "Gleich nach einem Absturz geoeffnet"
# Dasselbe im Finder: Steht der Text da?
for i in $(seq 4); do beende; t 10 open -R /Applications/Diktat.app; sleep 1; t 5 osascript -e 'tell application "Finder" to activate' -e 'tell application "System Events" to key code 31 using command down'; sleep 4
  if t 5 /tmp/fenster ax Finder 'nicht mehr ge|open any|-600' | grep -q "AXStaticText"; then rot=$((rot + 1)); t 10 screencapture -x "$O/finder-$i.png"; t 5 osascript -e 'tell application "System Events" to key code 36'; fi; done; sleep 3; fazit "Im Finder geoeffnet"
tail -8 "$D/diktat.log"; exit $schlecht
