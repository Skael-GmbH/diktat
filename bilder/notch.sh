#!/bin/bash
# Geht die Notch nach jeder Art Screenshot noch mit der Maus auf, ohne Fn? Und wie sieht ein Verlauf mit Bildern bei fester Bildlaufleiste aus?
# Nur fuer frische Test-Macs: aendert Freigaben.
O=/tmp/bilder; mkdir -p $O; H="$(cd "$(dirname "$0")" && pwd)"; D=~/Library/Application\ Support/Diktat; T="/Library/Application Support/com.apple.TCC/TCC.db"; schlecht=0; ART=$1
t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
sw_vers -productVersion; t 90 swiftc -O "$H/fenster.swift" -o /tmp/fenster 2>&1 | grep error; [ -x /tmp/fenster ] || { echo "FEHLER: Hilfsprogramm fehlt"; exit 1; }
darf() { sudo sqlite3 "$1" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags,last_modified) values ('$2','de.skael.diktat',0,2,4,1,'UNUSED',0,strftime('%s','now'))"; }
mkdir -p "$D/Zwischenablage"; echo "dk_$(printf 'P%.0s' $(seq 43))" > "$D/openrouter.key"
darf "$T" kTCCServiceAccessibility; darf "$HOME$T" kTCCServiceMicrophone; sudo killall tccd; killall tccd; sleep 1
defaults write de.skael.diktat eingerichtet -bool true
[ "$1" = einrichten ] && { defaults delete de.skael.diktat eingerichtet; sudo sqlite3 "$T" "delete from access where client='de.skael.diktat'"; sudo killall tccd; sleep 1; }
defaults write -g AppleShowScrollBars Always
[ "$1" = neu ] || { darf "$HOME$T" kTCCServiceSystemPolicyDesktopFolder; sudo killall tccd; killall tccd; sleep 1; defaults write de.skael.diktat kopiertesErklaert -bool true; }
echo "Probe Text aus der Zwischenablage" | pbcopy
t 20 open -g /Applications/Diktat.app; sleep 5; tail -3 "$D/diktat.log"
if [ "$1" != einrichten ] && [ "$1" != zweit ] && /tmp/fenster liste | grep -q "Diktat einrichten"; then    # zweit: mit offenem Fenster
  t 10 /tmp/fenster ax de.skael.diktat "Mikrofon erlauben" druecken; sleep 2.5; for p in UserNotificationCenter universalAccessAuthWarn CoreServicesUIAgent; do t 10 /tmp/fenster ax $p '^(Allow|Erlauben|OK)$' druecken; done; sleep 2; t 10 screencapture -x $O/mikrofon.png
  set -- "$1" $(/tmp/fenster liste | grep "Diktat einrichten" | awk -F'|' '{split($3, a, " "); print a[2] + 14, a[3] + 14}'); [ -n "$2" ] && /tmp/fenster klick $2 $3; sleep 4; tail -3 "$D/diktat.log"; fi
B=$(osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSScreen.screens.js[0].frame.size.width')
hoehe() { /tmp/fenster liste | grep Diktat | awk -F'|' '{split($3, a, " "); if (a[1] > 20) print a[5]}' | sort -n | tail -1; }
weg() { /tmp/fenster maus $((B / 2)) 600; sleep 1.2; }; hin() { /tmp/fenster maus $((B / 2)) 0; sleep 1.2; }
bild() { t 10 screencapture -x "$O/$1.png"; }
taste() { t 10 osascript -e "tell application \"System Events\" to $1"; }
# auf <Name>: Geht die Notch auf und wieder zu? Wenn nicht: Hilft Fn?
auf() { weg; zu=$(hoehe); hin; offen=$(hoehe)
  # Nach dem ersten Screenshot braucht macOS 27 auf den Test-Macs einmal bis zu 2 s: spaet ist nicht zu
  [ "${offen:-0}" -gt $((${zu:-0} + 60)) ] || { sleep 3; offen=$(hoehe); echo "   $1: erst nach mehr als 1,2 s"; }; bild "$1"
  if [ "${offen:-0}" -gt $((${zu:-0} + 60)) ]; then weg; echo "ok: $1 ($zu -> $offen -> $(hoehe))"; return; fi
  schlecht=1; echo "FEHLER: $1, bleibt zu (${zu:-weg} -> ${offen:-weg})"; /tmp/fenster unter; set -- "$1" $(/tmp/fenster unter | awk '/Maus/{print $2, $3}')
  /tmp/fenster maus $(($2 + 25)) $3; /tmp/fenster maus $(($2 - 25)) $3; sleep 1.2; echo "   Maus in der Notch bewegt: $(hoehe)"
  weg; hin; echo "   noch einmal hin: $(hoehe)"; weg; sleep 6; hin; echo "   nach 6 s noch einmal hin: $(hoehe)"; bild "$1-spaeter"
  weg; /tmp/fenster fn .1; sleep 2; hin; echo "   nach Fn: $(hoehe)"; bild "$1-nach-fn"; weg; [ "$ART" != zweit ] || { tail -5 "$D/diktat.log"; exit 1; }; }    # danach steht die Frage nach dem Mikrofon davor
zeig() { echo "   $1: $(pgrep -x Diktat | tr '\n' ' ')Dienst: $(launchctl print "gui/$(id -u)/de.skael.diktat" 2>/dev/null | awk '/^\tpid = /{print $3}')"; lsappinfo list | grep -A6 '"Diktat"' | tr -s ' \t\n' ' ' | cut -c1-200 | sed 's/^/   ls: /'; echo; }
# offen <Name> <mal>: Laesst sich das laufende Diktat oeffnen, wie per Doppelklick? Alle 5 Sekunden ein Versuch
offen() { f=0; for i in $(seq "$2"); do e=$(t 15 open /Applications/Diktat.app 2>&1) || { f=$((f + 1)); echo "   $1, Versuch $i: $(echo "$e" | tail -1 | cut -c1-120)"; }; sleep 5; done; [ $f = 0 ] && echo "ok: $1 geoeffnet" || { echo "FEHLER: $1, $f von $2 mal"; schlecht=1; }; }
hinweis() { for i in $(seq 25); do [ "$(defaults read de.skael.diktat autostartErklaert 2>/dev/null)" = 1 ] && { sleep 1; return 0; }; sleep 2; done; return 1; }    # steht erst, wenn der Hinweis kommt
# Mitte der Notch: Ein zweiter Bildschirm kann den ersten breiter machen, dann stimmt B nicht mehr
mitte() { m=$(/tmp/fenster liste | grep Diktat | awk -F'|' '{split($3, a, " "); if (a[1] > 20 && a[5] < 200) print int(a[2] + a[4] / 2)}' | head -1); echo ${m:-$((B / 2 - 1))}; }
# Solange eine Meldung steht, muss die Notch auch aufgehen, wenn die Maus in der Reihe ueber dem Bildschirmrand liegt
am_rand() { /tmp/fenster maus 100 700; sleep 1.2; z=$(hoehe); /tmp/fenster maus $(mitte) -1; sleep 1.5; h=$(hoehe); bild "$1"; echo "   $1: $z -> $h,$(/tmp/fenster unter | head -1)"; [ "${z:-0}" -gt 40 ] && [ "${h:-0}" -gt 150 ]; }
if [ "$1" = rand ]; then    # erst das Release, dann der Stand aus dem Repo, hier gebaut: so laesst sich eine Korrektur ohne neues Release pruefen
  clang -fno-objc-arc -w -framework Cocoa "$H/zweit.m" -o /tmp/zweit || exit 1
  # Nach dem Start steht erst eine andere Meldung: einmal ansehen, dann kommt der Hinweis. Einmal mit einem Bildschirm, einmal mit zweien.
  probe() { gut=0; for b in allein zwei; do Z=; [ $b = zwei ] && { /tmp/zweit 1920 1080 90 rechts & Z=$!; sleep 5; }
      /tmp/fenster maus 100 700; defaults delete de.skael.diktat autostartErklaert 2>/dev/null; launchctl kickstart -k "gui/$(id -u)/de.skael.diktat"; sleep 7; /tmp/fenster maus $(mitte) 0; sleep 1.5; /tmp/fenster maus 100 700; sleep 1.5
      hinweis || echo "   $1-$b: Hinweis kam nicht"; am_rand "$1-$b" && gut=$((gut + 1)) || echo "   $1-$b: bleibt zu"
      sleep 1.5; echo "   $1-$b, 1,5 s spaeter: $(hoehe)"; [ -z "$Z" ] || { kill $Z; sleep 3; }; done; [ $gut = 2 ]; }
  probe Release
  cd "$H/.."; ./build.sh > /tmp/bau.txt 2>&1 || { tail -20 /tmp/bau.txt; exit 1; }; t 40 .build/Diktat --test > /tmp/test.txt 2>&1 && echo "ok: Selbsttest" || { echo "FEHLER: Selbsttest"; tail -5 /tmp/test.txt; schlecht=1; }
  X=/Applications/Diktat.app; rm "$X/Contents/MacOS/Diktat"; cp .build/Diktat "$X/Contents/MacOS/"; codesign --force --options runtime --entitlements Paket/Diktat.entitlements --sign - --identifier de.skael.diktat "$X" || exit 1
  probe Repo && echo "ok: Maus am Rand oeffnet trotz Meldung" || { echo "FEHLER: Maus am Rand oeffnet nicht"; schlecht=1; }; auf danach
  tail -6 "$D/diktat.log"; exit $schlecht
fi
if [ "$1" = einrichten ]; then    # Wie beim ersten Mal: Fenster offen, Bedienungshilfen kommen zuletzt dazu, Fenster zu, Uebergabe an den Dienst
  zeig "Einrichten offen"; bild einrichten; darf "$T" kTCCServiceAccessibility; sudo killall tccd; sleep 1
  osascript -l JavaScript -e 'ObjC.import("Foundation"); $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately("com.apple.accessibility.api", $(), $(), true)'; sleep 4; bild einrichten-fertig
  set -- $(/tmp/fenster liste | grep "Diktat einrichten" | awk -F'|' '{split($3, a, " "); print a[2] + 14, a[3] + 14}'); /tmp/fenster klick $1 $2; /tmp/fenster maus $((B / 2)) 0
  # Wer das Fenster schliesst und gleich zur Notch faehrt, liegt mit der Maus schon dort, wenn der Dienst uebernimmt.
  sleep 14; /tmp/fenster liste | grep -q "Diktat einrichten" && { echo "FEHLER: Fenster noch offen"; schlecht=1; }; zeig "Dienst uebernommen"; bild e1-Maus-lag-schon-dort
  h=$(hoehe); echo "   Maus lag schon dort: $h"; /tmp/fenster maus $((B / 2 + 40)) 1; sleep 1.2; h2=$(hoehe); echo "   in der Notch bewegt: $h2"
  [ "${h2:-0}" -gt 150 ] && echo "ok: Notch offen, obwohl die Maus schon dort lag" || { echo "FEHLER: Notch bleibt zu, wenn die Maus schon dort lag"; schlecht=1; /tmp/fenster fn .1; sleep 2; echo "   nach Fn: $(hoehe)"; }
  auf e2-Dienst; offen "Nach dem Einrichten" 4; auf e3-nach-dem-Oeffnen
  tail -12 "$D/diktat.log"; exit $schlecht
fi
if [ "$1" = update ]; then    # Kommt Diktat nach einem Update von selbst wieder? Mit dem echten Weg der alten Version, nur GitHub ist hier ein eigener Server.
  N=${NACH#v}; L="gui/$(id -u)/de.skael.diktat"; W=/tmp/netz; R=$W/Skael-GmbH/diktat/releases; mkdir -p $R/latest/download $R/download/v$N; cp /tmp/nach/Diktat.zip $R/download/v$N/; echo $N > $R/latest/download/version.txt
  openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout /tmp/k.pem -out /tmp/c.pem -subj /CN=github.com -addext subjectAltName=DNS:github.com -addext extendedKeyUsage=serverAuth 2>/dev/null
  sudo security authorizationdb write com.apple.trust-settings.admin allow 2>/dev/null; t 20 sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain /tmp/c.pem || { echo "FEHLER: Zertifikat"; exit 1; }
  printf 'import http.server,ssl,os\nos.chdir("/tmp/netz")\ns=http.server.ThreadingHTTPServer(("127.0.0.1",443),http.server.SimpleHTTPRequestHandler)\nc=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER);c.load_cert_chain("/tmp/c.pem","/tmp/k.pem")\ns.socket=c.wrap_socket(s.socket,server_side=True)\ns.serve_forever()\n' > /tmp/netz.py
  sudo python3 /tmp/netz.py > /tmp/netz.log 2>&1 & sleep 2; echo "127.0.0.1 github.com" | sudo tee -a /etc/hosts >/dev/null; sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder; echo "   Server sagt: $(t 10 curl -fsS https://github.com/Skael-GmbH/diktat/releases/latest/download/version.txt)"
  [ -n "$OHNE_DIENST" ] || sleep 6; csrutil status | sed "s/^/   /"; zeig "vorher"; steht() { /usr/libexec/PlistBuddy -c 'Print CFBundleVersion' /Applications/Diktat.app/Contents/Info.plist; }; echo "   Version $(steht) -> $N"
  # Mit Systemschutz schiesst macOS die neue Version ab, wenn sie ueber SMAppService startet: Der ist auf das alte Programm festgelegt. Test-Macs
  # haben den Schutz nicht, darum hier nachgestellt. Eine Startdatei im Benutzerordner ist davon frei, das zeigt ein Mac mit Schutz und sechs Updates.
  ( gut=" "; while :; do [ "$(steht)" = "$N" ] && for p in $(pgrep -x Diktat); do case "$gut" in *" $p "*) continue;; esac
      case "$(ps -Eww -o command= -p $p)" in *XPC_SERVICE_NAME=de.skael.diktat*) launchctl print "$L" | grep -q "path = $HOME/Library/LaunchAgents/" && gut="$gut$p " || { kill -9 $p; echo x >> /tmp/abgeschossen; };; ?*) gut="$gut$p ";; esac; done; sleep .05; done ) 2>/dev/null &
  if [ -n "$KNOPF" ]; then    # „Jetzt aktualisieren“, und solange bewegt jemand die Maus: Von selbst kaeme das Update so nie.
    /tmp/fenster maus $(mitte) 0; sleep 3; t 15 /tmp/fenster ax de.skael.diktat "Zugang und Hilfe" druecken & sleep 2; bild knopf-menue
    t 10 osascript -e 'tell application "System Events"' -e 'keystroke "jetzt"' -e 'delay 0.5' -e 'key code 36' -e 'end tell'; gedrueckt=$SECONDS; echo "   $(date +%T) gedrueckt"; sleep 1.5; bild knopf-laedt
    ( while [ "$(steht)" != "$N" ]; do /tmp/fenster maus 300 600; sleep 2; /tmp/fenster maus 400 600; sleep 2; done ) & fi
  weg=0; da=0; ende=$((SECONDS + 330)); while [ $SECONDS -lt $ende ]; do
    if [ "$(steht)" = "$N" ]; then [ -n "$seit" ] || { seit=$SECONDS; echo "   $(date +%T) neue Version liegt da"; [ -z "$KNOPF" ] || { [ $((seit - gedrueckt)) -lt 90 ] && echo "ok: per Knopf nach $((seit - gedrueckt)) s" || { echo "FEHLER: per Knopf erst nach $((seit - gedrueckt)) s"; schlecht=1; }; }; }
      if pgrep -x Diktat >/dev/null; then da=$((da + 1)); [ $da = 1 ] && echo "   $(date +%T) laeuft wieder, $((SECONDS - seit)) s danach"; else weg=$((weg + 1)); fi
      [ $((SECONDS - seit)) -gt 60 ] && break; fi; sleep 1; done
  [ -n "$seit" ] || { echo "FEHLER: Update kam nicht"; tail -8 "$D/diktat.log"; cat /tmp/netz.log | tail -5; exit 1; }
  bild eine-Minute-danach; zeig "eine Minute nach dem Update"; echo "   weg: $weg s, als Dienst abgeschossen: $(cat /tmp/abgeschossen 2>/dev/null | wc -l | tr -d " ") mal"; launchctl print "$L" | grep -E "path =|state =|runs|last exit|needs|LWCR" | head -8 | sed "s,^[[:space:]]*,   ,"; ls -t ~/Library/Logs/DiagnosticReports | grep -i diktat | head -3
  P=$(pgrep -x Diktat); [ "$(echo $P | wc -w | tr -d ' ')" = 1 ] && [ $weg -lt 15 ] && echo "ok: nach dem Update wieder da" || { echo "FEHLER: nach dem Update nicht da ($P, $weg s weg)"; schlecht=1; }
  [ -n "$P" ] && [ "$P" = "$(launchctl print "$L" | awk '/^\tpid = /{print $3}')" ] && echo "ok: laeuft als Dienst" || { echo "FEHLER: laeuft nicht als Dienst"; schlecht=1; }
  # Der Hinweis kommt 20 s nach dem Start, sobald die Notch frei ist: erst die andere Meldung wegsehen, dann warten. Das Oeffnen unten naehme ihn sonst weg.
  echo "   Hinweis schon vor dem Absturz: $(defaults read de.skael.diktat autostartErklaert 2>/dev/null || echo nein)"; defaults delete de.skael.diktat autostartErklaert 2>/dev/null
  pkill -9 -x Diktat; sleep 14; pgrep -x Diktat >/dev/null && echo "ok: nach einem Absturz wieder da" || { echo "FEHLER: nach einem Absturz weg"; schlecht=1; }
  /tmp/fenster maus $(mitte) 0; sleep 1.5; /tmp/fenster maus 100 700; sleep 1.5
  hinweis && echo "ok: Hinweis zum Autostart kam" || { echo "FEHLER: Hinweis zum Autostart kam nicht"; schlecht=1; }
  am_rand hinweis-Maus-am-Rand && echo "ok: Maus am Rand oeffnet trotz Meldung" || { echo "FEHLER: Maus am Rand oeffnet nicht, solange eine Meldung steht"; schlecht=1; }
  offen "Nach dem Update" 2; auf nach-dem-Update
  tail -14 "$D/diktat.log"; exit $schlecht
fi
auf 0-vorher
if [ "$1" = tempo ]; then    # Wie schnell geht die Notch auf, vor und nach einem Screenshot, und was tut die App dabei?
  mess() { weg; echo "$1: $(/tmp/fenster dauer $((B / 2))) ms"; }
  for i in 1 2 3 4 5; do mess "TEMPO Ruhe"; done
  for i in 1 2 3 4 5 6 7 8; do weg; taste 'key code 20 using {command down, shift down}'; [ $i = 3 ] && { sample Diktat 5 -file /tmp/bilder/probe.txt >/dev/null 2>&1 & }; sleep "$((i % 4))"
    mess "TEMPO $((i % 4)) s nach Screenshot"; mess "TEMPO gleich noch einmal"; done
  for i in 1 2 3; do mess "TEMPO Ruhe danach"; done; uptime; ps -Ao pcpu,comm -r | head -6
  exit 0
fi
if [ "$1" = versuch ]; then    # Welche Art zu starten macht Diktat fuer „Oeffnen“ unerreichbar?
  L=de.skael.diktat; G="gui/$(id -u)"; mkdir -p ~/Library/LaunchAgents
  geht() { sleep 4; for i in 1 2; do e=$(t 15 open /Applications/Diktat.app 2>&1); r=$?; sleep 1; done; [ $r = 0 ] && r=erreichbar || r="-600"; echo "ERGEBNIS $1: $r, Prozess $(pgrep -x Diktat | tr '\n' ' ')"; lsappinfo info -only bundleid,pid,ApplicationType,LSLaunchedByLaunchServices,parentasn,launchedInQuarantine,session "$(lsappinfo find bundleid=$L | head -1)" | tr '\n' ' '; echo; }
  leer() { launchctl bootout "$G/$1" 2>/dev/null; pkill -x Diktat; sleep 2; pkill -9 -x Diktat; sleep 1; rm -f ~/Library/LaunchAgents/$1.plist; }
  plist() { cat > ~/Library/LaunchAgents/$1.plist <<X
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Label</key><string>$1</string><key>ProgramArguments</key><array>$2</array><key>RunAtLoad</key><true/>$3</dict></plist>
X
    launchctl bootstrap "$G" ~/Library/LaunchAgents/$1.plist; }
  P="<string>/Applications/Diktat.app/Contents/MacOS/Diktat</string>"; I="<key>ProcessType</key><string>Interactive</string><key>LimitLoadToSessionType</key><string>Aqua</string>"
  sleep 3; geht "SMAppService, nach Uebergabe"; launchctl print "$G/$L" | grep -E "session|spawn type|domain|asid|program|type" | head -12
  pkill -9 -x Diktat; sleep 11; geht "SMAppService, nach Absturz allein gestartet"
  leer $L; plist $L "$P" "$I"; geht "eigene plist, gleicher Name"; leer $L
  plist $L "$P" ""; geht "eigene plist, gleicher Name, ohne ProcessType"; leer $L
  plist $L.start "$P" "$I"; geht "eigene plist, anderer Name"; leer $L.start
  touch ~/Library/LaunchAgents/$L.plist; /Applications/Diktat.app/Contents/MacOS/Diktat & geht "aus der Shell gestartet"; leer $L
  touch ~/Library/LaunchAgents/$L.plist; t 15 open -g /Applications/Diktat.app; geht "mit open gestartet, ohne Dienst"; leer $L
  plist $L.start "<string>/usr/bin/open</string><string>-W</string><string>-g</string><string>/Applications/Diktat.app</string>" "$I"; geht "Dienst ruft open auf"; leer $L.start
  exit 0
fi
if [ "$1" = dienst ]; then
  sleep 8; zeig "Erster Start"; offen "Erster Start" 2
  for n in 1 2; do osascript -e 'tell application id "de.skael.diktat" to quit'; sleep 2; zeig "beendet"; t 15 open /Applications/Diktat.app; sleep 14; zeig "wieder geoeffnet $n"; auf "$n-wieder-geoeffnet"; offen "Wieder geoeffnet $n" 4; zeig "danach"; auf "$n-danach"; done
  # Schalter „Mit dem Mac starten“: Aus laesst Diktat laufen und bleibt auch nach dem Oeffnen aus, An richtet es wieder ein
  P=~/Library/LaunchAgents/de.skael.diktat.plist; X=/Applications/Diktat.app/Contents/MacOS/Diktat; pruef() { [ "$2" = "$3" ] && echo "ok: $1" || { echo "FEHLER: $1 (Datei $2, soll $3)"; schlecht=1; }; }; da() { [ -f $P ] && echo da || echo weg; }
  pruef "Startdatei angelegt" $(da) da; vor=$(pgrep -x Diktat | head -1); t 20 $X --autostart aus; pruef "ausgeschaltet" $(da) weg; pruef "laeuft dabei weiter" "$(pgrep -x Diktat | head -1)" "$vor"
  launchctl bootout "gui/$(id -u)/de.skael.diktat"; sleep 2; pgrep -x Diktat >/dev/null && { echo "FEHLER: laeuft nach der Abmeldung"; schlecht=1; }; t 15 open -g /Applications/Diktat.app; sleep 9; pruef "bleibt nach dem Oeffnen aus" $(da) weg; zeig "Autostart aus"
  t 20 $X --autostart an; sleep 2; pruef "wieder eingeschaltet" $(da) da; zeig "Autostart an"; pruef "laeuft wieder als Dienst" "$(pgrep -x Diktat)" "$(launchctl print "gui/$(id -u)/de.skael.diktat" | awk '/^\tpid = /{print $3}')"
  tail -12 "$D/diktat.log"; exit $schlecht
fi
if [ "$1" = zweit ] || [ "$1" = schuss ]; then
  clang -fno-objc-arc -w -framework Cocoa "$H/zweit.m" -o /tmp/zweit || exit 1
  # Wo wartet die Notch? Die Mitte ihres kleinen Fensters, sonst sucht der Test auf dem falschen Bildschirm.
  hin() { p=$(/tmp/fenster liste | grep Diktat | awk -F'|' '{split($3, a, " "); if (a[1] > 20 && a[5] < 200) print int(a[2] + a[4] / 2), a[3]}' | head -1); /tmp/fenster maus ${p:-$((B / 2)) 0}; sleep 1.2; }
  weg() { /tmp/fenster maus 100 700; sleep 1.2; }    # auch auf dem kleinen Bildschirm neben der offenen Notch
  if [ "$1" = schuss ]; then    # viele Screenshots mit zwei Bildschirmen; die Maus ist mal woanders, mal in der offenen Notch, mal gerade unterwegs
    t 30 /Applications/Diktat.app/Contents/MacOS/Diktat --notch || schlecht=1
    /tmp/zweit 1920 1080 240 rechts > /tmp/z.txt & sleep 5; cat /tmp/z.txt; auf angesteckt
    for i in $(seq 12); do case $((i % 3)) in
      0) weg; taste 'key code 20 using {command down, shift down}';;
      1) hin; taste 'key code 20 using {command down, shift down}';;
      2) taste 'key code 20 using {command down, shift down}' & for _ in 1 2 3; do hin; weg; done;; esac
      sleep "$((i % 4))"; auf "Schuss-$i-Art-$((i % 3))"; done
    tail -5 "$D/diktat.log"; exit $schlecht
  fi
  for wie in "oben" "rechts" "oben haupt" "rechts haupt"; do n=$(echo "$wie" | tr ' ' -)
    /tmp/zweit 1920 1080 26 $wie > /tmp/z.txt & sleep 5; cat /tmp/z.txt; /tmp/fenster liste | grep Diktat; auf "$n-angesteckt"
    vor=$(grep -c '"kind":"image"' "$D/Zwischenablage/verlauf.jsonl"); taste 'key code 20 using {command down, shift down}'; sleep 3; auf "$n-nach-Screenshot"
    echo "   neue Bilder: $(($(grep -c '"kind":"image"' "$D/Zwischenablage/verlauf.jsonl") - vor))"; wait; sleep 3; auf "$n-abgesteckt"; done
  tail -5 "$D/diktat.log"; exit $schlecht
fi
if [ "$1" = neu ]; then    # frisch eingerichtet: macOS fragt beim ersten Screenshot, ob Diktat auf den Schreibtisch darf
  frage() { t 10 /tmp/fenster ax UserNotificationCenter "Diktat|Allow|Erlauben" $1 | head -4; }
  taste 'keystroke "c" using command down'; echo "Erste Kopie" | pbcopy; sleep 2; auf 1-erste-Kopie
  taste 'key code 20 using {command down, shift down}'; sleep 5; echo "Frage:"; frage; auf 2-Frage-offen; sleep 32; auf 3-Frage-seit-40-Sekunden-offen
  t 10 /tmp/fenster ax UserNotificationCenter '^(Allow|Erlauben|OK)$' druecken; sleep 3; auf 4-erlaubt; bild ende
  grep -c '"kind":"image"' "$D/Zwischenablage/verlauf.jsonl" | sed 's/^/Bilder im Verlauf: /'; tail -12 "$D/diktat.log"; exit $schlecht
fi
taste 'key code 20 using {command down, shift down}'; sleep 3; auf 1-ganzer-Schirm
taste 'key code 20 using {command down, shift down, control down}'; sleep 3; auf 2-ganzer-Schirm-kopiert
taste 'key code 21 using {command down, shift down}'; sleep 1.5; /tmp/fenster zieh 200 300 600 550; sleep 3; auf 3-Ausschnitt
taste 'key code 21 using {command down, shift down}'; sleep 1.5; taste 'key code 53'; sleep 1; auf 4-Ausschnitt-abgebrochen
hin; taste 'key code 21 using {command down, shift down}'; sleep 1.5; /tmp/fenster zieh $((B / 2)) 60 $((B / 2 + 200)) 300; sleep 3; auf 5-Ausschnitt-bei-offener-Notch
/tmp/fenster maus $((B / 2)) 0; taste 'key code 21 using {command down, shift down}'; sleep 1.5; /tmp/fenster zieh $((B / 2)) 0 $((B / 2 + 300)) 300; sleep 3; auf 6-Ausschnitt-ab-der-Notch
taste 'key code 21 using {command down, shift down}'; sleep 1; taste 'key code 49'; sleep .5; /tmp/fenster klick $((B / 2)) 0; sleep 3; auf 7-Fenster-an-der-Notch
taste 'key code 23 using {command down, shift down}'; sleep 2.5; taste 'key code 53'; sleep 1; auf 8-Leiste-abgebrochen
taste 'key code 23 using {command down, shift down}'; sleep 2.5; taste 'key code 36'; sleep 4; auf 9-Leiste-Enter
grep -c '"kind":"image"' "$D/Zwischenablage/verlauf.jsonl" | sed 's/^/Bilder im Verlauf: /'; tail -12 "$D/diktat.log"; exit $schlecht
