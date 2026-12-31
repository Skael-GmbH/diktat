#!/bin/bash
# Versuch: Welche Zeit traegt ein Tastendruck, und wie viel spaeter kommt er an? Nur fuer frische Test-Macs.
cat > /tmp/v.swift <<'X'
import CoreGraphics
import Foundation
var i = mach_timebase_info(); mach_timebase_info(&i)
let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: 1 << CGEventMask(CGEventType.flagsChanged.rawValue), callback: { _, _, e, _ in
    let t = Double(e.timestamp), up = ProcessInfo.processInfo.systemUptime
    print(e.flags.contains(.maskSecondaryFn) ? "ab" : "auf", String(format: "uptime %.3f | als ns %.3f s alt | als Ticks %.3f s alt", up, up - t / 1e9, up - t * Double(i.numer) / Double(i.denom) / 1e9)); return Unmanaged.passUnretained(e) }, userInfo: nil)
guard let tap else { print("kein Abgriff"); exit(1) }
CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
Thread { for _ in 0..<4 { for f in [CGEventFlags.maskSecondaryFn, []] { let e = CGEvent(keyboardEventSource: nil, virtualKey: 63, keyDown: f != [])!; e.type = .flagsChanged; e.flags = f; e.post(tap: .cghidEventTap); Thread.sleep(forTimeInterval: 0.1) }; Thread.sleep(forTimeInterval: 0.5) }
    print("jetzt haengt der Empfaenger"); CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { Thread.sleep(forTimeInterval: 0.7) }; CFRunLoopWakeUp(CFRunLoopGetMain())
    for f in [CGEventFlags.maskSecondaryFn, []] { let e = CGEvent(keyboardEventSource: nil, virtualKey: 63, keyDown: f != [])!; e.type = .flagsChanged; e.flags = f; e.post(tap: .cghidEventTap); Thread.sleep(forTimeInterval: 0.1) }
    Thread.sleep(forTimeInterval: 1.5); exit(0) }.start()
CFRunLoopRun()
X
sw_vers -productVersion; swiftc -O /tmp/v.swift -o /tmp/v && /tmp/v
