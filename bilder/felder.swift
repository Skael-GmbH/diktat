import AppKit
import ApplicationServices
// felder <Bundle-ID> <getippter Text>: Was verraet das Feld mit der Tastatur? Nur fuer Test-Macs, dort steht nur Testtext.
let id = CommandLine.arguments[1], typed = CommandLine.arguments[2]
func get(_ e: AXUIElement, _ a: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
guard AXIsProcessTrusted() else { print("   AX nicht erlaubt"); exit(2) }
guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { print("   laeuft nicht"); exit(2) }
let e = AXUIElementCreateApplication(app.processIdentifier); AXUIElementSetMessagingTimeout(e, 2)
_ = get(e, kAXRoleAttribute); AXUIElementSetAttributeValue(e, "AXManualAccessibility" as CFString, kCFBooleanTrue); sleep(1)
guard let f = get(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute) ?? get(e, kAXFocusedUIElementAttribute) else { print("   kein Feld gemeldet"); exit(1) }
let el = f as! AXUIElement
let role = get(el, kAXRoleAttribute) as? String ?? "-", value = get(el, kAXValueAttribute) as? String
var range = CFRange(location: -1, length: 0); if let r = get(el, kAXSelectedTextRangeAttribute) { AXValueGetValue(r as! AXValue, .cfRange, &range) }
let reads = value?.contains(typed) ?? false
var box = CGRect.zero, at = "nein"
if range.location > 0 {
    var r = CFRange(location: range.location - 1, length: 1), v: CFTypeRef?
    if AXUIElementCopyParameterizedAttributeValue(el, kAXBoundsForRangeParameterizedAttribute as CFString, AXValueCreate(.cfRange, &r)!, &v) == .success { AXValueGetValue(v as! AXValue, .cgRect, &box); at = "\(box)" }
}
var frame = CGRect.zero
if let p = get(el, kAXPositionAttribute) { AXValueGetValue(p as! AXValue, .cgPoint, &frame.origin) }; if let s = get(el, kAXSizeAttribute) { AXValueGetValue(s as! AXValue, .cgSize, &frame.size) }
print("   Rolle \(role), Text lesbar \(reads ? "JA" : "nein") (\(value?.count ?? -1) Zeichen), Cursor \(range.location), Ort des Cursors \(at), Rahmen \(frame)")
print("   Wert: \((value ?? "nil").suffix(160).replacingOccurrences(of: "\n", with: "⏎"))")
