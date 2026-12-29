#!/bin/bash
# Kopieren aus Chrome und ein normaler Screenshot (⇧⌘3): Steht beides im Verlauf? Braucht /Applications/Diktat.app und einen Mac, der Tasten annimmt.
O=/tmp/bilder; mkdir -p $O; H="$(cd "$(dirname "$0")" && pwd)"; V=~/Library/Application\ Support/Diktat/Zwischenablage/verlauf.jsonl; ok=0
t() { perl -e 'alarm shift; exec @ARGV' "$@"; }; PS4='+$SECONDS '; set -x    # jeder Schritt mit Uhr: Haengt etwas, steht im Log, was
taste() { t 15 osascript -e "tell application \"System Events\" to $1"; }
warte() { { set +x; } 2>/dev/null; for _ in $(seq 1 "$1"); do grep -q "$2" "$V" 2>/dev/null && { set -x; return 0; }; sleep .5; done; set -x; return 1; }
sw_vers -productVersion; t 90 swiftc -O "$H/fenster.swift" -o /tmp/fenster 2>&1 | grep error
/usr/libexec/PlistBuddy -c "Print CFBundleVersion" /Applications/Diktat.app/Contents/Info.plist; pgrep -x Diktat >/dev/null || t 20 open -g /Applications/Diktat.app; sleep 4
xattr -dr com.apple.quarantine "/Applications/Google Chrome.app"; mdutil -s /    # sonst fragt macOS vor dem ersten Start von Chrome
echo '<meta charset=utf-8><body onload="getSelection().selectAllChildren(document.body)">Probe aus Chrome, Grüße' > /tmp/p.html
t 30 open -a "Google Chrome" --args --no-first-run --no-default-browser-check file:///tmp/p.html; sleep 6; taste 'keystroke "c" using command down'
if warte 12 "Probe aus Chrome, Grüße"; then echo "ok: aus Chrome kopiert"; else echo "FEHLER: Kopiertes aus Chrome fehlt"; ok=1; fi
for n in 1 2; do taste 'keystroke "c" using command down'; sleep 1; done; [ "$(grep -c '"kind":"text"' "$V")" -ge 1 ] && echo "ok: dasselbe noch einmal kopiert"
taste 'key code 20 using {command down, shift down}'
for _ in $(seq 1 24); do ls ~/Desktop/*.png >/dev/null 2>&1 && break; sleep .5; done; t 5 ls ~/Desktop; sleep 3
t 15 screencapture -x $O/frage.png; t 20 /tmp/fenster ax UserNotificationCenter "Diktat|Erlauben|Allow|OK"; t 20 /tmp/fenster ax UserNotificationCenter "^(Erlauben|Allow|OK)$" druecken
if warte 30 '"kind":"image"'; then echo "ok: Screenshot im Verlauf"; else echo "FEHLER: Screenshot fehlt"; ok=1; mdls ~/Desktop/*.png | grep -i screencapture; t 10 mdfind "kMDItemIsScreenCapture == 1"; fi
cut -c1-220 "$V"; tail -20 ~/Library/Application\ Support/Diktat/diktat.log; t 15 screencapture -x $O/ende.png; exit $ok
