import AVFoundation
import ClipKit
import DiktatCore

/// Damit der Gastgeber merkt, dass etwas nicht geht, bevor jemand sich meldet: einmal je Stunde Version, Freigaben, Zaehler und
/// Fehlermeldungen. Nur mit Einladung. Nie Ton, Texte oder Kopiertes.
@MainActor enum Health {
    enum Count: String { case cloud, lokal, gescheitert, eingefuegt, danebengefuegt, kopiert, bild, merkfehler, fnGestohlen, haenger }
    private static let box = "zaehler", early = "vorabversionen"

    /// Zaehlt seit der Installation, nie zurueck: So geht nichts verloren, wenn eine Meldung ausfaellt.
    static func count(_ what: Count) {
        var all = UserDefaults.standard.dictionary(forKey: box) as? [String: Int] ?? [:]
        all[what.rawValue, default: 0] += 1
        UserDefaults.standard.set(all, forKey: box)
    }

    /// Bekommt dieser Mac neue Versionen vor allen anderen? Das stellt der Gastgeber je Person ein.
    static var wantsEarly: Bool { UserDefaults.standard.bool(forKey: early) }

    static func state(hurdles: [String], copies: Bool) -> [String: Any] {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        var state: [String: Any] = [
            "macos": "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)", "mac": Report.model(), "speicher": Int(ProcessInfo.processInfo.physicalMemory >> 30), "eingerichtet": Setup.done,
            "mikrofon": AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, "bedienungshilfen": Permissions.trusted,
            "lokales_modell": Transcriber.hasLocal, "dienst": Autostart.byScript ? "plist" : ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == Autostart.label ? "ja" : Autostart.refused ? "abgeschaltet" : "nein", "kopiertes": ClipStore.blocked ? "gesperrt" : copies ? "an" : "aus",
            "hinweise": hurdles, "zaehler": UserDefaults.standard.dictionary(forKey: box) ?? [:], "meldungen": troubles(),
        ]
        state["absturz"] = Report.lastCrash().map(Report.scrub)
        return state
    }

    static func send(_ transcriber: Transcriber, _ state: [String: Any]) {
        guard Transcriber.invited else { return }
        Task {
            // Schweigt der Server, versucht es die naechste Stunde wieder.
            if let answer = try? await transcriber.host("zustand", state), let now = answer["vorab"] as? Bool { UserDefaults.standard.set(now, forKey: early) }
        }
    }

    /// Die letzten Zeilen des Protokolls ohne das, was bei jedem Diktat dort steht.
    static func troubles(_ log: String? = nil) -> [String] {
        let usual = #"^\S+ ((OpenRouter|lokal): \d+ Wörter|Niemand spricht|Mikrofon .* an nach|Einfuegen: .* pasted$|gestartet|Globus-Taste|Version \d+ (geladen|eingesetzt)|Einladung|Einrichten|Freigabe)"#
        let text = log ?? (try? String(contentsOf: Paths.log, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").suffix(2000).filter { $0.range(of: usual, options: .regularExpression) == nil }.suffix(25).map { Report.scrub(String($0.prefix(240))) }
    }
}
