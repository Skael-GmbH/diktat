# Diktat: Aufbau und Schnittstellen

Native Mac-App: Fn halten = sprechen, Text landet im aktiven Feld. Notch zeigt Zustand und Verlauf.
Ab macOS 14, Apple-Chip, Swift 6 im Sprachmodus 5, nur Command Line Tools, nur Apple-Frameworks (dazu whisper.cpp als eigenes Programm). Kein `@Observable`/`#Preview`/SwiftData (Makro-Plugins fehlen), sondern `ObservableObject`.

## Module (Grenzen erzwingt der Compiler)

| Modul | Aufgabe | kennt nicht |
|---|---|---|
| `DiktatCore` | aufnehmen, laufend speichern, schneiden, transkribieren | Fenster, Tasten, Einfuegen, NotchKit |
| `NotchKit` | die Notch als allgemeine Flaeche: Aktivitaet, Meldung, Aufklapp-Inhalt | Diktat, DiktatCore |
| `ClipKit` | alles Kopierte mitschreiben, ablegen, zurueckgeben | Diktat, NotchKit |
| `Diktat` | die App: Fn-Taste, Einfuegen, Ablauf, Verlaufsansicht | |

Warum so: Notch und Kern sollen sich spaeter in anderen Mac-Apps wiederverwenden lassen. Heute dafuer nichts
vorbauen: keine Plugin-Systeme, keine Protokolle mit nur einer Umsetzung. Nur saubere Grenzen.

Der Einladungsserver (`diktat.skael.de`) liegt in einem eigenen Repo. Er kennt den OpenRouter-Schluessel, die App nie.
Sein Download ist fuer alle `Einladung.dmg` der neuesten Version, nur der Code darin wird je Person ausgetauscht (`dmg.sh`, `Transcriber.adoptInvitation`).
Einmal je Stunde meldet jede eingeladene App ihren Zustand dorthin (`Health.swift`) und erfaehrt, ob sie Vorabversionen bekommt.
`bilder/` spielt den ersten Start auf einem frischen Mac bei GitHub durch und nimmt dabei jedes Fenster auf. Von dort sind die Bilder der Seite und der App.

## Regeln

- Laeuft 24/7. Im Leerlauf ca. 0 % CPU: kein Dauer-Timer (Ausnahme: ClipKit sieht alle 0,6 s auf den Zaehler der Zwischenablage, macOS meldet Kopiertes nicht), keine Animation, kein globaler Maus-Monitor, kein geladenes Modell,
  Mikrofon aus. Arbeit nur bei Fn-Druck oder wenn die Maus in die Notch faehrt.
- Nie eine Aufnahme verlieren. Audio liegt laufend auf der Platte; jeder Fehler ist sichtbar und wiederholbar.
- Warnen, BEVOR es schiefgeht (kein Mikro-Recht, kein Schluessel, kein Netz und kein lokales Modell, Platte voll).
- Diktat-Inhalte und Schluessel nie ins Log: das Log geht bei „Problem melden“ an den Gastgeber. Sichtbare Texte Deutsch, Du-Form, kurz, echte Umlaute.
- `AXIsProcessTrusted()` nur ueber `Permissions.trusted`: kennt macOS die App noch nicht, wirft schon die Frage einen Systemdialog auf.
  Nach jeder Aenderung am Erststart: Workflow „Frischer Mac“ laufen lassen und die Bilder ansehen, dazu `--bild <Ordner>`. Nach Aenderungen an der Fn-Taste: `--dieb`.
- Kleinster Code, der es kann. Kommentare nur fuers Warum. Bewusste Vereinfachung: `// ponytail: Grenze, Ausweg`.

## Schnittstelle NotchKit

```swift
public enum NotchTone { case neutral, live, good, warn, bad }

/// Laufender Zustand, kompakt links/rechts neben der Notch.
public struct NotchActivity {
    public enum Lead { case bars, spinner, check, symbol(String) }      // bars: Pegel ueber NotchController.level
    public var tone: NotchTone; public var lead: Lead
    public var since: Date?          // laeuft rechts als m:ss
    public var badge: String?        // SF-Symbol, z. B. "lock.fill" fuer Lock
    public var label: String?        // kurzer Text statt Zeit
}

/// Eine Meldung unter der Notch.
public struct NotchNotice {
    public var tone: NotchTone; public var symbol: String; public var title: String; public var detail: String?
    public var keys: [String]        // Tastenkappen, z. B. ["⌘","V"]
    public var sticky: Bool          // bleibt, bis gesehen (Maus drueber) oder ersetzt
    public var action: (title: String, run: () -> Void)?
}

@MainActor public final class NotchController {
    public init()
    public var level: Float                          // 0...1, darf 50x/s gesetzt werden
    public func setActivity(_ activity: NotchActivity?)
    public func notify(_ notice: NotchNotice)        // bad: Farbblitz, Wackeln, Haptik, Ton
    public func clearNotice(_ title: String? = nil)  // mit Titel: nur diese eine zuruecknehmen
    public func setContent<V: View>(_ content: V)    // Aufklapp-Inhalt bei Hover
    public var onOpenChange: ((Bool) -> Void)?
    public func close()                              // z. B. Esc im Suchfeld
}
```

## Schnittstelle Transcriber (DiktatCore)

```swift
public enum Engine: String { case cloud = "OpenRouter", local = "lokal" }
public struct Transcript { public var text: String; public var engine: Engine }
public enum Hindrance: Equatable { case noKey, keyRejected, noCredit, offline, noLocal }   // was gerade nicht geht

public final class Transcriber {
    public init()
    public var online: Bool { get }
    public var onOnlineChange: ((Bool) -> Void)?                    // Haupt-Thread
    /// PCM 16 kHz mono 16 Bit. Leerer Text = nichts gesprochen. Wirft nur, wenn Cloud UND lokal scheitern.
    public func transcribe(_ pcm: Data, voiced: Double) async throws -> Transcript
    public func check() async -> [Hindrance]                        // Schluessel, Guthaben, Netz, lokales Modell
    public static let leastVoiced: Double                           // darunter: nur nicht senden, wenn auch Voice.swift keine Stimme hoert und alles unter -60 dB liegt, ohne dass etwas herausragt. Test dazu: qualitaet/
    public static func canTranscribe(_ h: [Hindrance]) -> Bool      // mindestens ein Weg geht
}
```

## Schnittstelle Einfuegen und Rechte (Diktat)

```swift
enum Delivery: Equatable { case pasted, unsure, clipboard(String), lost }   // unsure: eingefuegt, aber nicht pruefbar; String = Grund; lost: Zwischenablage blockiert
@MainActor enum Paster {
    static func prepare()                                   // beim Aufnahmestart: AX-Baum von Electron-Apps wecken
    static func deliver(_ text: String) async -> Delivery   // bei unsure/clipboard bleibt der Text in der Zwischenablage
}
struct Hurdle: Equatable { var title: String; var detail: String; var fix: Fix?; var blocking: Bool }   // fix: Seite in den Einstellungen, Zugang eingeben, Modell laden
@MainActor enum Permissions {
    static func hurdles() -> [Hurdle]                       // Mikrofon, Bedienungshilfen, Platz auf der Platte; billig, synchron
    static func request(_ answered: @escaping @MainActor () -> Void)   // Dialog fuers Mikrofon
    static var trusted: Bool                                // Freigabe fuer Fn-Taste und Einfuegen, fragt still
}
```

## Verlaufsansicht (Diktat)

```swift
struct HistoryView: View {
    @ObservedObject var store: Store
    @ObservedObject var status: AppStatus       // siehe unten
    var copy: (Recording) -> Void; var regenerate: (Recording) -> Void; var reveal: (Recording) -> Void
    var fix: (Hurdle.Fix) -> Void; var more: () -> Void; var close: () -> Void
}
final class AppStatus: ObservableObject {
    @Published var runsLocal = false            // kein Netz, aber der Mac kann es selbst
    @Published var hurdles: [Hurdle] = []       // Warnkarten oben im Verlauf, mit Knopf zu den Einstellungen
    @Published var regenerating: Set<String> = []
}
```
