#!/bin/bash
# Diktat oeffnen, auf jedem Weg: Meldet der Finder „nicht mehr geöffnet“? Und geht die Notch danach mit der Maus auf, ohne dass jemand Fn drueckt?
# Nur fuer frische Test-Macs: aendert Freigaben.
O=/tmp/bilder; mkdir -p $O; H="$(cd "$(dirname "$0")" && pwd)"; D=~/Library/Application\ Support/Diktat; T="/Library/Application Support/com.apple.TCC/TCC.db"; schlecht=0; A=/Applications/Diktat.app
t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
sw_vers -productVersion; t 90 swiftc -O "$H/fenster.swift" -o /tmp/fenster 2>&1 | grep error; [ -x /tmp/fenster ] || { echo "FEHLER: Hilfsprogramm fehlt"; exit 1; }
darf() { sudo sqlite3 "$1" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags,last_modified) values ('$2','de.skael.diktat',0,2,4,1,'UNUSED',0,strftime('%s','now'))"; }
mkdir -p "$D"; echo "dk_$(printf 'P%.0s' $(seq 43))" > "$D/openrouter.key"
darf "$T" kTCCServiceAccessibility; darf "$HOME$T" kTCCServiceMicrophone; sudo killall tccd; killall tccd; sleep 1
fehler() { echo "FEHLER: $1"; t 10 screencapture -x "$O/$(echo "$1" | tr -c 'a-zA-Z0-9\n' _).png"; schlecht=1; }
# finder <Name> <App> [Sekunden]: im Finder anklicken und mit ⌘O oeffnen, wie ein Doppelklick
finder() { t 10 open -R "$2"; sleep 1.5; t 5 osascript -e 'tell application "Finder" to activate' -e 'tell application "System Events" to key code 31 using command down'; meldung "$1" "${3:-7}"; }
meldung() { local bis=$((SECONDS + $2)) weg=0
  while [ $SECONDS -lt $bis ]; do pgrep -x Diktat >/dev/null || weg=$((weg + 1))
    if t 5 /tmp/fenster ax Finder 'nicht mehr ge|not open any' | grep -q AXStaticText; then fehler "$1, Finder meldet: nicht mehr geoeffnet"; t 5 osascript -e 'tell application "System Events" to key code 36'; return; fi; sleep .3; done
  pgrep -x Diktat >/dev/null || { fehler "$1, Diktat laeuft nicht"; return; }; echo "ok: $1 (weg: $weg mal 0,3 s), $(wer)"; }
wer() { for p in $(pgrep -x Diktat); do echo "Prozess $p $(launchctl print "gui/$(id -u)/de.skael.diktat" 2>/dev/null | grep -q "pid = $p" && echo Dienst || echo geoeffnet)"; done | tr '\n' ' '; }
B=$(osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSScreen.screens.js[0].frame.size.width')
hoehe() { /tmp/fenster liste | grep Diktat | awk -F'|' '{split($3, a, " "); if (a[1] > 20) print a[5]}' | sort -n | tail -1; }
# notch <Name>: mit der Maus oben in die Mitte, ohne Fn
notch() { /tmp/fenster maus $((B / 2)) 300; sleep 1; vor=$(hoehe); /tmp/fenster maus $((B / 2)) 0; sleep 1.5; nach=$(hoehe); t 10 screencapture -x "$O/notch_$(echo "$1" | tr -c 'a-zA-Z0-9\n' _).png"
  [ "${nach:-0}" -gt $((${vor:-0} + 60)) ] && echo "ok: $1, Notch geht auf ($vor -> $nach)" || fehler "$1, Notch geht nicht auf (${vor:-kein Fenster} -> ${nach:-kein Fenster})"; /tmp/fenster maus $((B / 2)) 500; sleep 1.5; }

t 20 open $A; meldung "Erster Start mit open" 8; sleep 8; notch "Nach dem ersten Start"
finder "Doppelklick, Diktat laeuft" $A; sleep 3; notch "Nach dem Doppelklick"
pkill -TERM -x Diktat; sleep 3; pgrep -x Diktat >/dev/null && echo "Dienst hat sie neu gestartet"
launchctl kill TERM "gui/$(id -u)/de.skael.diktat" 2>/dev/null; sleep 1
osascript -e 'tell application "Diktat" to quit' 2>/dev/null; sleep 2; echo "beendet: $(wer)"
finder "Doppelklick, Diktat war beendet" $A 9; sleep 3; notch "Nach dem Neustart per Doppelklick"
pkill -9 -x Diktat; finder "Doppelklick gleich nach einem Absturz" $A 14; sleep 3; notch "Nach dem Absturz"
rm -rf ~/Downloads/Diktat.app; ditto $A ~/Downloads/Diktat.app; finder "Doppelklick in Downloads, Diktat laeuft" ~/Downloads/Diktat.app 9; sleep 3; notch "Nach Downloads"
launchctl bootout "gui/$(id -u)/de.skael.diktat" 2>/dev/null; pkill -x Diktat; sleep 1; rm -rf $A ~/Downloads/Diktat.app.alt; [ -d ~/Downloads/Diktat.app ] || echo "Downloads-Kopie fehlt"
finder "Erstes Oeffnen aus Downloads" ~/Downloads/Diktat.app 12; ls -d $A; sleep 3; notch "Nach dem Umzug aus Downloads"
tail -30 "$D/diktat.log"; exit $schlecht
