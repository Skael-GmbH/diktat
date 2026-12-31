#!/bin/bash
# Versuch: Endet ein langsamer Tipp, weil Diktat falsch zaehlt, oder weil der Test-Mac die Taste wirklich laenger hielt? Ein Zeuge liest die Zeitstempel mit.
cat > /tmp/zeuge.swift <<'X'
import CoreGraphics
import Foundation
setvbuf(stdout, nil, _IOLBF, 0)
var ab = 0.0, kam = 0.0
let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: 1 << CGEventMask(CGEventType.flagsChanged.rawValue), callback: { _, _, e, _ in
    guard e.getIntegerValueField(.keyboardEventKeycode) == 63 else { return Unmanaged.passUnretained(e) }
    let t = Double(e.timestamp) / 1e9, now = ProcessInfo.processInfo.systemUptime
    if e.flags.contains(.maskSecondaryFn) { ab = t; kam = now } else { print(String(format: "gehalten %.3f nach Stempel, %.3f nach Ankunft, zuletzt %.3f verspaetet", t - ab, now - kam, now - t)) }
    return Unmanaged.passUnretained(e) }, userInfo: nil)
guard let tap else { print("kein Abgriff"); exit(1) }
CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes); CFRunLoopRun()
X
swiftc -O /tmp/zeuge.swift -o /tmp/zeuge
sed '/^fn .1; soll "ein Tap/,$d' "$(dirname "$0")/antippen.sh" > /tmp/vorbereiten.sh; . /tmp/vorbereiten.sh
/tmp/zeuge > /tmp/zeuge.txt & gut=0; schlecht=0
# Genau der Ablauf aus antippen.sh, denn einzeln wiederholt klappten 240 von 240. Runde 1 auf frischem Mac, jede zweite ohne Bildschirmfoto.
for n in $(seq 9); do
  [ $n = 1 ] || starte true
  z=$(wc -l < "$D/diktat.log"); fn .1; sleep 3; a=$(laeuft); [ $((n % 2)) = 0 ] || screencapture -x /tmp/bilder/laeuft-$n.png; fn .1; sleep 1.5; b=$(laeuft)
  g=$(/tmp/fenster fn .4); sleep .3; l0=$(laeuft); sleep 1.7; l=$(laeuft); w=$(tail -1 /tmp/zeuge.txt)
  echo "$n $l (nach 0,3 s: $l0, vorher $a $b) $g $w"
  if [ "$l" = 1 ]; then gut=$((gut + 1)); fn .1; else schlecht=$((schlecht + 1)); screencapture -x /tmp/bilder/endete-$n.png; echo "ENDETE $n"; tail -n +$((z + 1)) "$D/diktat.log" | cut -c1-150 | sed 's/^/      /'; tail -4 /tmp/zeuge.txt | sed 's/^/      Zeuge /'; fi
  sleep 1.5
done
echo "GESAMT gut $gut, endete $schlecht"
