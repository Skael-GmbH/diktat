#!/bin/bash
# Friert Diktat je den Mac ein? Tasten und Maus laufen durch seinen Abgriff; haengt es dort, steht alles. Nur fuer frische Test-Macs: aendert Freigaben.
H="$(cd "$(dirname "$0")" && pwd)"; D=~/Library/Application\ Support/Diktat; T="/Library/Application Support/com.apple.TCC/TCC.db"; schlecht=0
t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
sw_vers -productVersion; swiftc -O "$H/fenster.swift" -o /tmp/fenster 2>&1 | grep error
erlaube() { sudo sqlite3 "$T" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags,last_modified) values ('kTCCServiceAccessibility','de.skael.diktat',0,2,4,1,'UNUSED',0,strftime('%s','now'))"
  sudo sqlite3 "$HOME$T" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags,last_modified) values ('kTCCServiceMicrophone','de.skael.diktat',0,2,4,1,'UNUSED',0,strftime('%s','now'))"; sudo killall tccd; killall tccd; sleep 1; }
starte() { pkill -x Diktat; sleep 1; t 20 open -g /Applications/Diktat.app; sleep 5; /tmp/fenster taps | grep -c "Diktat schluckt an" | sed 's/^/Abgriffe von Diktat: /'; }
# messe <Name> <Sekunden> <laengster Stau> [so viele duerfen fehlen]
messe() { r=$(t 40 /tmp/fenster takt "$2"); echo "$1: $r"; echo "$r" | head -1 | awk '{exit !($4 + '"${4:-0}"' >= $2 && $(NF-4) < '"$3"')}' || { echo "FEHLER: $1"; schlecht=1; }; }
bau=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" /Applications/Diktat.app/Contents/Info.plist); neu=$((bau > 12))
mkdir -p "$D"; echo "dk_$(printf 'P%.0s' $(seq 43))" > "$D/openrouter.key"; erlaube
(sleep 1; tccutil reset Accessibility de.skael.diktat) & messe "Gegenversuch: Freigabe entzogen, Diktat ist aus" 6 0.3; wait
erlaube; starte; (sleep 2; /tmp/fenster fn 2) & messe "Fn gehalten" 8 0.5; wait
# Dreimal kurz getippt in einer Sekunde, direkt nach dem Start: So blieb am 28.12.2026 ein Mac stehen.
starte; (sleep 2; for _ in 1 2; do for d in .12 .1 .4; do /tmp/fenster fn $d; done; sleep 1.5; done) & messe "Fn schnell getippt" 9 0.5; wait
if [ $neu = 1 ]; then
  launchctl bootout gui/$(id -u)/de.skael.diktat; pkill -x Diktat; sleep 1    # sonst startet macOS es neu, und zwei Diktats streiten sich um Fn
  t 30 open -n -g /Applications/Diktat.app --args --haengen; sleep 1.5; /tmp/fenster taps | grep "Diktat schluckt"; (sleep 1; /tmp/fenster fn 1) & messe "Haupt-Thread haengt" 4 0.3; wait; sleep 3
  if [ "$bau" -gt 19 ]; then sleep 8; t 30 open -n -g /Applications/Diktat.app --args --haengen lang; sleep 16; grep "Neustart" "$D/diktat.log" && pgrep -x Diktat >/dev/null && echo "ok: haengende App startet sich neu" || { echo "FEHLER: haengende App bleibt haengen"; schlecht=1; }
    launchctl bootout gui/$(id -u)/de.skael.diktat; pkill -x Diktat; sleep 1; fi
  t 30 open -n -g -W /Applications/Diktat.app --args --dieb /tmp/dieb.txt; cat /tmp/dieb.txt; grep -q ^ok /tmp/dieb.txt || schlecht=1; starte
else    # bis v12 hing der Abgriff am Haupt-Thread: anhalten kommt aufs selbe heraus
  p=$(pgrep -x Diktat); (sleep 2; kill -STOP "$p"; sleep 1; /tmp/fenster fn 1; sleep 8; kill -CONT "$p") & messe "Diktat haengt" 13 1.5; wait
fi
pgrep -x Diktat >/dev/null && echo "Diktat laeuft noch" || { echo "FEHLER: Diktat ist weg"; schlecht=1; }
(sleep 2; sudo sqlite3 "$T" "update access set auth_value=0 where client='de.skael.diktat'"; sudo killall tccd
  osascript -l JavaScript -e 'ObjC.import("Foundation"); $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately("com.apple.accessibility.api", $(), $(), true)') & messe "Schalter umgelegt" 8 0.5 6; wait; /tmp/fenster taps | grep Diktat
erlaube; starte; (sleep 2; sudo sqlite3 "$T" "delete from access where client='de.skael.diktat'"; sudo killall tccd) & messe "Freigabe entzogen, ohne Meldung" 8 1.5; wait
tail -25 "$D/diktat.log"; exit $schlecht
