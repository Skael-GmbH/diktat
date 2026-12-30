#!/bin/bash
# Steht zwischen zwei Diktaten ein Leerzeichen, und nur dort? In TextEdit, Chrome und Terminal. Nur fuer frische Test-Macs.
O=/tmp/bilder; mkdir -p $O; schlecht=0; T="/Library/Application Support/com.apple.TCC/TCC.db"; t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
sudo sqlite3 "$T" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags,last_modified) values ('kTCCServiceAccessibility','de.skael.diktat',0,2,4,1,'UNUSED',0,strftime('%s','now'))"; sudo killall tccd; sleep 1
fuege() { t 40 /Applications/Diktat.app/Contents/MacOS/Diktat --einfuegen "$@" | sed 's/^/   /'; }
soll() { screencapture -x "$O/$1.png"; [ "$2" = "$3" ] && echo "ok: $1" || { schlecht=1; echo "FEHLER: $1"; printf '%s\n' "ist:  $2" "soll: $3" | sed 's/^/   /'; }; }
SATZ=$'Erster Satz. Zweiter Satz. Dritter.\nNach dem Umbruch.a Nach Getipptem.'
folge=("Erster Satz." "Zweiter Satz." "Dritter." "#36" "Nach dem Umbruch." "#0" "Nach Getipptem.")
# Nur ueber „System Events“: Die Programme selbst zu steuern, fragt macOS erst nach und wartet dann ewig.
sicht() { t 10 osascript -e "tell application \"System Events\" to tell process \"$1\" to get $2"; }
: > /tmp/leer.txt; t 30 open -a TextEdit /tmp/leer.txt; sleep 4; fuege "${folge[@]}"
soll TextEdit "$(sicht TextEdit 'value of text area 1 of scroll area 1 of window 1')" "$SATZ"; pkill -9 -x TextEdit
# Eine App, die gerade haengt, holt sich den ersten Text erst, wenn der zweite schon fertig ist. Trotzdem muessen beide ankommen.
: > /tmp/traege.txt; t 30 open -a TextEdit /tmp/traege.txt; sleep 4; pid=$(pgrep -x TextEdit); pbcopy < /dev/null; kill -STOP $pid
( for i in $(seq 200); do [ "$(pbpaste)" = "Eins." ] && break; sleep 0.05; done; sleep 0.8; kill -CONT $pid ) & fuege "Eins." "Zwei."; sleep 2
soll traege "$(sicht TextEdit 'value of text area 1 of scroll area 1 of window 1' | tr -d ' ')" "Eins.Zwei."; kill -CONT $pid; pkill -9 -x TextEdit
xattr -dr com.apple.quarantine "/Applications/Google Chrome.app"    # sonst fragt macOS vor dem ersten Start
# Nach Getipptem kein Leerzeichen: Was in Chrome vor dem Cursor steht, ist nicht verlaesslich. kalt: Es verraet noch gar nichts ueber seine Felder.
for art in kalt textarea editor; do
  [ $art != editor ] && feld='<textarea id=f style="width:90%;height:200px"></textarea>' lies='f.value' || { feld='<div id=f contenteditable style="min-height:200px;border:1px solid"></div>' lies='f.innerText'; }
  printf '<meta charset=utf-8><title>leer</title>%s<script>const f=document.getElementById("f");f.focus();f.oninput=()=>document.title=%s.replace(/\\n+/g,"|").replace(/\\u00a0/g,"~")</script>' "$feld" "$lies" > /tmp/$art.html
  pkill -9 -x "Google Chrome"; sleep 1; t 30 open -a "Google Chrome" --args --no-first-run --no-default-browser-check --hide-crash-restore-bubble file:///tmp/$art.html; sleep 6; [ $art = kalt ] && fuege kalt "Erster Satz." "Zweiter Satz." "#36" "Umbruch." "Weiter." || fuege "${folge[@]}"
  [ $art = kalt ] && wie="Erster Satz. Zweiter Satz.|Umbruch. Weiter." || wie="${SATZ/$'\n'/|}"; wie="${wie/a Nach/aNach}"; soll "Chrome-$art" "$(sicht "Google Chrome" 'name of window 1' | tr '~' ' ' | sed 's/ - Google Chrome.*//')" "$wie"; done
rm -f /tmp/x; pkill -9 -x "Google Chrome"; echo 'cat > /tmp/x' > /tmp/x.command; chmod +x /tmp/x.command; t 30 open -a Terminal /tmp/x.command; sleep 5; fuege "Erster Satz." "Zweiter Satz." "#36" "Neue Zeile." "Und weiter." "#36"
soll Terminal "$(cat /tmp/x)" $'Erster Satz. Zweiter Satz.\nNeue Zeile. Und weiter.'
exit $schlecht
