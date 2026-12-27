import AppKit
@preconcurrency import ApplicationServices
import Carbon.HIToolbox
import ClipKit
import DiktatCore

/// `clipboard`: nicht eingefuegt, liegt aber bereit. `lost`: nicht einmal die Zwischenablage ging.
enum Delivery: Equatable { case pasted, clipboard(String), lost }

/// Bringt Text in das Feld, das gerade die Tastatur hat: Zwischenablage, Cmd+V, dann im Feld nachsehen.
/// Der Text bleibt danach in der Zwischenablage, damit man ihn noch einmal einfuegen kann.
@MainActor enum Paster {
    /// Chromium und Electron bauen ihren AX-Baum erst, wenn jemand fragt. Das braucht bis zu 2 s, darum schon beim Aufnahmestart.
    static func prepare() {
        guard Permissions.trusted, let app = NSWorkspace.shared.frontmostApplication, app != .current else { return }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        ax.async {
            limitWaiting()
            _ = element.read(kAXRoleAttribute)   // weckt Chrome und Verwandte
            // Nur falls noch aus: jedes Setzen stoesst in Electron eine neue Umschaltung an.
            if element.read("AXManualAccessibility") as? Bool == false {
                AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            }
        }
    }

    /// Nacheinander aufrufen: ein zweiter Text darf die Zwischenablage nicht tauschen, bevor der erste im Feld ist.
    static func deliver(_ text: String) async -> Delivery {
        let front = NSWorkspace.shared.frontmostApplication
        var field = FieldState()
        let result = await paste(text, into: front, &field)
        Log.write("Einfuegen: \(front?.bundleIdentifier ?? "?"), \(field.role ?? "kein Element"), \(result)")
        return result
    }

    private static func paste(_ text: String, into front: NSRunningApplication?, _ before: inout FieldState) async -> Delivery {
        let pasteboard = NSPasteboard.general
        var stop: String?, field: AXUIElement?
        if !Permissions.trusted { stop = "Freigabe „\(AccessGuide.listName)“ fehlt" }
        else if IsSecureEventInputEnabled() { stop = "Ein Programm sperrt gerade die Tastatureingabe" }
        else {
            let pid = front?.processIdentifier ?? 0
            (field, before) = await onAX { let f = focused(pid); return (f, f.map(state) ?? FieldState()) }
            if #available(macOS 27.3, *), await onAX({ refused(pid) }) { stop = "macOS lässt Diktat noch nicht in \(front?.localizedName ?? "diese App")" }
            else if kind(before, finder: front?.bundleIdentifier == "com.apple.finder") == .other { stop = "Kein Textfeld aktiv" }
        }

        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else { return .lost }
        pasteboard.addTypes([ClipStore.mine], owner: nil)    // steht schon als Diktat im Verlauf
        if let stop { return .clipboard(stop) }
        guard pressPaste() else { return .clipboard("Einfügen ließ sich nicht auslösen") }

        guard let field, before.readable else { return verdict(.unsure, before) }
        let start = Date()
        while true {
            try? await Task.sleep(nanoseconds: 50_000_000)
            let after = await onAX { state(field) }, look = judge(text, before, after), waited = Date().timeIntervalSince(start)
            // Terminals verraten nie, was ankam: da nicht laenger warten. Ein unveraendertes Feld bekommt eine ganze Sekunde.
            if look == .arrived || waited > (look == .unsure ? 0.35 : 1) { return verdict(look, before) }
        }
    }

    /// `.cgSessionEventTap`: hinter den Tastatur-Umbauern auf HID-Ebene und hinter dem Hardware-Zustand, eine gehaltene Fn-Taste
    /// kommt nicht dazu. Eigene Quelle ohne Sperrzeit: sonst schluckt macOS nach dem Posten 0,25 s lang echte Tasten.
    /// ponytail: Tastencode 9 ist V auf QWERTZ/QWERTY/AZERTY, nicht auf Dvorak. Dann ueber das Tastaturlayout suchen.
    private static func pressPaste() -> Bool {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false) else { return false }
        source.localEventsSuppressionInterval = 0
        for event in [down, up] { event.flags = .maskCommand; event.post(tap: .cgSessionEventTap) }
        return true
    }
}

// MARK: Entscheiden (rein, ohne System)

struct FieldState: Equatable {
    var role: String?          // nil = kein Element oder keine Antwort
    var editable = false
    var length: Int?           // UTF-16
    var caret: Int?            // Anfang der Auswahl
    var selected = 0

    var readable: Bool { length != nil || caret != nil }
}

extension Paster {
    enum Kind { case field, other, unknown }
    enum Look { case arrived, unchanged, unsure }

    /// Lag der Cursor in einem Textfeld und spricht nichts dagegen, gilt es als eingefuegt. Ohne Textfeld lieber der Hinweis.
    nonisolated static func verdict(_ look: Look, _ s: FieldState) -> Delivery {
        switch look {
        case .arrived: .pasted
        case .unchanged: .clipboard("Das Feld hat den Text nicht angenommen")
        case .unsure: s.role == nil || (s.role == "AXWebArea" && !s.editable) ? .clipboard("Kein Textfeld aktiv") : .pasted
        }
    }

    nonisolated private static let fields: Set = ["AXTextField", "AXTextArea", "AXComboBox"]
    /// Nur was sicher keinen Text nimmt. Gruppen, Webseiten und Tabellenzellen bleiben unbekannt: dort steckt oft doch ein Editor.
    nonisolated private static let others: Set = [
        "AXButton", "AXPopUpButton", "AXMenuButton", "AXCheckBox", "AXRadioButton", "AXRadioGroup", "AXSlider", "AXIncrementor",
        "AXDisclosureTriangle", "AXColorWell", "AXLink", "AXImage", "AXList", "AXTable", "AXOutline", "AXRow", "AXBrowser",
        "AXTabGroup", "AXToolbar", "AXMenu", "AXMenuItem", "AXMenuBar", "AXMenuBarItem",
    ]

    nonisolated static func kind(_ s: FieldState, finder: Bool) -> Kind {
        if let role = s.role, fields.contains(role) { return .field }
        if finder || others.contains(s.role ?? "") { return .other }   // Finder: auch Schreibtisch und leere Fenster
        return s.editable ? .field : .unknown
    }

    nonisolated static func judge(_ text: String, _ a: FieldState, _ b: FieldState) -> Look {
        if arrived(text, a, b) { return .arrived }
        // "Nicht angekommen" nur bei einem echten Editierfeld mit Inhalt. Terminals und Code-Editoren im Browser (xterm, Monaco)
        // zeigen ein leeres Hilfsfeld, das auch nach gelungenem Einfuegen leer bleibt; andere nennen keine Auswahl.
        if a == b, a.editable, a.caret != nil, let n = a.length, n > 0 { return .unchanged }
        return .unsure
    }

    /// Passt die Aenderung zur Laenge des Texts? "Irgendwas hat sich geaendert" reicht nicht: Terminals und Uhren laufen weiter.
    nonisolated private static func arrived(_ text: String, _ a: FieldState, _ b: FieldState) -> Bool {
        let n = text.utf16.count
        // Apps ergaenzen oder kuerzen Leerzeichen und schreiben Umbrueche anders.
        let slack = min(2, n / 4) + text.utf16.filter { $0 == 10 }.count
        func fits(_ d: Int?) -> Bool { d.map { $0 > 0 && abs($0 - n) <= slack } ?? false }
        let grown = a.length.flatMap { x in b.length.map { $0 - (x - a.selected) } }
        let moved = b.selected > 0 ? nil : a.caret.flatMap { x in b.caret.map { $0 - x } }
        if a.length != b.length { return fits(grown) || fits(moved) }
        return fits(moved) && (fits(grown) || b.length == nil)
    }
}

// MARK: Accessibility (antwortet die andere App nicht, blockiert jeder Aufruf: darum nie auf dem Haupt-Thread)

private let ax = DispatchQueue(label: "einfuegen.ax", qos: .userInitiated)

private func onAX<T>(_ work: @escaping () -> T) async -> T {
    await withCheckedContinuation { done in ax.async { limitWaiting(); done.resume(returning: work()) } }
}

/// Am systemweiten Element gesetzt gilt die Grenze fuer jeden AX-Aufruf dieses Prozesses. Vorgabe waeren 6 s.
private func limitWaiting() { AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25) }

/// Ab macOS 27.3 gibt es die Freigabe auch nur fuer einzelne Apps. Bei den anderen wirft macOS das Einfuegen stumm weg.
private func refused(_ pid: pid_t) -> Bool {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXRoleAttribute as CFString, &value) == .apiDisabled
}

/// Systemweit zuerst: Spotlight und Raycast haben die Tastatur, ohne vorderste App zu sein.
private func focused(_ pid: pid_t) -> AXUIElement? {
    let hit = AXUIElementCreateSystemWide().read(kAXFocusedUIElementAttribute)
        ?? AXUIElementCreateApplication(pid).read(kAXFocusedUIElementAttribute)
    return hit.map { $0 as! AXUIElement }
}

private func state(_ e: AXUIElement) -> FieldState {
    var s = FieldState(role: e.read(kAXRoleAttribute) as? String)
    guard s.role != nil else { return s }
    var settable = DarwinBoolean(false)
    AXUIElementIsAttributeSettable(e, kAXValueAttribute as CFString, &settable)
    s.editable = settable.boolValue || e.read("AXHighestEditableAncestor") != nil   // zweites: freie Editoren auf Webseiten
    s.length = e.read(kAXNumberOfCharactersAttribute) as? Int ?? (e.read(kAXValueAttribute) as? String)?.utf16.count
    var range = CFRange()
    if let value = e.read(kAXSelectedTextRangeAttribute), AXValueGetValue(value as! AXValue, .cfRange, &range) {
        s.caret = range.location; s.selected = range.length
    }
    return s
}

private extension AXUIElement {
    func read(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success ? value : nil
    }
}
