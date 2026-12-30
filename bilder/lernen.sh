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
done; exit $schlecht
