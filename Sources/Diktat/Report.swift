import AppKit
import AVFoundation
import DiktatCore

/// „Problem melden“: was man zur Fehlersuche braucht, und nichts, was jemand gesagt oder kopiert hat.
/// Der Nutzer sieht den vollstaendigen Bericht, bevor etwas den Mac verlaesst.
@MainActor enum Report {
    static func make(hurdles: [String], note: String = "") -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let mic = ["nicht gefragt", "gesperrt", "abgelehnt", "erlaubt"][min(3, max(0, AVCaptureDevice.authorizationStatus(for: .audio).rawValue))]
        let free = (try? Paths.base.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? -1
        let log = ((try? String(contentsOf: Paths.log, encoding: .utf8)) ?? "").split(separator: "\n").suffix(300).joined(separator: "\n")
        return scrub("""
        \(note.isEmpty ? "" : "Was ist passiert: \(note)\n\n")Diktat \(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?")), macOS \(ProcessInfo.processInfo.operatingSystemVersionString), \(model())
        Mikrofon \(mic), Bedienungshilfen \(Permissions.trusted ? "erlaubt" : "fehlen"), Zugang: \(Transcriber.access), lokales Modell \(Transcriber.hasLocal ? "da" : "fehlt"), frei \(free / 1_000_000_000) GB
        Hinweise: \(hurdles.isEmpty ? "keine" : hurdles.joined(separator: "; "))
        \(lastCrash().map { "\nLetzter Absturz:\n\($0)\n" } ?? "")
        \(log)
        """)
    }

    /// Doppelter Boden: im Protokoll stehen weder Schluessel noch Texte, Fehlermeldungen von macOS koennen aber Pfade mit dem Namen enthalten.
    static func scrub(_ s: String) -> String {
        s.replacingOccurrences(of: NSHomeDirectory(), with: "~")
            .replacingOccurrences(of: #"\b(sk-|dk_|Bearer )[\w-]{8,}"#, with: "[entfernt]", options: .regularExpression)
    }

    static func crash(_ text: String) -> String? {
        guard let cut = text.firstIndex(of: "\n"), let d = (try? JSONSerialization.jsonObject(with: Data(text[cut...].utf8))) as? [String: Any] else { return nil }
        let images = d["usedImages"] as? [[String: Any]] ?? [], threads = d["threads"] as? [[String: Any]] ?? [], i = d["faultingThread"] as? Int ?? 0
        let frames = threads.indices.contains(i) ? threads[i]["frames"] as? [[String: Any]] ?? [] : []
        let what = d["exception"] as? [String: Any] ?? [:], end = d["termination"] as? [String: Any] ?? [:], bundle = d["bundleInfo"] as? [String: Any] ?? [:]
        let lines = frames.prefix(15).map { f -> String in
            let n = f["imageIndex"] as? Int ?? -1, image = images.indices.contains(n) ? images[n]["name"] as? String : nil
            return "  \(image ?? "?") \(f["symbol"] as? String ?? "+\(f["imageOffset"] as? Int ?? 0)")"
        }
        return (["\(d["captureTime"] ?? "?") \(what["type"] ?? "?") \(what["signal"] ?? "")", "  Version \(bundle["CFBundleVersion"] ?? "?"), gestartet \(d["procLaunch"] ?? "?") von \(d["parentProc"] ?? "?"), \(end["namespace"] ?? "?"): \(end["indicator"] ?? "?")"] + lines).joined(separator: "\n")
    }

    static func lastCrash() -> String? {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let last = files.filter { $0.lastPathComponent.hasPrefix("Diktat-") && $0.pathExtension == "ips" }.max { $0.lastPathComponent < $1.lastPathComponent }
        return last.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.flatMap(crash)
    }

    static func model() -> String {
        var size = 0; sysctlbyname("hw.model", nil, &size, nil, 0)
        var name = [CChar](repeating: 0, count: max(1, size)); sysctlbyname("hw.model", &name, &size, nil, 0)
        return String(cString: name)
    }

    /// Zeigt den Bericht. Zurueck kommt der Text, den der Nutzer abschicken will, sonst nichts.
    @MainActor static func ask(hurdles: [String]) -> String? {
        let (alert, note) = panel(hurdles: hurdles)
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn ? make(hurdles: hurdles, note: note.stringValue) : nil
    }

    @MainActor static func panel(hurdles: [String]) -> (NSAlert, NSTextField) {
        let note = NSTextField(frame: NSRect(x: 0, y: 188, width: 460, height: 24)), scroll = NSTextView.scrollableTextView(), alert = NSAlert()
        note.placeholderString = "Was ist passiert?"
        scroll.frame = NSRect(x: 0, y: 0, width: 460, height: 180); scroll.borderType = .bezelBorder
        let view = scroll.documentView as! NSTextView
        view.isEditable = false; view.font = .monospacedSystemFont(ofSize: 10, weight: .regular); view.string = make(hurdles: hurdles)
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 212)); box.addSubview(note); box.addSubview(scroll)
        alert.messageText = "Problem melden"
        alert.informativeText = "Das hier wird geschickt, sonst nichts. Aufnahmen, Texte und Kopiertes bleiben auf deinem Mac."
        alert.accessoryView = box
        // Ohne Einladung gibt es keinen Empfaenger: dann in die Zwischenablage, fuer eine Meldung auf GitHub.
        alert.addButton(withTitle: Transcriber.invited ? "Senden" : "Kopieren"); alert.addButton(withTitle: "Abbrechen")
        alert.window.initialFirstResponder = note
        return (alert, note)
    }
}
