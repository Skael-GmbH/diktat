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
        case access(URL)    // Seite oeffnen und das Symbol zum Hineinziehen danebenlegen
        case globe          // stellt die App selbst um
        case key            // OpenRouter-Schluessel oder Einladungscode eintragen
        case model          // lokales Modell laden
        case quit(pid_t, String)    // das andere Programm beenden
        var label: String {
            switch self {
            case .globe: "Umstellen"
            case .key: "Zugang eingeben"
            case .model: "Laden (1,1 GB)"
            case .quit(_, let name): "\(name) beenden"
            case .access: "Freigeben"
            case .page: "Einstellungen öffnen"
            }
        }
    }
}

@MainActor enum Permissions {
    /// Hat Diktat die Freigabe? Nie `AXIsProcessTrusted` blind fragen: kennt macOS die App noch nicht, wirft schon die Frage seinen
    /// Dialog auf (gemessen auf 26.4). Die Vorfrage ist still, merkt sich aber womoeglich ein Nein; darum zaehlt auch die Meldung.
    static var trusted: Bool {
        if #available(macOS 27.3, *) { return AXIsProcessTrusted() }    // fragt dort nie, und die Vorfrage kennt „nur einzelne Apps“ nicht
        return (CGPreflightPostEventAccess() || listChanged) && AXIsProcessTrusted()
    }
    /// Jemand hat an der Liste etwas geaendert, seit Diktat zuletzt hineingeschaut hat.
    static var listChanged = false

    static func hurdles() -> [Hurdle] {
        [microphone(AVCaptureDevice.authorizationStatus(for: .audio), present: Recorder.microphone() != nil),
         accessibility(Permissions.trusted), disk(freeBytes()), globe(globeUsage()), clipboard(ClipStore.blocked)].compactMap { $0 }
    }

    /// Schon Beantwortetes fragt macOS nicht noch einmal. Ohne NSMicrophoneUsageDescription in der Info.plist beendet es die App hier.
    static func request(_ answered: @escaping @MainActor () -> Void = {}) {
        AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { MainActor.assumeIsolated { answered() } } }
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
                               detail: "Erst dann reagiert die Fn-Taste und dein Text landet im Feld.",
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
        case .quit(let pid, _): NSRunningApplication(processIdentifier: pid)?.terminate()
        case .globe:
            // Dasselbe wie Tastatur > „Globus-Taste drücken“ > „Keine Aktion“; activateSettings laesst es ohne Neuanmeldung gelten.
            let app = "com.apple.HIToolbox" as CFString
            CFPreferencesSetAppValue("AppleFnUsageType" as CFString, 0 as CFNumber, app)
            CFPreferencesAppSynchronize(app)
            _ = try? Process.run(URL(fileURLWithPath: "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings"), arguments: ["-u"])
        }
    }

    /// Fn gehoert ab jetzt dem Diktat, nicht mehr Emojis, Tastaturwechsel oder der Diktierfunktion von macOS.
    static func ownFn() { if globeUsage() != 0 { run(.globe) } }

    private static func globeUsage() -> Int? {
        let app = "com.apple.HIToolbox" as CFString
        CFPreferencesAppSynchronize(app)
        return CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, app) as? Int
    }

    static func clipboard(_ blocked: Bool) -> Hurdle? {
        !blocked ? nil : Hurdle(title: "Kopiertes fehlt im Verlauf", detail: "Erlaube Diktat das Einsetzen aus anderen Apps.",
                                fix: page("com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard"), blocking: false)
    }

    static func shots(_ denied: Bool) -> Hurdle? {
        !denied ? nil : Hurdle(title: "Screenshots fehlen im Verlauf", detail: "Schalte bei Diktat den Ordner ein, in dem sie liegen.",
                               fix: page("com.apple.settings.PrivacySecurity.extension?Privacy_FilesAndFolders"), blocking: false)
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
