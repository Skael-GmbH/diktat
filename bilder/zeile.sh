#!/bin/bash
# Die Zeile fuers Terminal, waehrend Diktat schon als Dienst laeuft: Kommt die gewuenschte Version, laeuft danach genau ein Diktat, und das als Dienst?
# NACH=vNN ist die neue Version. Nur fuer frische Test-Macs.
D=~/Library/Application\ Support/Diktat; T="/Library/Application Support/com.apple.TCC/TCC.db"; L="gui/$(id -u)/de.skael.diktat"; schlecht=0; mkdir -p /tmp/bilder "$D"; sw_vers -productVersion
c="dk_$(printf 'P%.0s' $(seq 43))"; echo "$c" > "$D/openrouter.key"; defaults write de.skael.diktat eingerichtet -bool true
for r in "$T|Accessibility" "$HOME$T|Microphone"; do IFS='|' read -r db was <<< "$r"
  sudo sqlite3 "$db" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags,last_modified) values ('kTCCService$was','de.skael.diktat',0,2,4,1,'UNUSED',0,strftime('%s','now'))"; done; sudo killall tccd; killall tccd; sleep 1
steht() { /usr/libexec/PlistBuddy -c 'Print CFBundleVersion' /Applications/Diktat.app/Contents/Info.plist; }
dienst() { launchctl print "$L" 2>/dev/null | awk '/^\tpid = /{print $3}'; }
# 20 s, weil macOS einen Dienst nur dann sofort neu startet, wenn er laenger als 10 s lief. Vorher faellt der Fehler nicht auf.
open -g /Applications/Diktat.app; for _ in $(seq 40); do [ -n "$(dienst)" ] && break; sleep 1; done; sleep 20; echo "vorher: Version $(steht), laeuft $(pgrep -x Diktat | tr '\n' ' '), Dienst $(dienst)"
# Liegt hier ein los.probe, wird das geprueft, bevor es auf die Seite geht.
{ cat "$(dirname "$0")/los.probe" 2>/dev/null || curl -fsSL https://diktat.skael.de/los; } | sed "s#latest/download#download/$NACH#" | sh || { echo "FEHLER: Zeile endet mit Fehler"; schlecht=1; }
for s in 5 30 40; do sleep $s; echo "nach weiteren $s s: Version $(steht), laeuft $(pgrep -x Diktat | tr '\n' ' '), Dienst $(dienst)"; done; screencapture -x /tmp/bilder/danach.png
# Die Datei genuegt nicht: Am 31.12.2026 lag die neue Version da, und im Speicher lief weiter die alte.
P=$(pgrep -x Diktat); neu=$(stat -f %i /Applications/Diktat.app/Contents/MacOS/Diktat); [ "$(lsof -p "${P%% *}" 2>/dev/null | awk '/txt/ && /MacOS\/Diktat/ {print $8}')" = "$neu" ] && echo "ok: im Speicher laeuft die neue" || { echo "FEHLER: im Speicher laeuft noch die alte"; schlecht=1; }
[ "v$(steht)" = "$NACH" ] && [ "$(echo $P | wc -w | tr -d ' ')" = 1 ] && echo "ok: $NACH laeuft, genau einmal" || { echo "FEHLER: Version $(steht), laeuft: $P"; schlecht=1; }
# Auf macOS 27 fehlt hier die Mikrofon-Freigabe, darum steht das Einrichten offen und Diktat wird noch kein Dienst.
grep -q "beginnt bei microphone" "$D/diktat.log" || { [ -n "$P" ] && [ "$P" = "$(dienst)" ] && echo "ok: als Dienst" || { echo "FEHLER: nicht als Dienst"; schlecht=1; }; }
[ "$(cat "$D/openrouter.key")" = "$c" ] && echo "ok: Zugang noch da" || { echo "FEHLER: Zugang weg"; schlecht=1; }
/usr/bin/pgrep -x CoreServicesUIAgent >/dev/null && osascript -e 'tell application "System Events" to get name of every window of process "CoreServicesUIAgent"'
grep -E "gestartet|Autostart|Einrichten" "$D/diktat.log" | tail -8; exit $schlecht
