#!/bin/bash
# Verbessert jemand nach dem Einfuegen einen Namen, merkt sich Diktat die Schreibweise. In TextEdit und Chrome. Nur fuer frische Test-Macs.
O=/tmp/bilder; mkdir -p $O; schlecht=0; T="/Library/Application Support/com.apple.TCC/TCC.db"; t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
sudo sqlite3 "$T" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags,last_modified) values ('kTCCServiceAccessibility','de.skael.diktat',0,2,4,1,'UNUSED',0,strftime('%s','now'))"; sudo killall tccd; sleep 1
W="$HOME/Library/Application Support/Diktat/woerter.txt"; mkdir -p "${W%/*}"; echo Skael > "$W"
printf '<meta charset=utf-8><title>l</title><textarea id=f style="width:90%%;height:200px"></textarea><script>f.focus()</script>' > /tmp/l.html; : > /tmp/l.txt
xattr -dr com.apple.quarantine "/Applications/Google Chrome.app"
for wo in TextEdit "Google Chrome"; do
  [ "$wo" = TextEdit ] && { t 30 open -a TextEdit /tmp/l.txt; wort="Next Go:NXTGO"; } || { t 30 open -a "$wo" --args --no-first-run --no-default-browser-check file:///tmp/l.html; wort="Schmitt Board:Schmidt Board"; }; sleep 6
  # Diktieren, dann wie ein Mensch: mit der Tastatur zurueck, das Falsche markieren, richtig tippen, weiterschreiben.
  t 60 /Applications/Diktat.app/Contents/MacOS/Diktat --lernen "Bitte schick das heute noch an ${wort%:*}" "${wort#*:}" $(printf %s "${wort%:*}" | wc -c) | sed 's/^/   /'
  screencapture -x "$O/${wo// /}.png"; grep -qx "${wort%:*} = ${wort#*:}" "$W" && echo "ok: $wo" || { schlecht=1; echo "FEHLER: $wo"; sed 's/^/   /' "$W"; }; pkill -9 -x "$wo"
done
# Ein langes Diktat bekommt Absaetze, wo mehrere Zeilen hineingehen, auch in Chat-Feldern (contenteditable). Im Terminal bleibt es eine Zeile, sonst schickt der Umbruch einen Befehl ab.
S="Das hier ist ein ganz normaler Satz mit genau zehn Wörtern."; L="$S $S $S $S Und dann kommt etwas Neues dran. $S $S"
printf '<meta charset=utf-8><title>c</title><div id=f contenteditable role=textbox aria-multiline=true style="height:300px"></div><script>f.focus()</script>' > /tmp/c.html
for wo in "TextEdit:/tmp/a.txt:ja" "Google Chrome:/tmp/l.html:ja" "Google Chrome:/tmp/c.html:ja" "Terminal::nein"; do
  IFS=: read -r app datei soll <<< "$wo"; [ -z "$datei" ] || [ -e "$datei" ] || : > "$datei"; pbcopy < /dev/null
  if [ "$app" = "Google Chrome" ]; then t 30 open -a "$app" --args --no-first-run --no-default-browser-check "file://$datei"; else t 30 open -a "$app" $datei; fi; sleep 7
  t 40 /Applications/Diktat.app/Contents/MacOS/Diktat --absatz "$L" | sed 's/^/   /'; sleep 1
  [ "$(pbpaste | grep -c '^Und dann kommt')" = 1 ] && ist=ja || ist=nein; n=${app// /}${datei##*/}; screencapture -x "$O/absatz-$n.png"
  [ $ist = $soll ] && echo "ok: Absatz in $app $datei: $ist" || { schlecht=1; echo "FEHLER: Absatz in $app $datei: $ist statt $soll"; }; pkill -9 -x "$app"
done; exit $schlecht
