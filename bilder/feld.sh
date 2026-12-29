#!/bin/bash
# Was verraet Chrome ueber die Stelle vor dem Cursor? Nur zum Messen, nur fuer frische Test-Macs.
t() { perl -e 'alarm shift; exec @ARGV' "$@"; }; taste() { t 10 osascript -e "tell application \"System Events\" to $1"; }
swiftc "$(dirname "$0")/fenster.swift" -o /tmp/fenster 2>&1 | grep error:; xattr -dr com.apple.quarantine "/Applications/Google Chrome.app"
feld() { sleep 1; echo "   $1: $(t 10 /tmp/fenster feld)"; }
for art in '<div id=f contenteditable style="min-height:200px"></div>' '<div id=f contenteditable style="min-height:200px"><p>x</p></div>' '<textarea id=f style="width:90%;height:200px"></textarea>'; do echo "== $art"
  echo "<meta charset=utf-8>$art<script>document.getElementById('f').focus()</script>" > /tmp/f.html
  pkill -9 -x "Google Chrome"; sleep 1; t 30 open -a "Google Chrome" --args --no-first-run --no-default-browser-check --hide-crash-restore-bubble file:///tmp/f.html; sleep 6; t 10 /tmp/fenster feld >/dev/null; sleep 2; feld leer
  taste 'keystroke "Hallo."'; feld "nach Text"; taste 'keystroke " "'; feld "nach Leerzeichen"; taste 'key code 51'; taste 'key code 36'; feld "nach Enter"; taste 'keystroke "Neu"'; feld "Text in Zeile 2"
  taste 'key code 36 using shift down'; feld "nach Umschalt-Enter"; taste 'key code 36'; feld "zweimal Enter"; taste 'keystroke "Ende"'; taste 'key code 123 using command down'; feld "Anfang der Zeile 4"; done
