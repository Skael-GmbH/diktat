import AVFoundation
import Network
import os

public enum Engine: String { case cloud = "OpenRouter", local = "lokal", ear = "Mac" }    // lokal: whisper, das alte Modell

public struct Transcript {
    public var text: String
    public var engine: Engine
    public init(text: String, engine: Engine) { self.text = text; self.engine = engine }
}

public enum Hindrance: Equatable { case noKey, keyRejected, noCredit, offline, noLocal }

/// Traegt den fertigen deutschen Grund, sichtbar ueber `localizedDescription`.
struct TranscriberError: LocalizedError {
    var reason: String
    var retry = false          // nochmal versuchen lohnt sich
    var wait = 0.0             // so lange bittet der Server zu warten
    var errorDescription: String? { reason }
}

/// Audio zu Text: der Mac zuerst, die Cloud, wenn er unsicher ist, haengt oder das Modell fehlt.
public final class Transcriber: @unchecked Sendable {
    /// Weniger Sprache gilt als Versehen, dafuer wird niemand gefragt. Gemessen: "Top." 0,16 s, ein Klick 0,04 s.
    public static let leastVoiced = 0.12
    public static func tidy(_ s: String) -> String { Answer.tidy(s) }
    public static func fluent(_ s: String) -> String { Answer.fluent(s) }
    public static func tidy(names: String, _ s: String) -> String { Answer.tidy(s, names: names) }
    static let hedge = 5.0     // so lange hat die Cloud allein Zeit
    static let tries = 4
    static let hint = "Diese Sprachnachricht mischt Deutsch und Englisch. Transkribiere jede Sprache wörtlich und behalte englische Fachbegriffe, Firmen- und Produktnamen im Original."
    /// Eigene Namen und Fachwoerter, siehe `Words`.
    static var names: String { Words.current.names.joined(separator: ", ") }
    /// Gemessen an 48 s echtem Diktat in lauter Umgebung (94 Woerter), in 12-s-Stuecken: gpt-transcribe 93 bis 94,
    /// gpt-4o-transcribe 47 bis 99, das liess ganze Saetze weg.
    static let model = "openai/gpt-transcribe"
    static var prompt: String { let names = names; return names.isEmpty ? hint : "\(hint) Eigennamen in dieser Schreibweise: \(names)." }

    private static let whisper = [Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/whisper-cli"), URL(fileURLWithPath: "/opt/homebrew/bin/whisper-cli")]
        .first { FileManager.default.isExecutableFile(atPath: $0.path) } ?? URL(fileURLWithPath: "/opt/homebrew/bin/whisper-cli")
    // Beide Variablen sind zum Testen da: tote Adresse, falscher Schluessel.
    private static let env = ProcessInfo.processInfo.environment
    /// Zwei Wege, ein Feld: der eigene OpenRouter-Schluessel geht nur an OpenRouter, ein Einladungscode nur an den Server des Gastgebers.
    private static func base(_ key: String) -> URL {
        URL(string: env["DIKTAT_BASE_URL"] ?? (key.hasPrefix("dk_") ? "https://diktat.skael.de/v1" : "https://openrouter.ai/api/v1"))!
    }
    public static var invited: Bool { key()?.hasPrefix("dk_") ?? false }
    public static func uses(_ code: String) -> Bool { key() == code }
    public static var access: String { key() == nil ? "keiner" : invited ? "Einladung" : "eigener Schlüssel" }

    /// Fehlerbericht an den Gastgeber. Zurueck kommt die Nummer, unter der er ihn findet.
    public func report(_ text: String) async throws -> Int {
        guard let number = try await host("bericht", ["text": text])["nummer"] as? Int else { throw TranscriberError(reason: "Server antwortet ohne Nummer") }
        return number
    }

    /// An den Gastgeber, nur mit seiner Einladung.
    public func host(_ path: String, _ body: [String: Any]) async throws -> [String: Any] {
        guard let key = Self.key(), Self.invited else { throw TranscriberError(reason: "Nur mit Einladungscode") }
        var request = URLRequest(url: Self.base(key).appendingPathComponent(path), timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let answer = try await send(request, limit: 15)
        guard answer.status == 200 else { throw TranscriberError(reason: "Server antwortet mit \(answer.status)") }
        return answer.json
    }
    private static let keyFile = env["DIKTAT_KEY_FILE"].map { URL(fileURLWithPath: $0) } ?? Paths.key

    public let ear = Ear()
    private let monitor: NWPathMonitor
    private let state = OSAllocatedUnfairLock(initialState: (online: true, noCredit: false))
    private let whisperBusy = OSAllocatedUnfairLock(initialState: false)

    public var onOnlineChange: ((Bool) -> Void)?
    public var online: Bool { state.withLock { $0.online } }
    public var metered: Bool { monitor.currentPath.isExpensive || monitor.currentPath.isConstrained }    // Hotspot, Datensparen

    public convenience init() { self.init(monitor: NWPathMonitor()) }

    init(monitor: NWPathMonitor) {   // im Test: Monitor auf eine Schnittstelle, die es nicht gibt = kein Netz
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let now = path.status == .satisfied
            let before = self.state.withLock { s in defer { s.online = now }; return s.online }
            if now != before { DispatchQueue.main.async { self.onOnlineChange?(now) } }
        }
        monitor.start(queue: DispatchQueue(label: "netz"))
    }

    deinit { monitor.cancel() }

    // MARK: Ablauf

    private enum Event { case late, hedge, enough, text(Engine, String), failed(Engine, TranscriberError) }

    public static func hearsVoice(_ pcm: Data) -> Bool { Voice.heard(pcm).map { $0 >= Voice.least } ?? true }

    /// Hat hier niemand gesprochen? Ja nur, wenn der ganze Abschnitt leiser ist als ein Fluestern UND die Erkennung keine Stimme findet.
    /// Jeder Zweifel heisst: transkribieren, das kostet 0,27 $ je Stunde. Gemessen am 27.12.2026: In lautem Laerm ueberhoeren Erkennung
    /// und lokales Modell ein einzelnes "Genau." (1 von 97), und die Cloud versteht noch, was 40 dB leiser ist als normal.
    public static func nothingSaid(_ pcm: Data, voiced: Double) -> Bool {
        voiced < leastVoiced && Voice.isStill(pcm) && !hearsVoice(pcm)
    }

    /// `sure`: Der Nutzer sagt, da war etwas. Dann wird nichts als Stille uebersprungen.
    public func transcribe(_ pcm: Data, voiced: Double, sure: Bool = false) async throws -> Transcript {
        if !sure, Self.nothingSaid(pcm, voiced: voiced) {
            Log.write(String(format: "Niemand spricht: %.1f s nicht gesendet", Double(pcm.count) / Double(Wav.bytesPerSecond)))
            return Transcript(text: "", engine: .cloud)
        }
        let started = Date(), seconds = Double(pcm.count) / Double(Wav.bytesPerSecond)
        // Einzelne Woerter ohne Vorlauf versteht die Cloud falsch ("Passt." wurde "Hast"), mit einer halben Sekunde Stille richtig.
        let edge = Data(count: seconds < 2 ? Wav.bytesPerSecond / 2 : 0), audio = edge + pcm + edge
        let flat = Answer.isFlat(pcm)
        func done(_ best: Answer) -> Transcript {
            Log.write(String(format: "%@: %d Wörter aus %.1f s Audio in %.2f s", best.engine.rawValue, best.keys.count, seconds, -started.timeIntervalSinceNow))
            return Transcript(text: Words.current.apply(Answer.fluent(best.text)), engine: best.engine)
        }
        var answers: [Engine: Answer] = [:], errors: [Engine: TranscriberError] = [:]
        let silent = OSAllocatedUnfairLock(initialState: false)    // die Cloud hat schon einmal nichts gehoert, die Nachfrage laeuft noch

        try await withThrowingTaskGroup(of: Event.self) { group in
            defer { group.cancelAll() }
            var running = 0, cloudTries = 0, called = false, hearing = false, earAsked = false, whisperAsked = false

            func ask(_ engine: Engine, after pause: Double = 0, _ work: @escaping () async throws -> String) {
                running += 1
                group.addTask {
                    try await Task.sleep(for: .seconds(pause))
                    do { return .text(engine, try await work()) } catch {
                        try Task.checkCancellation()
                        return .failed(engine, error as? TranscriberError ?? TranscriberError(reason: error.localizedDescription))
                    }
                }
            }
            func timer(_ after: Double, _ event: Event) {
                group.addTask { try await Task.sleep(for: .seconds(after)); return event }
            }
            func askCloud(after pause: Double = 0) {
                // Gesamtgrenze, damit auch ohne lokales Modell nichts ewig haengt.
                let left = started.addingTimeInterval(30 + 2 * seconds).timeIntervalSinceNow - pause
                guard cloudTries < Self.tries, left > 1 else { return }
                cloudTries += 1
                let nobody = answers[.ear]?.text.isEmpty == true    // hoert der Mac auch nichts, genuegt eine Antwort
                ask(.cloud, after: pause) {
                    let text = try await self.cloud(audio, limit: min(left, 15 + seconds))
                    guard !text.contains(where: \.isLetter), !nobody else { return text }
                    silent.withLock { $0 = true }
                    // Die Namensliste macht das Modell bei kurzem, schlechtem Ton zu streng: einmal ohne nachfragen. Aus Laerm wird auch so kein Text.
                    return (try? await self.cloud(audio, limit: min(left, 15 + seconds), named: false)) ?? text
                }
            }
            func callCloud() {
                guard !called else { return }
                called = true; askCloud(); timer(Self.hedge, .hedge)
            }
            func askEar() {
                hearing = true; earAsked = true
                let patient = called || !online
                ask(.ear) { try await self.ear.hear(pcm, limit: 20 + 2 * seconds, patient: patient) }
            }
            /// Was der Mac ohne die Cloud kann. Laeuft es schon oder ist es fertig, passiert nichts.
            func askLocal() {
                guard !hearing, answers[.ear] == nil, !whisperAsked else { return }
                if Ear.installed, !earAsked { return askEar() }
                whisperAsked = true
                guard Self.hasWhisper else { errors[.local] = TranscriberError(reason: "Modell fehlt"); return }
                ask(.local) { try await self.local(audio, limit: 30 + 2 * seconds) }
            }
            /// Unsicher, aber besser als nichts. Ohne Netz zaehlt auch ein leeres: Es kommt kein besseres mehr.
            func hasSpare() -> Bool { answers[.ear].map { !$0.text.isEmpty || !online } ?? false }

            // Der Mac zuerst. Braucht er laenger als sonst, kommt die Cloud dazu, und er rechnet weiter: ohne Netz ist er der einzige Weg.
            if online ? ear.ready && !sure : Ear.installed { askEar(); timer(1 + seconds / 20, .late) }
            else if online || !Self.hasLocal { callCloud() } else { askLocal() }

            while running > 0, let event = try await group.next() {
                switch event {
                case .late: if hearing { callCloud() }
                case .hedge: askLocal(); if hasSpare() { return }
                case .enough: return
                case .text(let engine, let raw):
                    running -= 1
                    if engine == .ear { hearing = false }
                    let answer = Answer(raw, engine: engine, voiced: voiced, flat: flat, heard: Self.hearsVoice(pcm))
                    answers[engine] = answer
                    if !answer.doubtful { return }
                    Log.write("\(engine.rawValue): Antwort zweifelhaft (\(answer.keys.count) Wörter, \(Int(voiced)) s Sprache)")
                    // Die andere Fassung holen; haengt eine, reicht die andere nach kurzer Frist.
                    switch engine {
                    case .ear: callCloud(); timer(2, .hedge); if voiced < 2 { timer(Self.hedge, .enough) }    // ein leerer Schnipsel haelt nicht den ganzen Text auf
                    case .cloud: askLocal(); if hearing { timer(Self.hedge, .enough) }
                    case .local: timer(Self.hedge, .enough)
                    }
                case .failed(let engine, let error):
                    running -= 1
                    errors[engine] = error
                    Log.write("\(engine.rawValue): \(error.reason)")
                    if engine == .ear { hearing = false; callCloud(); if errors[.cloud] != nil { askLocal() } }
                    if engine == .cloud {
                        askLocal()
                        if hasSpare() { return }
                        if error.retry { askCloud(after: max(pow(2, Double(cloudTries - 1)), min(error.wait, 10))) }
                    }
                }
            }
        }

        try Task.checkCancellation()
        // Kam die Nachfrage zu spaet, zaehlt die erste Antwort. Sonst bliebe ein "Hallo?" stehen, das der Mac aus einem Klicken gemacht hat.
        if answers[.cloud] == nil, silent.withLock({ $0 }) { Log.write("OpenRouter: Nachfrage zu spät, die erste Antwort zählt"); answers[.cloud] = Answer("", engine: .cloud, voiced: voiced, flat: flat, heard: Self.hearsVoice(pcm)) }
        guard let best = Answer.best(cloud: answers[.cloud], local: answers[.ear] ?? answers[.local]) else {
            let why = [Engine.cloud, .ear, .local].compactMap { e in errors[e].map { "\(e == .local ? "Lokal" : e.rawValue): \($0.reason)" } }
            throw TranscriberError(reason: why.joined(separator: ". "))
        }
        return done(best)
    }

    /// Bricht `work` nach `limit` Sekunden ab.
    private static func within<T: Sendable>(_ limit: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            defer { group.cancelAll() }
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: .seconds(limit))
                throw TranscriberError(reason: "keine Antwort nach \(Int(limit)) s", retry: true)
            }
            return try await group.next()!
        }
    }

    // MARK: Cloud

    private static func key() -> String? {
        let key = (try? String(contentsOf: keyFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        return key?.isEmpty == false ? key : nil
    }

    /// Eigener OpenRouter-Schluessel oder Einladungscode. Nur diese Formate: was sonst in der Zwischenablage lag, soll nie als Schluessel verschickt werden.
    public static func saveKey(_ typed: String, to file: URL? = nil) -> Bool {
        let key = typed.trimmingCharacters(in: .whitespacesAndNewlines), file = file ?? keyFile
        guard key.range(of: #"^(sk-or-[A-Za-z0-9_-]{20,}|dk_[A-Za-z0-9_-]{43})$"#, options: .regularExpression) != nil else { return false }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: file)    // neu anlegen, damit die Rechte von Anfang an stimmen
        return FileManager.default.createFile(atPath: file.path, contents: Data(key.utf8), attributes: [.posixPermissions: 0o600])
    }

    /// Das DMG von der Einladungsseite bringt den Code als Vermerk an der App mit. Danach kommt er weg: wer die App weitergibt, soll nicht
    /// den eigenen Zugang mitgeben. Eine neuere Einladung ersetzt eine aeltere, ein eigener Schluessel bleibt.
    public static func adoptInvitation(from app: String = Bundle.main.bundlePath, to file: URL? = nil) {
        var bytes = [UInt8](repeating: 0, count: 64)
        let n = getxattr(app, "de.skael.einladung", &bytes, bytes.count, 0, 0)
        guard n > 0 else { return }
        defer { removexattr(app, "de.skael.einladung", 0) }
        let code = String(decoding: bytes.prefix(n), as: UTF8.self)
        guard code.hasPrefix("dk_"), !code.hasSuffix("XXXXXXXX"), file != nil || key() == nil || invited, saveKey(code, to: file) else { return }
        if file == nil { Log.write("Einladung aus dem Download uebernommen") }
    }

    private func cloud(_ pcm: Data, limit: Double, named: Bool = true) async throws -> String {
        guard let key = Self.key() else { throw TranscriberError(reason: "Schlüssel fehlt") }
        let m4a = try? Self.m4a(pcm)   // klappt nicht (Platte voll)? Dann eben unkomprimiert.
        var request = URLRequest(url: Self.base(key).appendingPathComponent("audio/transcriptions"), timeoutInterval: limit)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = [
            "model": Self.model, "temperature": 0, "language": "de",
            "input_audio": ["data": (m4a ?? Wav.header(pcm.count) + pcm).base64EncodedString(), "format": m4a == nil ? "wav" : "m4a"],
        ]
        if named { body["prompt"] = Self.prompt }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: .withoutEscapingSlashes)

        let (json, status, wait) = try await send(request, limit: limit)
        if status == 200, let text = json["text"] as? String {
            state.withLock { $0.noCredit = false }
            return text
        }
        let message = (json["error"] as? [String: Any])?["message"] as? String ?? ""
        switch status {
        case 401: throw TranscriberError(reason: "Schlüssel abgelehnt")
        case 402,
             403 where message.localizedCaseInsensitiveContains("limit"):
            state.withLock { $0.noCredit = true }
            throw TranscriberError(reason: "Guthaben aufgebraucht")
        default:
            throw TranscriberError(reason: "Fehler \(status)", retry: [200, 408, 429].contains(status) || status >= 500, wait: wait)
        }
    }

    private func send(_ request: URLRequest, limit: Double) async throws -> (json: [String: Any], status: Int, wait: Double) {
        // Jeder Versuch auf frischer Verbindung (kostet gemessen 35 ms): eine alte ist nach WLAN-Wechsel oder Schlaf oft
        // tot, und URLSession.flush() baut entgegen der Doku keine neue auf.
        let session = URLSession(configuration: .ephemeral); defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await Self.within(limit) { try await session.data(for: request) }
            let http = response as? HTTPURLResponse
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            // OpenRouter meldet Fehler der Anbieter teils mit HTTP 200 und dem echten Code im Text.
            let status = (json["error"] as? [String: Any])?["code"] as? Int ?? http?.statusCode ?? 0
            return (json, status, http?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 0)
        } catch {
            try Task.checkCancellation()
            if error is TranscriberError { throw error }
            let code = (error as? URLError)?.code
            let reason = code == .notConnectedToInternet ? "kein Netz" : code == .timedOut ? "keine Antwort" : "keine Verbindung"
            throw TranscriberError(reason: reason, retry: true)
        }
    }

    private static func m4a(_ pcm: Data) throws -> Data {
        let url = temp("m4a"); defer { try? FileManager.default.removeItem(at: url) }
        guard let buffer = Wav.buffer(pcm) else { throw CocoaError(.fileWriteUnknown) }
        try autoreleasepool {   // die Datei ist erst fertig, wenn das Objekt weg ist
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Wav.rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000]
            try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatInt16, interleaved: true).write(from: buffer)
        }
        return try Data(contentsOf: url)
    }

    // MARK: Lokal

    public static var hasLocal: Bool { Ear.installed || hasWhisper }
    private static var hasWhisper: Bool {
        if ProcessInfo.processInfo.environment["DIKTAT_OHNE_WHISPER"] != nil { return false }    // Selbsttest: auf jedem Mac dasselbe Ergebnis
        return FileManager.default.isExecutableFile(atPath: whisper.path) && FileManager.default.fileExists(atPath: Paths.model.path)
    }

    private static func temp(_ suffix: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("diktat-\(UUID().uuidString).\(suffix)")
    }

    /// Laedt das Modell nur fuer diesen Lauf. Immer nur einer: zwei zugleich braeuchten doppelt Speicher und waeren nicht schneller.
    private func local(_ pcm: Data, limit: Double) async throws -> String {
        // ponytail: Warten im 50-ms-Takt, ohne feste Reihenfolge. Bei Bedarf durch eine Warteschlange ersetzen.
        while whisperBusy.withLock({ busy in defer { busy = true }; return busy }) { try await Task.sleep(for: .milliseconds(50)) }
        defer { whisperBusy.withLock { $0 = false } }

        let wav = Self.temp("wav"); defer { try? FileManager.default.removeItem(at: wav) }
        try (Wav.header(pcm.count) + pcm).write(to: wav)
        // Ohne -nt: damit verschluckt whisper an der 30-Sekunden-Grenze ganze Saetze. Die Zeitmarken fliegen unten raus.
        let out = try await Self.within(limit) {
            try await Self.run(["-m", Paths.model.path, "-l", "de", "-np", "-bs", "1", "-bo", "1", "--prompt", Self.names, "-f", wav.path])
        }
        return out.replacingOccurrences(of: #"\[[\d:.]+ --> [\d:.]+\]"#, with: " ", options: .regularExpression)
    }

    private static func run(_ arguments: [String]) async throws -> String {
        let process = Process(), out = Pipe()
        process.executableURL = whisper
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                process.terminationHandler = { p in
                    // Erst am Ende lesen reicht: eine Minute Text fuellt den Puffer (64 KB) nie.
                    let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    if p.terminationReason == .exit, p.terminationStatus == 0 { done.resume(returning: text) }
                    else { done.resume(throwing: TranscriberError(reason: "whisper beendet (\(p.terminationStatus))")) }
                }
                do { try process.run() } catch { process.terminationHandler = nil; done.resume(throwing: error); return }
                if Task.isCancelled { process.terminate() }   // Abbruch kam vor dem Start
            }
        } onCancel: { if process.isRunning { process.terminate() } }
    }

    // MARK: Warnen, bevor es schiefgeht

    public func check() async -> [Hindrance] {
        var found: [Hindrance] = []
        if let key = Self.key() {
            var request = URLRequest(url: Self.base(key).appendingPathComponent("key"), timeoutInterval: 8)
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            if !online { found.append(.offline) } else if let answer = try? await send(request, limit: 8) {
                let left = (answer.json["data"] as? [String: Any])?["limit_remaining"] as? Double
                if answer.status == 401 { found.append(.keyRejected) }
                else if left.map({ $0 < 0.01 }) ?? state.withLock({ $0.noCredit }) { found.append(.noCredit) }
            } else { found.append(.offline) }   // WLAN da, aber OpenRouter nicht erreichbar
        } else {
            found.append(.noKey)
            if !online { found.append(.offline) }
        }
        if !Self.hasLocal { found.append(.noLocal) }
        return found
    }

    public static func canTranscribe(_ h: [Hindrance]) -> Bool { h.allSatisfy { $0 == .noLocal } || !h.contains(.noLocal) }
}
