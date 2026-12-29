#!/bin/bash
# Kopieren aus echten Programmen und Screenshots auf jedem Weg: Kommt an, was ankommen soll? Nur fuer frische Test-Macs: aendert Freigaben und Einstellungen.
O=/tmp/bilder; mkdir -p $O; H="$(cd "$(dirname "$0")" && pwd)"; V=~/Library/Application\ Support/Diktat/Zwischenablage/verlauf.jsonl; ok=0
T="/Library/Application Support/com.apple.TCC/TCC.db"
t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
taste() { t 10 osascript -e "tell application \"System Events\" to $1" >/dev/null; }
darf() { sudo sqlite3 "$1" "insert or replace into access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags,last_modified) values ('$2','$3',0,2,4,1,'UNUSED',0,strftime('%s','now'))"; }
zeilen() { cat "$V" 2>/dev/null | wc -l; }
# erwarte <Name> <Muster>: Seit `vorher` steht eine neue Zeile mit dem Muster im Verlauf
vorher() { n=$(zeilen); }
erwarte() { for _ in $(seq 1 16); do tail -n +$((n + 1)) "$V" 2>/dev/null | grep -qE "$2" && { echo "ok: $1 (+$SECONDS s)"; return; }; sleep .5; done
  echo "FEHLER: $1 (+$SECONDS s), neu: $(tail -n +$((n + 1)) "$V" 2>/dev/null | cut -c1-200)"; t 10 screencapture -x "$O/$(echo "$1" | tr -c 'a-zA-Z0-9\n' _).png"; ok=1; }
vorn() { t 10 osascript -e "tell application \"$1\" to activate"; sleep 1; }
kopiere() { taste 'keystroke "a" using command down'; sleep .4; taste 'keystroke "c" using command down'; }

sw_vers -productVersion; t 90 swiftc -O "$H/fenster.swift" -o /tmp/fenster 2>&1 | grep error; [ -x /tmp/fenster ] || { echo "FEHLER: Hilfsprogramm fehlt"; exit 1; }
t 60 brew install --cask shottr >/tmp/shottr.log 2>&1 & B=$!
# Fertig eingerichtet, sonst liegt das Einrichtungsfenster vorn und bekommt die Tasten
mkdir -p ~/Library/Application\ Support/Diktat; echo "dk_$(printf 'P%.0s' $(seq 43))" > ~/Library/Application\ Support/Diktat/openrouter.key
darf "$T" kTCCServiceAccessibility de.skael.diktat; darf "$HOME$T" kTCCServiceMicrophone de.skael.diktat; darf "$HOME$T" kTCCServiceSystemPolicyDesktopFolder de.skael.diktat; darf "$T" kTCCServiceScreenCapture cc.ffitch.shottr; darf "$T" kTCCServiceAccessibility cc.ffitch.shottr; sudo killall tccd; killall tccd
for a in Firefox "Microsoft Edge" "Google Chrome"; do xattr -dr com.apple.quarantine "/Applications/$a.app" 2>/dev/null; done
t 20 open -g /Applications/Diktat.app; sleep 4; mkdir -p ~/Desktop/w; cd ~/Desktop/w || exit 1
echo '<meta charset=utf-8><body onload="getSelection().selectAllChildren(document.body)">Seite, Grüße 👋' > s.html
printf '{\\rtf1\\ansi Formatiert \\b fett}' > r.rtf; sips -s format png -z 90 120 "/System/Library/CoreServices/DefaultDesktop.heic" --out b.png >/dev/null 2>&1 || t 10 screencapture -x -R0,0,120,90 b.png
sleep 2; [ -s b.png ] && sips -g pixelWidth b.png | tail -1

for a in Safari Firefox "Microsoft Edge"; do [ -d "/Applications/$a.app" ] || { echo "fehlt hier: $a"; continue; }
  vorher; t 20 open -a "$a" s.html; sleep 5
  for _ in 1 2 3; do vorn "$a"; kopiere; sleep 1.5; [ "$(zeilen)" -gt "$n" ] && break; sleep 3; done; erwarte "$a, Text" 'Seite, Gr|org.mozilla.firefox|com.microsoft.edgemac'; done    # beide zeigen beim ersten Mal ihre Begruessung
vorher; t 20 open -a TextEdit r.rtf; sleep 3; kopiere; erwarte "TextEdit, formatiert" 'Formatiert fett'
vorher; t 20 open -a Preview b.png; sleep 3; kopiere; erwarte "Vorschau, Bild" '"kind":"(image|files)"'
vorher; t 20 open -a Terminal; sleep 3; taste 'keystroke "echo klar"'; kopiere; erwarte "Terminal" 'echo klar'
vorher; t 20 open -R b.png; sleep 2; taste 'keystroke "c" using command down'; erwarte "Finder, Datei" '"kind":"files".*b.png|b.png.*"kind":"files"'

vorher; taste 'key code 20 using {command down, shift down, control down}'; erwarte "Screenshot in die Zwischenablage (⌃⇧⌘3)" '"kind":"image"'
sleep 5; vorher; taste 'key code 20 using {command down, shift down}'; erwarte "Screenshot auf den Schreibtisch (⇧⌘3)" '"kind":"image"'
mkdir -p ~/Pictures/Fotos; defaults write com.apple.screencapture location ~/Pictures/Fotos; defaults write com.apple.screencapture type jpg; killall SystemUIServer; pkill -x Diktat; sleep 2; pgrep -x Diktat >/dev/null || t 20 open -g /Applications/Diktat.app; sleep 5
vorher; taste 'key code 20 using {command down, shift down}'; erwarte "Screenshot als JPEG in einem anderen Ordner" '"kind":"image"'
sleep 5; vorher; t 10 screencapture -x -R0,0,64,48 "$HOME/Desktop/CleanShot 2026-12-28 at 17.22.51@2x.png"; erwarte "CleanShot legt eine Datei ab" '64 × 48|128 × 96'
D=~/Library/Application\ Support/CleanShot/media/x; mkdir -p "$D"; t 10 screencapture -x -R0,0,50,40 "$D/CleanShot 2026-12-28 at 17.23.00@2x.png"
vorher; t 10 osascript -e "set the clipboard to (POSIX file \"$D/CleanShot 2026-12-28 at 17.23.00@2x.png\")"; sleep 1; rm -r "$D"; erwarte "CleanShot kopiert und raeumt auf" '50 × 40|100 × 80'
vorher; /tmp/fenster fern "Vom Telefon" 4 & erwarte "vom iPhone, langsam" 'Vom Telefon'; pkill -x fenster
vorher; /tmp/fenster fern "Zu spaet" 40 & sleep 2; printf 'waehrenddessen' | pbcopy; erwarte "Kopiertes, waehrend das iPhone nicht antwortet" 'waehrenddessen'; pkill -x fenster
grep "App hing" ~/Library/Application\ Support/Diktat/diktat.log && { echo "FEHLER: App hing"; ok=1; }
wait $B; if [ -d /Applications/Shottr.app ]; then
  xattr -dr com.apple.quarantine /Applications/Shottr.app; t 20 open -g /Applications/Shottr.app; sleep 4
  vorn Shottr; taste 'keystroke "w" using command down'; osascript -e 'set the clipboard to "leer"'; sleep 2    # sein Willkommensfenster
  t 10 open "shottr://grab/fullscreen?then=copy"; sleep 3; taste 'key code 36'; sleep 2    # fragt beim ersten Mal, ob es das darf
  osascript -e 'set the clipboard to "leer"'; sleep 1; vorher; t 10 open "shottr://grab/fullscreen?then=copy"; sleep 4
  if osascript -e 'clipboard info' | grep -q PNGf; then erwarte "Shottr kopiert" '"kind":"(image|files)"'; else echo "uebersprungen: Shottr selbst hat nichts kopiert ($(osascript -e 'clipboard info' | cut -c1-120))"; t 10 screencapture -x $O/shottr.png; fi
else echo "Shottr nicht installiert: $(tail -2 /tmp/shottr.log)"; fi
echo "Zeilen im Verlauf: $(zeilen)"; tail -25 ~/Library/Application\ Support/Diktat/diktat.log; t 10 screencapture -x $O/ende.png; exit $ok
