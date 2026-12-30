#!/bin/bash
# Welche Programme verraten Text und Cursor ihres Eingabefelds? Davon haengt ab, wo Vorschlaege beim Tippen gehen. Nur fuer frische Test-Macs.
O=/tmp/bilder; mkdir -p $O; H="$(cd "$(dirname "$0")" && pwd)"
t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
taste() { t 10 osascript -e "tell application \"System Events\" to $1" >/dev/null; }
sw_vers -productVersion; t 90 swiftc -O "$H/felder.swift" -o /tmp/felder 2>&1 | grep error
t 90 swiftc -O "$H/fenster.swift" -o /tmp/fenster 2>&1 | grep error
export HOMEBREW_NO_AUTO_UPDATE=1; for c in warp ghostty iterm2; do t 150 brew install --cask $c > /tmp/$c.log 2>&1 || { echo "   $c: $(tail -2 /tmp/$c.log)"; }; done    # nacheinander: zugleich sperren sie sich gegenseitig
for a in Warp Ghostty iTerm "Google Chrome" "Visual Studio Code"; do xattr -dr com.apple.quarantine "/Applications/$a.app" 2>/dev/null; done
probe() { echo "== $1"; t 60 open -a "$1" ${3:+"$3"} || { echo "   oeffnet nicht"; return; }; sleep "${4:-6}"; t 10 osascript -e "tell application \"$1\" to activate" >/dev/null; sleep 1
  [ "$1" != Warp ] || { for i in 1 2 3; do taste 'key code 36'; sleep 2.5; done; /tmp/fenster klick 710 641; for i in 1 2 3 4 5; do sleep 3; t 10 screencapture -x "$O/Warp-$i.png"; [ $i = 5 ] || taste 'key code 36'; done; }    # Einrichtung, dann „Skip“ beim Konto
  taste 'keystroke "das ist ein Test mit Diktat"'; sleep 1.5; t 15 /tmp/felder "$2" "das ist ein Test mit"; t 10 screencapture -x "$O/$(echo "$1-$5" | tr -c 'a-zA-Z0-9\n' _).png"; }
mkdir -p ~/w; echo '<meta charset=utf-8><textarea autofocus rows=5 cols=60></textarea>' > ~/w/feld.html; echo '<meta charset=utf-8><div contenteditable id=a style="border:1px solid;height:90px"></div><script>a.focus()</script>' > ~/w/frei.html
probe Warp dev.warp.Warp-Stable "" 12; probe Terminal com.apple.Terminal "" 4; probe iTerm com.googlecode.iterm2; probe Ghostty com.mitchellh.ghostty
probe "Google Chrome" com.google.Chrome ~/w/feld.html 8 feld; probe "Google Chrome" com.google.Chrome ~/w/frei.html 5 frei
