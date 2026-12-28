#!/bin/bash
# Friert Diktat je den Mac ein? Tasten und Maus laufen durch seinen Abgriff; haengt es dort, steht alles. Nur fuer frische Test-Macs: aendert Freigaben.
H="$(cd "$(dirname "$0")" && pwd)"; D=~/Library/Application\ Support/Diktat; T="/Library/Application Support/com.apple.TCC/TCC.db"; schlecht=0
t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
sw_vers -productVersion; swiftc -O "$H/fenster.swift" -o /tmp/fenster 2>&1 | grep error
erlaube() { sudo sqlite3 "$T" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags,last_modified) values ('kTCCServiceAccessibility','de.skael.diktat',0,2,4,1,'UNUSED',0,strftime('%s','now'))"
  sqlite3 "$HOME$T" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags,last_modified) values ('kTCCServiceMicrophone','de.skael.diktat',0,2,4,1,'UNUSED',0,strftime('%s','now'))"; sudo killall tccd; killall tccd; sleep 1; }
starte() { pkill -x Diktat; sleep 1; t 20 open -g /Applications/Diktat.app; sleep 5; /tmp/fenster taps | grep -c "Diktat schluckt an" | sed 's/^/Abgriffe von Diktat: /'; }
messe() { r=$(t 40 /tmp/fenster takt "$2"); echo "$1: $r"; echo "$r" | awk '{exit !($2 == $4 && $(NF-4) < '"$3"')}' || { echo "FEHLER: $1"; schlecht=1; }; }
mkdir -p "$D"; echo "dk_$(printf 'P%.0s' $(seq 43))" > "$D/openrouter.key"; erlaube; messe "ohne Diktat" 3 0.3; starte
messe "Diktat laeuft" 4 0.3
(sleep 2; /tmp/fenster fn 2) & messe "Fn gehalten" 9 0.3
p=$(pgrep -x Diktat); (sleep 2; kill -STOP "$p"; sleep 1; /tmp/fenster fn 1; sleep 12; kill -CONT "$p") & messe "Diktat haengt" 17 1.5; wait
starte; (sleep 2; tccutil reset Accessibility de.skael.diktat) & messe "Freigabe entzogen" 12 1.5; wait
erlaube; starte; (sleep 2; sudo sqlite3 "$T" "delete from access where client='de.skael.diktat'"; sudo killall tccd) & messe "Freigabe entzogen, ohne Meldung" 12 1.5; wait
/tmp/fenster taps; tail -25 "$D/diktat.log"; exit $schlecht
