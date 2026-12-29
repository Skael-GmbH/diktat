#!/bin/bash
# Steht zwischen zwei Diktaten ein Leerzeichen, und nur dort? In TextEdit, Chrome und Terminal. Nur fuer frische Test-Macs.
O=/tmp/bilder; mkdir -p $O; schlecht=0; T="/Library/Application Support/com.apple.TCC/TCC.db"; t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
sudo sqlite3 "$T" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags,last_modified) values ('kTCCServiceAccessibility','de.skael.diktat',0,2,4,1,'UNUSED',0,strftime('%s','now'))"; sudo killall tccd; sleep 1
fuege() { t 40 /Applications/Diktat.app/Contents/MacOS/Diktat --einfuegen "$@" | sed 's/^/   /'; }
soll() { screencapture -x "$O/$1.png"; [ "$2" = "$3" ] && echo "ok: $1" || { schlecht=1; echo "FEHLER: $1"; printf '%s\n' "ist:  $2" "soll: $3" | sed 's/^/   /'; }; }
SATZ=$'Erster Satz. Zweiter Satz. Dritter.\nNach dem Umbruch.a Nach Getipptem.'
folge=("Erster Satz." "Zweiter Satz." "Dritter." "#36" "Nach dem Umbruch." "#0" "Nach Getipptem.")
osascript -e 'tell application "TextEdit"' -e activate -e 'make new document' -e 'end tell' >/dev/null; sleep 3; fuege "${folge[@]}"
soll TextEdit "$(osascript -e 'tell application "TextEdit" to get text of document 1')" "$SATZ"; osascript -e 'tell application "TextEdit" to quit saving no' &
for art in textarea editor; do
  [ $art = textarea ] && feld='<textarea id=f style="width:90%;height:200px"></textarea>' lies='f.value' || { feld='<div id=f contenteditable style="min-height:200px;border:1px solid"></div>' lies='f.innerText'; }
  printf '<meta charset=utf-8><title>leer</title>%s<script>const f=document.getElementById("f");f.focus();f.oninput=()=>document.title=%s.replace(/\\n+/g,"|").replace(/\\u00a0/g,"~")</script>' "$feld" "$lies" > /tmp/$art.html
  open -a "Google Chrome" --args --no-first-run --no-default-browser-check --force-renderer-accessibility; sleep 4; open -a "Google Chrome" /tmp/$art.html; sleep 4; fuege "${folge[@]}"
  soll "Chrome-$art" "$(osascript -e 'tell application "Google Chrome" to get title of active tab of front window' | tr '~' ' ')" "${SATZ/$'\n'/|}"; done
rm -f /tmp/x; osascript -e 'tell application "Terminal"' -e activate -e 'do script "cat > /tmp/x"' -e 'end tell' >/dev/null; sleep 4; fuege "Erster Satz." "Zweiter Satz." "#36" "Neue Zeile." "Und weiter." "#36"
soll Terminal "$(cat /tmp/x)" $'Erster Satz. Zweiter Satz.\nNeue Zeile. Und weiter.'
exit $schlecht
