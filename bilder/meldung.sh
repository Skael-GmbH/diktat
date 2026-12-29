#!/bin/bash
# Gegenprobe: Wann meldet macOS „Das Programm ist nicht mehr geöffnet“, und welches Programm zeigt das Fenster?
O=/tmp/bilder; mkdir -p $O; H="$(cd "$(dirname "$0")" && pwd)"; t() { perl -e 'alarm shift; exec @ARGV' "$@"; }
sw_vers -productVersion; t 90 swiftc -O "$H/fenster.swift" -o /tmp/fenster 2>&1 | grep error
macht() { mkdir -p "$1/Contents/MacOS"; echo "$2" > /tmp/q.swift; swiftc /tmp/q.swift -o "$1/Contents/MacOS/q"; defaults write "$1/Contents/Info" CFBundleExecutable q; defaults write "$1/Contents/Info" CFBundleIdentifier "test.$(basename "$1" .app)"; defaults write "$1/Contents/Info" CFBundlePackageType APPL; codesign -fs - "$1" 2>/dev/null; }
macht /Applications/Sofort.app 'import Foundation; exit(0)'
macht /Applications/Traege.app 'import AppKit; let a = NSApplication.shared; signal(SIGTERM, SIG_IGN); a.setActivationPolicy(.accessory); class D: NSObject, NSApplicationDelegate { func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { exit(0) }; return .terminateLater } }; let d = D(); a.delegate = d; a.run()'
finder() { t 10 open -R "$1"; sleep 1.5; t 5 osascript -e 'tell application "Finder" to activate' -e 'tell application "System Events" to key code 31 using command down'; }
sieh() { sleep "${2:-3}"; echo "== $1"; /tmp/fenster liste | grep -v "Dock\|Window Server\|Control Cent\|Diktat |" | head -8; for p in Finder CoreServicesUIAgent UserNotificationCenter loginwindow; do t 5 /tmp/fenster ax $p 'open any|not open|nicht mehr|be opened|quit' | grep -v "kein Knopf\|laeuft nicht" | sed "s/^/  [$p]/" | head -4; done
  t 10 screencapture -x "$O/$1.png"; taste; }
taste() { t 5 osascript -e 'tell application "System Events" to key code 36' >/dev/null; sleep 1; }
finder /Applications/Sofort.app; sieh sofort-beendet 5
t 10 open /Applications/Traege.app; sleep 2; osascript -e 'tell application id "test.Traege" to quit' & sleep .5; finder /Applications/Traege.app; sieh beendet-sich-gerade 5
pkill -9 -x q; sleep 1; t 10 open /Applications/Traege.app; sleep 2; (sleep 1.6; pkill -9 -x q) & finder /Applications/Traege.app; sieh beim-Oeffnen-getoetet 4
t 10 open /Applications/Traege.app; sleep 2; pkill -STOP -x q; finder /Applications/Traege.app; sleep 1; pkill -9 -x q; sieh haengt-und-stirbt 5
exit 0
