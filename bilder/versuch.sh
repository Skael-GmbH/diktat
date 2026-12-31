#!/bin/bash
# Versuch: Endet ein langsamer Tipp, weil Diktat falsch zaehlt, oder weil der Test-Mac die Taste wirklich laenger hielt? Ein Zeuge liest die Zeitstempel mit.
sed '/^fn .1; soll "ein Tap/,$d' "$(dirname "$0")/antippen.sh" > /tmp/vorbereiten.sh; . /tmp/vorbereiten.sh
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
swiftc -O /tmp/zeuge.swift -o /tmp/zeuge && /tmp/zeuge > /tmp/zeuge.txt & sleep 6; [ -x /tmp/zeuge ] || sleep 10
gut=0; schlecht=0
for n in $(seq 40); do
  [ $((n % 8)) != 0 ] || starte true      # auch frisch gestartet, dort fiel es auf
  z=$(wc -l < "$D/diktat.log"); g=$(/tmp/fenster fn .4); sleep 1.2; w=$(tail -1 /tmp/zeuge.txt); l=$(laeuft)
  if [ "$l" = 1 ]; then gut=$((gut + 1)); fn .1; else schlecht=$((schlecht + 1)); echo "ENDETE $n: Test sagt $g s, Zeuge: $w"; tail -n +$((z + 1)) "$D/diktat.log" | cut -c1-130 | sed 's/^/      /'; fi
  echo "$n $l $g $w" >> /tmp/alle.txt; sleep 1
done
echo "GESAMT gut $gut, endete $schlecht"; echo "laengste nach Stempel:"; sort -t' ' -k5 -rn /tmp/alle.txt | head -5
