import AppKit
import AVFoundation
import ClipKit
import DiktatCore

/// Etwas fehlt, und das soll man wissen, bevor man spricht.
struct Hurdle: Equatable {
    var title: String
    var detail: String
    var fix: Fix?           // was der Knopf tut; nil = kein Knopf
    var blocking: Bool      // so geht Aufnehmen gar nicht

    enum Fix: Equatable {
        case page(URL)      // Seite oeffnen, der Rest ist dort klar
        case access(URL)    // Seite oeffnen und danebenschreiben, welcher Schalter gemeint ist
        case globe          // stellt die App selbst um
        case key            // OpenRouter-Schluessel oder Einladungscode eintragen
        case model          // lokales Modell laden
        var label: String { self == .globe ? "Umstellen" : self == .key ? "Zugang eingeben" : self == .model ? "Laden (1,1 GB)" : "Einstellungen öffnen" }
    }
}

@MainActor enum Permissions {
    static func hurdles() -> [Hurdle] {
        [microphone(AVCaptureDevice.authorizationStatus(for: .audio), present: Recorder.microphone() != nil),
         accessibility(AXIsProcessTrusted()), disk(freeBytes()), globe(globeUsage()), clipboard(ClipStore.blocked)].compactMap { $0 }
    }

    /// Fragt nacheinander, damit nie zwei Dialoge uebereinander liegen. Schon Beantwortetes fragt macOS nicht noch einmal.
    /// Ohne NSMicrophoneUsageDescription in der Info.plist beendet macOS die App hier.
    static func request(_ answered: @escaping @MainActor () -> Void = {}) {
        AVCaptureDevice.requestAccess(for: .audio) { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { answered() } }
            guard !AXIsProcessTrusted() else { return }
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        }
    }

    static func microphone(_ status: AVAuthorizationStatus, present: Bool) -> Hurdle? {
        switch status {
        case .notDetermined:
            Hurdle(title: "Mikrofon noch nicht erlaubt", detail: "macOS fragt gleich nach. Wähle „Erlauben“.", blocking: true)
        case .authorized:
            present ? nil : Hurdle(title: "Kein Mikrofon gefunden", detail: "Klapp das MacBook auf oder schließ eins an.",
                                   fix: page("com.apple.Sound-Settings.extension?input"), blocking: true)
        default:
            Hurdle(title: "Mikrofon gesperrt", detail: "Schalte Diktat unter „Mikrofon“ ein.",
                   fix: page("com.apple.settings.PrivacySecurity.extension?Privacy_Microphone"), blocking: true)
        }
    }

    static func accessibility(_ trusted: Bool) -> Hurdle? {
        trusted ? nil : Hurdle(title: "Diktat braucht deine Freigabe",
                               detail: "Schalte unter „Bedienungshilfen“ Diktat ein. Erst dann reagiert die Fn-Taste.",
                               fix: accessPage, blocking: false)
    }

    /// Die Fn-Taste zu verschlucken reicht nicht: Emoji-Fenster oder Tastaturwechsel haengen an einem zweiten Ereignis.
    static func globe(_ usage: Int?) -> Hurdle? {
        usage == 0 ? nil : Hurdle(title: "Fn öffnet noch das Emoji-Fenster", detail: "Ein Klick, dann gehört die Taste dem Diktat.",
                                  fix: .globe, blocking: false)
    }

    static let accessPage = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility").map(Hurdle.Fix.access)

    private static func askKey() {
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24)), alert = NSAlert()
        field.placeholderString = "sk-or-… oder dk_…"
        alert.messageText = "Dein Zugang"
        alert.informativeText = "Eigener OpenRouter-Schlüssel oder ein Einladungscode. Er bleibt auf diesem Mac."
        alert.accessoryView = field
        for title in ["Speichern", "Abbrechen", "Schlüssel holen"] { alert.addButton(withTitle: title) }
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        while true {
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                if Transcriber.saveKey(field.stringValue) { return }
                alert.informativeText = "Das passt nicht. Ein Schlüssel beginnt mit „sk-or-“, ein Einladungscode mit „dk_“."
            case .alertThirdButtonReturn: NSWorkspace.shared.open(URL(string: "https://openrouter.ai/settings/keys")!)    // Fenster kommt gleich wieder
            default: return
            }
        }
    }

    static func run(_ fix: Hurdle.Fix) {
        switch fix {
        case .page(let url): NSWorkspace.shared.open(url)
        case .access(let url): AccessGuide.shared.open(url)
        case .key: askKey()
        case .model: break    // macht die App, sie zeigt den Fortschritt
        case .globe:
            // Dasselbe wie Tastatur > „Globus-Taste drücken“ > „Keine Aktion“; activateSettings laesst es ohne Neuanmeldung gelten.
            let app = "com.apple.HIToolbox" as CFString
            CFPreferencesSetAppValue("AppleFnUsageType" as CFString, 0 as CFNumber, app)
            CFPreferencesAppSynchronize(app)
            _ = try? Process.run(URL(fileURLWithPath: "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings"), arguments: ["-u"])
        }
    }

    private static func globeUsage() -> Int? {
        let app = "com.apple.HIToolbox" as CFString
        CFPreferencesAppSynchronize(app)
        return CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, app) as? Int
    }

    static func clipboard(_ blocked: Bool) -> Hurdle? {
        !blocked ? nil : Hurdle(title: "Kopiertes fehlt im Verlauf", detail: "Erlaube Diktat das Einsetzen aus anderen Apps.",
                                fix: page("com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard"), blocking: false)
    }

    static func disk(_ free: Int64) -> Hurdle? {
        free >= 500_000_000 ? nil : Hurdle(title: "Festplatte fast voll",
                                           detail: "Noch \(free / 1_000_000) MB frei. Eine Minute Aufnahme braucht 2 MB.",
                                           fix: page("com.apple.settings.Storage"), blocking: free < 20_000_000)
    }

    /// statfs kennt loeschbaren Platz (Caches, Schnappschuesse) nicht. Den genauen, langsamen Wert darum nur holen, wenn es knapp aussieht.
    private static func freeBytes() -> Int64 {
        var fs = statfs()
        guard statfs(NSHomeDirectory(), &fs) == 0 else { return .max }
        let free = Int64(fs.f_bavail) * Int64(fs.f_bsize)
        guard free < 500_000_000 else { return free }
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return max(free, (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0)
    }

    private static func page(_ path: String) -> Hurdle.Fix? { URL(string: "x-apple.systempreferences:" + path).map(Hurdle.Fix.page) }
}
