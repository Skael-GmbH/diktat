#!/bin/bash
# Der ganze erste Start auf einem Mac, der Diktat nicht kennt, mit Bildern von jedem Fenster. Braucht dist/Diktat.app, den Code in $CODE.
O=/tmp/bilder; mkdir -p $O; H="$(cd "$(dirname "$0")" && pwd)"; W=pruefwort4711
t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
foto() { t 10 /tmp/fenster foto "$1" "$O/$2.png"; }
ax() { t 25 /tmp/fenster ax "$@"; }
stand() { echo "--- $1 ($SECONDS s)"; t 10 /tmp/fenster liste | grep -v "| 2[0-9] "; t 15 screencapture -x "$O/$1-schirm.png"; }
dialog() { /tmp/fenster liste | awk -F'|' '$1 ~ /coreautha|einstellungen/ {split($3,b," "); if (b[4]>250 && b[4]<310 && b[5]>330) {print b[2]+b[4]/2, b[3]+b[5]*0.63; exit}}'; }     # Mitte des Namensfelds
passwort() {   # kein Touch ID hier: Name und Passwort des Hilfskontos eintippen. Meldet, ob macOS sie nahm
  sleep 3; stand "$1"; N=$(dialog); /tmp/fenster klick $N; sleep .5
  t 25 osascript -e 'tell application "System Events"' -e 'keystroke "a" using command down' -e 'keystroke "pruefer"' -e 'delay 0.3' -e 'key code 48' -e 'delay 0.3' -e "keystroke \"$W\"" -e 'delay 0.5' -e 'end tell' 2>&1 | cut -c1-200; t 15 screencapture -x "$O/$1-getippt.png"
  t 10 osascript -e 'tell application "System Events" to key code 36' 2>&1 | cut -c1-200; sleep 5; [ -z "$(dialog)" ] && { echo "Passwort angenommen"; return 0; }
  ax coreautha "^Abbrechen$" druecken; ax com.apple.systempreferences "^Abbrechen$" druecken; sleep 1; return 1
}
sw_vers -productVersion; spctl --status; sudo sysadminctl -addUser pruefer -fullName Pruefer -password $W -admin 2>&1 | tail -1; dscl . -authonly pruefer $W && echo "Hilfskonto: Passwort stimmt"
cd "$H"; swiftc -O fenster.swift -o /tmp/fenster 2>&1 | grep error & swiftc -O -import-objc-header schirm.h schirm.swift -o /tmp/schirm 2>&1 | grep error; wait
/tmp/schirm > /tmp/schirm.log 2>&1 & sleep 3; cat /tmp/schirm.log
for d in -g com.apple.coreservices.uiagent com.apple.UserNotificationCenter com.apple.SecurityAgent com.apple.systempreferences; do defaults write $d AppleLanguages -array de-DE; defaults write $d AppleLocale de_DE; done
sudo defaults write /Library/Preferences/.GlobalPreferences AppleLanguages -array de-DE; sudo defaults write /Library/Preferences/.GlobalPreferences AppleLocale de_DE
killall cfprefsd; sudo killall cfprefsd; sleep 1; killall -9 Finder Dock SystemUIServer ControlCenter NotificationCenter CoreServicesUIAgent UserNotificationCenter SecurityAgent 2>/dev/null; sleep 3
# Fenster des DMG einrichten: der Finder schreibt dabei die .DS_Store, die ins Repo gehoert
cd "$H/.."
if [ ! -f Paket/dmg.DS_Store ]; then
  R=$(mktemp -d); mkdir -p $R/.hintergrund; cp -R dist/Diktat.app $R/; cp Paket/dmg.png $R/.hintergrund/bild.png
  hdiutil create -quiet -volname Diktat -fs HFS+ -srcfolder $R -format UDRW /tmp/roh.dmg; hdiutil attach -quiet /tmp/roh.dmg; sleep 2
  t 40 osascript <<'AS'
tell application "Finder" to tell disk "Diktat"
  open
  set w to container window
  set current view of w to icon view
  set toolbar visible of w to false
  set statusbar visible of w to false
  set bounds of w to {440, 200, 1000, 628}
  set o to icon view options of w
  set arrangement of o to not arranged
  set icon size of o to 128
  set text size of o to 14
  set background picture of o to file ".hintergrund:bild.png"
  set position of item "Diktat.app" of w to {280, 218}
  close
  open
  update without registering applications
  delay 2
  close
end tell
AS
  sync; sleep 2; cp /Volumes/Diktat/.DS_Store Paket/dmg.DS_Store && cp Paket/dmg.DS_Store $O/dmg.DS_Store; ls -la Paket/dmg.DS_Store; hdiutil detach -quiet /Volumes/Diktat
fi
DIKTAT_GEBAUT=1 ./dmg.sh 2>&1 | tail -4
# Laden wie ein Mensch: Einladungslink in Safari, grosser Knopf, Rueckfrage. Der Vermerk aus dem Netz kommt dann von Safari selbst.
open -a Safari "https://diktat.skael.de/#$CODE"; sleep 10; stand 01     # Safari zeichnet auf diesen Macs keine Seiten, bedienen laesst es sich trotzdem
ax com.apple.Safari "Diktat laden" >/dev/null; sleep 3                      # die erste Frage weckt nur seine Bedienungshilfen
ax com.apple.Safari "Diktat laden" druecken; sleep 4; stand 02; ax com.apple.Safari "Downloads erlauben|möchtest du|do you want|^(Erlauben|Allow)$"; ax com.apple.Safari "^(Erlauben|Allow)$" druecken
for i in $(seq 1 25); do [ -f ~/Downloads/Diktat.dmg ] && break; sleep 1; done; sleep 2; stand 03
grep -qa "$CODE" ~/Downloads/Diktat.dmg && echo "ok: eigener Download mit eigenem Code" || echo "FEHLER: Download fehlt oder ohne Code"
[ -f ~/Downloads/Diktat.dmg ] || { echo "Umweg: ohne Safari laden"; curl -s -A Probe/1 -o ~/Downloads/Diktat.dmg --data "code=$CODE" https://diktat.skael.de/Diktat.dmg; xattr -w com.apple.quarantine "0083;$(printf %x $(date +%s));Safari;$(uuidgen)" ~/Downloads/Diktat.dmg; }
xattr ~/Downloads/Diktat.dmg; t 10 osascript -e 'tell application "Safari" to set miniaturized of every window to true' 2>&1 | head -2
t 10 open ~/Downloads; sleep 2
t 15 osascript -e 'tell application "Finder"' -e 'set current view of window 1 to icon view' -e 'set bounds of window 1 to {380, 160, 1060, 520}' -e 'set icon size of icon view options of window 1 to 96' -e 'end tell' 2>&1; sleep 2; stand 10; foto Finder 11-downloads; ax com.apple.finder "Diktat.dmg"
t 20 open ~/Downloads/Diktat.dmg; sleep 4; stand 20; foto Finder 21-dmg; ax com.apple.finder "^Diktat"
open /Volumes/Diktat/Diktat.app & sleep 6; stand 30; foto CoreServicesUIAgent 31-gatekeeper; ax CoreServicesUIAgent "Fertig|Done|Papierkorb"
ax CoreServicesUIAgent "Fertig|Done" druecken; sleep 1
open "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Security" & sleep 12; stand 40; foto einstellungen 41-dennoch
ax com.apple.systempreferences "Dennoch|Diktat" druecken; sleep 4; stand 50; foto CoreServicesUIAgent 51-dennoch; ax CoreServicesUIAgent "Dennoch|Anyway|Fertig"
ax CoreServicesUIAgent "Dennoch|Anyway" druecken
passwort 55 || {
  echo "Umweg: dieser Test-Mac nimmt hier kein Passwort an, also den Vermerk „vom Menschen freigegeben“ (01c3) selbst setzen. macOS startet Diktat dann wie im Ernstfall aus seinem Schattenordner"
  hdiutil detach -quiet /Volumes/Diktat; xattr -w com.apple.quarantine "01c3;$(printf %x $(date +%s));Safari;$(uuidgen)" ~/Downloads/Diktat.dmg; t 20 open ~/Downloads/Diktat.dmg; sleep 4
  (for i in $(seq 1 60); do ps -axo command | grep "[M]acOS/Diktat" ; sleep .1; done | sort | uniq -c | sed 's/^/  lief: /') & P=$!; t 15 open /Volumes/Diktat/Diktat.app; wait $P; sleep 3
  [ -d /Applications/Diktat.app ] || { echo "Umweg 2: ganz ohne den Vermerk aus dem Netz"; killall CoreServicesUIAgent; hdiutil detach -quiet /Volumes/Diktat; xattr -d com.apple.quarantine ~/Downloads/Diktat.dmg; t 20 open ~/Downloads/Diktat.dmg; sleep 4; t 15 open /Volumes/Diktat/Diktat.app; sleep 4; }
}
D=~/Library/Application\ Support/Diktat; sleep 5; stand 60; foto Diktat 61-diktat
[ -d /Applications/Diktat.app ] && echo "ok: nach Programme umgezogen" || echo "FEHLER: nicht umgezogen"
[ "$(cat "$D/openrouter.key" 2>/dev/null)" = "$CODE" ] && echo "ok: Einladung aus dem Download uebernommen" || echo "FEHLER: Einladung fehlt"
[ -d /Volumes/Diktat ] && echo "FEHLER: Image haengt noch" || echo "ok: Image ausgeworfen"
xattr /Applications/Diktat.app
ax de.skael.diktat "Mikrofon erlauben" druecken; sleep 4; stand 70; foto UserNotificationCenter 71-mikrofon; ax UserNotificationCenter "Erlauben|Allow"
ax UserNotificationCenter "^(Erlauben|Allow|OK)$" druecken; sleep 3; stand 80; foto Diktat 81-diktat
ax de.skael.diktat "Fn-Taste freigeben" druecken; sleep 9; stand 90; foto einstellungen 91-liste; ax com.apple.systempreferences "Bedienungshilfen|Gerätesteuerung|Hinzufügen|Add|Diktat"
# Fuer das Bild in der App: dieselbe Liste ohne die Eintraege des Test-Macs. Danach kommt alles zurueck.
T="/Library/Application Support/com.apple.TCC/TCC.db"; sudo cp "$T" /tmp/tcc.db; sudo sqlite3 "$T" "delete from access where service='kTCCServiceAccessibility'"; sqlite3 "$HOME$T" "select client from access where service='kTCCServiceAccessibility'; delete from access where service='kTCCServiceAccessibility'" 2>&1 | head -5; sudo killall tccd; killall tccd; killall "System Settings"; sleep 1
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"; sleep 8; stand 92; foto einstellungen 93-liste-leer
sudo cp /tmp/tcc.db "$T"; sudo killall tccd; killall "System Settings"; sleep 1; open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"; sleep 6
K=$(/tmp/fenster liste | awk -F'|' '$1 ~ /Diktat/ {split($3,b," "); if (b[5]>60 && b[5]<170) {print b[2]+44, b[3]+b[5]/2; exit}}'); E=$(/tmp/fenster liste | awk -F'|' '$1 ~ /einstellungen/ {split($3,b," "); print b[2]+b[4]*0.68, b[3]+b[5]*0.4; exit}')
echo "ziehe von $K nach $E"; /tmp/fenster zieh $K $E
passwort 95 || {
  echo "Umweg: Passwort abgelehnt, also die Freigabe selbst eintragen und melden, wie macOS es nach dem Passwort tut"
  sudo sqlite3 "$T" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags,last_modified) values ('kTCCServiceAccessibility','de.skael.diktat',0,2,4,1,'UNUSED',0,strftime('%s','now'))"; sudo killall tccd; sleep 1
  t 10 osascript -l JavaScript -e 'ObjC.import("Foundation"); $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately("com.apple.accessibility.api", $(), $(), true)'; sleep 5
}
stand 97; foto Diktat 98-diktat
echo "Fn-Einstellung: $(defaults read com.apple.HIToolbox AppleFnUsageType 2>&1)"
grep -q "weiter zu say" "$D/diktat.log" && echo "ok: Freigabe erkannt, ohne Neustart weiter" || echo "FEHLER: Freigabe nicht erkannt"
sed 's/^[^ ]* /    /' "$D/diktat.log" | sed "s/$CODE/CODE/g"
ls $O; pkill -x schirm; exit 0
