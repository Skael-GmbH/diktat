// fenster takt <Sekunden> | fenster taps | fenster fn <Sekunden> | fenster liste | fenster foto <Eigentuemer-Teil> <datei> | fenster modi | fenster retina
import AppKit
let a = CommandLine.arguments
func windows() -> [[String: Any]] { (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? [] }
switch a[1] {
case "liste":
    for w in windows() where (w[kCGWindowLayer as String] as? Int ?? 0) < 3000 {
        let b = w[kCGWindowBounds as String] as! [String: Double]
        print(w[kCGWindowNumber as String]!, w[kCGWindowOwnerName as String] ?? "?", "|", w[kCGWindowName as String] ?? "", "|", w[kCGWindowLayer as String]!, Int(b["X"]!), Int(b["Y"]!), Int(b["Width"]!), Int(b["Height"]!))
    }
case "foto":
    let hit = windows().filter { ($0[kCGWindowOwnerName as String] as? String ?? "").localizedCaseInsensitiveContains(a[2]) && (($0[kCGWindowBounds as String] as! [String: Double])["Height"]! > 90) }
    guard let w = hit.first else { print("kein Fenster:", a[2]); exit(1) }
    let p = try Process.run(URL(fileURLWithPath: "/usr/sbin/screencapture"), arguments: ["-x", "-l\(w[kCGWindowNumber as String]!)", a[3]]); p.waitUntilExit()
    let b = w[kCGWindowBounds as String] as! [String: Double]; print("foto", a[2], Int(b["X"]!), Int(b["Y"]!), Int(b["Width"]!), Int(b["Height"]!))
case "modi", "retina":
    let d = CGMainDisplayID(), all = CGDisplayCopyAllDisplayModes(d, [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as! [CGDisplayMode]
    let two = all.filter { $0.pixelWidth == 2 * $0.width }
    print("modi", all.count, "davon doppelt:", two.map { "\($0.width)x\($0.height)" }, "jetzt", CGDisplayCopyDisplayMode(d).map { "\($0.width)x\($0.height) px \($0.pixelWidth)" } ?? "?")
    if a[1] == "retina", let m = two.filter({ $0.width >= 1200 }).min(by: { $0.width < $1.width }) ?? two.max(by: { $0.width < $1.width }) { print("setze", m.width, CGDisplaySetDisplayMode(d, m, nil).rawValue) }
case "klick", "zieh":    // klick x y | zieh x1 y1 x2 y2
    let n = a.dropFirst(2).compactMap(Double.init), from = CGPoint(x: n[0], y: n[1]), to = n.count > 2 ? CGPoint(x: n[2], y: n[3]) : from
    func post(_ t: CGEventType, _ p: CGPoint) { let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!; e.setIntegerValueField(.mouseEventClickState, value: 1); e.post(tap: .cghidEventTap); usleep(25000) }
    post(.mouseMoved, from); usleep(200000); post(.leftMouseDown, from); usleep(150000)
    if from != to { for i in 1...40 { let k = Double(i) / 40; post(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k)) }; usleep(600000) }
    post(.leftMouseUp, to)
case "maus":    // maus x y: hinfahren, nicht springen
    let to = CGPoint(x: Double(a[2])!, y: Double(a[3])!), from = CGEvent(source: nil)!.location
    for i in 1...20 { let k = Double(i) / 20; CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k), mouseButton: .left)?.post(tap: .cghidEventTap); usleep(12000) }
case "dauer":    // dauer <x>: Maus von unten in die Notch. Wie viele Millisekunden, bis sie waechst und bis sie offen ist?
    func high() -> Double { windows().filter { ($0[kCGWindowOwnerName as String] as? String) == "Diktat" && ($0[kCGWindowName as String] as? String ?? "").isEmpty }.map { ($0[kCGWindowBounds as String] as! [String: Double])["Height"]! }.max() ?? 0 }
    let x = Double(a[2])!; for y in stride(from: 200.0, through: 0, by: -20) { CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)?.post(tap: .cghidEventTap); usleep(8000) }
    let t0 = Date(), h0 = high(); var grows = -1.0
    while Date().timeIntervalSince(t0) < 6 { if high() > h0 + 60 { grows = Date().timeIntervalSince(t0) * 1000; break }; usleep(10000) }
    print(Int(grows))
case "unter":    // unter: Welche Fenster liegen, von vorn nach hinten, unter der Maus?
    let m = CGEvent(source: nil)!.location; print("  Maus", Int(m.x), Int(m.y))
    for w in windows() { let b = w[kCGWindowBounds as String] as! [String: Double]; if CGRect(x: b["X"]!, y: b["Y"]!, width: b["Width"]!, height: b["Height"]!).contains(m) { print("  darunter:", w[kCGWindowOwnerName as String] ?? "?", "|", w[kCGWindowName as String] ?? "", "| Ebene", w[kCGWindowLayer as String]!, "Deckkraft", w[kCGWindowAlpha as String] ?? "?", Int(b["Width"]!), Int(b["Height"]!)) } }
case "ax":    // ax <Name des Prozesses> <Muster> [druecken]
    let app = NSWorkspace.shared.runningApplications.first { ($0.bundleIdentifier ?? "") == a[2] || ($0.executableURL?.lastPathComponent ?? "") == a[2] }
    guard let app else { print("laeuft nicht:", a[2]); exit(1) }
    func get(_ e: AXUIElement, _ k: String) -> AnyObject? { var v: AnyObject?; AXUIElementCopyAttributeValue(e, k as CFString, &v); return v }
    var seen = 0, hits: [AXUIElement] = []
    func walk(_ e: AXUIElement, _ depth: Int) {
        seen += 1; guard depth < 40, seen < 6000 else { return }
        let words = ["AXTitle", "AXDescription", "AXValue", "AXIdentifier"].compactMap { get(e, $0) as? String }.filter { !$0.isEmpty }, role = get(e, "AXRole") as? String ?? "?"
        if words.contains(where: { $0.range(of: a[3], options: [.regularExpression, .caseInsensitive]) != nil }) {
            var p = CGPoint.zero, s = CGSize.zero
            if let v = get(e, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &p) }; if let v = get(e, "AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &s) }
            print("  ax", role, Int(p.x), Int(p.y), Int(s.width), Int(s.height), words.joined(separator: " | ").prefix(150)); if role == "AXButton" { hits.append(e) }
        }
        for c in get(e, "AXChildren") as? [AXUIElement] ?? [] { walk(c, depth + 1) }
    }
    walk(AXUIElementCreateApplication(app.processIdentifier), 0)
    if a.count > 4, let b = hits.first { print("  gedrueckt:", AXUIElementPerformAction(b, "AXPress" as CFString).rawValue) } else if hits.isEmpty { print("  ax: kein Knopf,", seen, "Elemente") }
case "taps":    // wer haengt in der Leitung der Tasten?
    var n: UInt32 = 0; CGGetEventTapList(0, nil, &n); var all = [CGEventTapInformation](repeating: .init(), count: Int(n)); CGGetEventTapList(n, &all, &n)
    for t in all { print("  tap", NSRunningApplication(processIdentifier: t.tappingProcess)?.localizedName ?? "\(t.tappingProcess)", t.options == .defaultTap ? "schluckt" : "liest", t.enabled ? "an" : "aus") }
case "fn":      // Fn halten, so lange wie angegeben; mit einer Tastennummer dahinter wird die dabei gedrueckt. Sagt, wie lange es wirklich war
    // Beide Zeiten vor dem Abschicken: Das haengt auf frischen Macs manchmal eine halbe Sekunde, und die Taste gilt da schon als gedrueckt.
    // Darum vorher ein Ereignis ohne Wirkung: Dann haengt das und nicht der Tipp.
    if ProcessInfo.processInfo.environment["KALT"] == nil { let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false)!; e.type = .flagsChanged; e.flags = []; e.post(tap: .cghidEventTap); Thread.sleep(forTimeInterval: 0.05) }
    var pressed = Date()
    for flags in [CGEventFlags.maskSecondaryFn, []] {
        let at = Date()
        let e = CGEvent(keyboardEventSource: nil, virtualKey: 63, keyDown: flags != [])!; e.type = .flagsChanged; e.flags = flags; e.post(tap: .cghidEventTap)
        if flags != [], a.count > 3 { for down in [true, false] { let k = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(a[3])!, keyDown: down)!; k.flags = flags; k.post(tap: .cghidEventTap) } }
        if flags != [] { pressed = at; Thread.sleep(forTimeInterval: Double(a[2])!) } else { print(String(format: "%.2f", at.timeIntervalSince(pressed))) }
    }
case "tipps":   // tipps <halten> [<pause> <halten> ...]: mehrere Tipps aus einem Prozess, sonst macht dessen Start die Pause zu lang
    func post(_ key: CGKeyCode, _ flags: CGEventFlags) { let e = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: flags != [])!; e.type = .flagsChanged; e.flags = flags; e.post(tap: .cghidEventTap) }
    post(0, []); Thread.sleep(forTimeInterval: 0.05)
    for (i, s) in a.dropFirst(2).enumerated() { post(63, i % 2 == 0 ? .maskSecondaryFn : []); Thread.sleep(forTimeInterval: Double(s)!) }
    if a.count % 2 == 1 { post(63, []) }
case "zeuge":   // schreibt mit, wann Fn laut Zeitstempel gedrueckt und losgelassen wurde
    setvbuf(stdout, nil, _IOLBF, 0)
    guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: 1 << CGEventMask(CGEventType.flagsChanged.rawValue), callback: { _, _, e, _ in
        if e.getIntegerValueField(.keyboardEventKeycode) == 63 { print(e.flags.contains(.maskSecondaryFn) ? "ab" : "auf", String(format: "%.3f", Double(e.timestamp) / 1e9)) }
        return Unmanaged.passUnretained(e) }, userInfo: nil) else { print("kein Abgriff"); exit(1) }
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes); CFRunLoopRun()
case "stau":    // stau <Prozess>: kurzer Tap, bei dem der Prozess mitten im Druck einschlaeft und das Loslassen erst spaet erfaehrt
    func fn(_ flags: CGEventFlags) { let e = CGEvent(keyboardEventSource: nil, virtualKey: 63, keyDown: flags != [])!; e.type = .flagsChanged; e.flags = flags; e.post(tap: .cghidEventTap) }
    let pid = pid_t(a[2])!
    fn(.maskSecondaryFn); Thread.sleep(forTimeInterval: 0.15); kill(pid, SIGSTOP); Thread.sleep(forTimeInterval: 0.05); fn([]); Thread.sleep(forTimeInterval: 0.6); kill(pid, SIGCONT)
case "fern":    // fern <Text> <Sekunden>: kopiert wie ein iPhone, der Inhalt kommt erst nach so vielen Sekunden
    final class Fern: NSObject, NSPasteboardItemDataProvider {
        func pasteboard(_ board: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) { Thread.sleep(forTimeInterval: Double(a[3])!); item.setString(a[2], forType: type) }
    }
    let fern = Fern(), item = NSPasteboardItem()
    item.setDataProvider(fern, forTypes: [.string]); item.setData(Data(), forType: .init("com.apple.is-remote-clipboard"))
    NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([item])
    RunLoop.main.run(until: Date().addingTimeInterval(Double(a[3])! + 8))
case "takt":    // zehnmal je Sekunde Umschalttaste und Maus: Wie lange stehen sie im Stau, was kommt nie an?
    final class Takt { var sent: [Int64: Double] = [:], late: [(Double, Double)] = [], got = 0, n: Int64 = 0, per: [Int: (Int, Int)] = [:], zero = 0.0 }
    let takt = Takt(), start = ProcessInfo.processInfo.systemUptime, now = { ProcessInfo.processInfo.systemUptime - start }
    takt.zero = start
    let port = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: 1 << CGEventType.flagsChanged.rawValue | 1 << CGEventType.mouseMoved.rawValue, callback: { _, _, e, info in
        let t = Unmanaged<Takt>.fromOpaque(info!).takeUnretainedValue(), id = e.getIntegerValueField(.eventSourceUserData)
        if let at = t.sent.removeValue(forKey: id) { t.got += 1; t.per[Int(at - t.zero), default: (0, 0)].1 += 1; let d = ProcessInfo.processInfo.systemUptime - at; if d > 0.15 { t.late.append((at, d)) } }
        return Unmanaged.passUnretained(e)
    }, userInfo: Unmanaged.passUnretained(takt).toOpaque())
    guard let port else { print("takt: keine Freigabe"); exit(1) }
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
    let poster = DispatchQueue(label: "takt"), end = Double(a[2])!
    while now() < end {
        takt.n += 1; let id = takt.n + 7_000_000; takt.sent[id] = ProcessInfo.processInfo.systemUptime; takt.per[Int(now()), default: (0, 0)].0 += 1
        poster.async {
            let e = id % 2 == 0 ? CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: id % 4 == 0)! : CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: 300 + Int(id % 50), y: 300), mouseButton: .left)!
            if id % 2 == 0 { e.type = .flagsChanged; e.flags = id % 4 == 0 ? .maskShift : [] }
            e.setIntegerValueField(.eventSourceUserData, value: id); e.post(tap: .cghidEventTap)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    let worst = takt.late.max { $0.1 < $1.1 }
    print(String(format: "takt: %d gesendet, %d angekommen, %d verspaetet, laengster Stau %.2f s bei %.1f s", takt.n, takt.got, takt.late.count, worst?.1 ?? 0, (worst?.0 ?? start) - start))
    if takt.got < takt.n { print("takt: je Sekunde angekommen/gesendet", takt.per.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value.1)/\($0.value.0)" }.joined(separator: " ")) }
    if !CGEvent.tapIsEnabled(tap: port) { print("takt: eigener Abgriff wurde abgeschaltet, Messung zaehlt nicht") }
default: break
}
