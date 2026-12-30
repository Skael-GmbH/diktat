import Foundation

public struct Segment: Codable, Equatable {
    public var start: Double
    public var end: Double
    public var voiced: Double
    public var text: String?
    public var engine: String?

    public init(start: Double, end: Double, voiced: Double, text: String? = nil, engine: String? = nil) {
        self.start = start; self.end = end; self.voiced = voiced; self.text = text; self.engine = engine
    }
}

public struct Recording: Codable, Identifiable {
    public enum Status: String, Codable { case recording, transcribing, done, failed, empty }
    public var id: String
    public var startedAt: Date
    public var duration: Double = 0
    public var segments: [Segment] = []
    public var status: Status = .recording
    public var note: String?
    public var gap: Double?       // so viele Sekunden lief die Aufnahme ohne Ton (Mikrofon weg, Platte voll)

    public init(id: String, startedAt: Date) { self.id = id; self.startedAt = startedAt }

    public var text: String {
        segments.sorted { $0.start < $1.start }.compactMap(\.text).filter { !$0.isEmpty }.joined(separator: " ")
    }
    /// So lange hat zuletzt niemand gesprochen. Ein Abschnitt ohne Antwort zaehlt nicht als still.
    public var quiet: Double { segments.reversed().prefix { $0.text?.isEmpty == true }.reduce(0) { $0 + $1.end - $1.start } }
    public var usedLocal: Bool { segments.contains { $0.engine == "lokal" } }
}

public enum Paths {
    /// Je App-Name ein Ordner: so laesst sich der Erststart unter anderem Namen proben, ohne die eigenen Aufnahmen anzufassen.
    public static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Diktat"
    public static let base = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/\(name)", isDirectory: true)
    public static var recordings = base.appendingPathComponent("Aufnahmen", isDirectory: true)
    public static let model = base.appendingPathComponent("Modell/ggml-large-v3-q5_0.bin")
    public static let key = base.appendingPathComponent("openrouter.key")
    public static let clips = base.appendingPathComponent("Zwischenablage", isDirectory: true)
    public static let words = base.appendingPathComponent("woerter.txt")
    public static let log = base.appendingPathComponent("diktat.log")
    public static func dir(_ id: String) -> URL { recordings.appendingPathComponent(id, isDirectory: true) }
    public static func audio(_ id: String) -> URL { dir(id).appendingPathComponent("audio.wav") }
}

/// Ablage auf der Platte: je Aufnahme ein Ordner mit audio.wav und meta.json. Nur vom Haupt-Thread benutzen.
/// ponytail: raeumt nie auf (ca. 2 MB je Minute). Alte Ordner loeschen, wenn der Platz mal stoert.
public final class Store: ObservableObject {
    @Published public private(set) var items: [Recording] = []
    static let shown = 5000

    public init() {}

    public func load() {
        let dirs = ((try? FileManager.default.contentsOfDirectory(atPath: Paths.recordings.path)) ?? []).sorted(by: >)
        items = dirs.prefix(Self.shown).compactMap { id in
            if let data = try? Data(contentsOf: Paths.dir(id).appendingPathComponent("meta.json")),
               let rec = try? JSONDecoder().decode(Recording.self, from: data) { return rec }
            // Audio ohne lesbare Metadaten: trotzdem anbieten, nie verstecken.
            guard FileManager.default.fileExists(atPath: Paths.audio(id).path) else { return nil }
            return Recording(id: id, startedAt: Self.format.date(from: String(id.prefix(19))) ?? Date())
        }
    }

    static let format: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd_HH-mm-ss"; return f
    }()

    public func create() throws -> Recording {
        let now = Date()
        let id = Self.format.string(from: now) + "-" + String(UUID().uuidString.prefix(4)).lowercased()
        try FileManager.default.createDirectory(at: Paths.dir(id), withIntermediateDirectories: true)
        let rec = Recording(id: id, startedAt: now)
        save(rec)
        return rec
    }

    public func get(_ id: String) -> Recording? { items.first { $0.id == id } }

    public func update(_ id: String, _ change: (inout Recording) -> Void) {
        guard var rec = get(id) else { return }
        change(&rec)
        save(rec)
    }

    public func save(_ rec: Recording) {
        if let i = items.firstIndex(where: { $0.id == rec.id }) { items[i] = rec } else { items.insert(rec, at: 0) }
        do { try JSONEncoder().encode(rec).write(to: Paths.dir(rec.id).appendingPathComponent("meta.json"), options: .atomic) }
        catch { Log.write("meta.json \(rec.id): \(error.localizedDescription)") }
    }

    /// Nur fuer versehentliche Taps ohne Sprache.
    public func discard(_ id: String) {
        items.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: Paths.dir(id))
    }
}

/// Protokoll ohne Diktat-Inhalte.
public enum Log {
    private static let queue = DispatchQueue(label: "log")
    public static func write(_ line: String) {
        let text = "\(ISO8601DateFormatter().string(from: Date())) \(line)\n"
        queue.async {
            if let h = try? FileHandle(forWritingTo: Paths.log) {
                defer { try? h.close() }
                if let size = try? h.seekToEnd(), size > 2_000_000 { try? h.truncate(atOffset: 0) }
                try? h.write(contentsOf: Data(text.utf8))
            } else { try? Data(text.utf8).write(to: Paths.log) }
        }
    }
}
