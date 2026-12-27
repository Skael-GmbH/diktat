// fenster liste | fenster foto <Eigentuemer-Teil> <datei> | fenster modi | fenster retina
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
default: break
}
