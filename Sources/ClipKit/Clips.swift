import AppKit
import UniformTypeIdentifiers

/// Etwas, das kopiert wurde. Lange Texte und Bilder liegen als eigene Datei daneben, `text` ist dann nur die Vorschau.
public struct Clip: Codable, Identifiable, Equatable {
    public enum Kind: String, Codable { case text, image, files }
    public let id: String
    public var at: Date
    public var kind: Kind
    public var text: String      // bei Dateien ein Pfad je Zeile, bei Bildern die Masse
    public var app: String?      // Bundle-ID, aus der kopiert wurde
    public var file: String?     // Datei im Ordner des Verlaufs
}

/// Alles, was je kopiert wurde. Eine Zeile JSON je Eintrag, nur angehaengt: ein Absturz kostet hoechstens die letzte Zeile.
/// Passwoerter bleiben draussen, sofern das Programm sie kennzeichnet (1Password, Passwoerter-App und andere tun das).
/// ponytail: haelt die Vorschauen aller Eintraege im Speicher (rund 5 MB je Jahr). Wird das zu viel: SQLite.
@MainActor public final class ClipStore: ObservableObject {
    @Published public private(set) var items: [Clip] = []    // neueste zuerst
    /// Selbst Hineingelegtes traegt diese Marke und wird nicht noch einmal aufgenommen.
    public static let mine = NSPasteboard.PasteboardType("de.skael.diktat")
    static let preview = 2000, imageDays = 30.0, biggest = 200_000_000    // roh: ein 6K-Schirm hat als TIFF 80 MB, als PNG dann wenige

    public var onTrouble: ((String) -> Void)?
    public var onAdd: ((Clip.Kind) -> Void)?
    private let dir: URL
    private var index: URL { dir.appendingPathComponent("verlauf.jsonl") }
    private var timer: Timer?
    private var shots: NSMetadataQuery?
    private var folder: FSEventStreamRef?
    private var taken: Set<String> = []       // schon uebernommen, denn Ordner und Spotlight melden beide
    private var seen = -1

    public init(_ dir: URL) {
        self.dir = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        load()
    }

    // MARK: Mitschreiben

    /// macOS meldet Kopiertes nicht, man kann nur den Zaehler ansehen. Das ist ein winziger Aufruf; gelesen wird erst, wenn er steigt.
    public func watch() {
        guard timer == nil else { return }
        seen = NSPasteboard.general.changeCount
        let t = Timer(timeInterval: 0.6, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look(.general) } }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        timer = t
        watchShots()
    }

    public func stop() { timer?.invalidate(); timer = nil; shots?.stop(); shots = nil; folder.map { FSEventStreamStop($0); FSEventStreamInvalidate($0); FSEventStreamRelease($0) }; folder = nil }

    /// Screenshots, die macOS als Datei ablegt (⇧⌘3, ⇧⌘4), kommen nie in die Zwischenablage. Spotlight kennt sie, egal in welchem Ordner,
    /// und meldet neue von selbst. Erst beim Lesen des ersten fragt macOS einmal, ob Diktat in den Ordner darf.
    private func watchShots() {
        let q = NSMetadataQuery()
        q.predicate = NSPredicate(format: "kMDItemIsScreenCapture == 1 AND kMDItemFSCreationDate >= %@", Date() as NSDate)
        q.searchScopes = [NSMetadataQueryLocalComputerScope]
        NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidUpdate, object: q, queue: .main) { [weak self] note in
            let new = (note.userInfo?[NSMetadataQueryUpdateAddedItemsKey] as? [NSMetadataItem] ?? []).compactMap { $0.value(forAttribute: NSMetadataItemPathKey) as? String }
            MainActor.assumeIsolated { for path in new { self?.shot(URL(fileURLWithPath: path)) } }
        }
        q.start()
        shots = q
        watchFolder()
    }

    /// Auf einem neuen Mac haengt Spotlight Stunden nach, und mancher hat es aus. Der Ordner selbst meldet sofort und ohne Freigabe.
    private func watchFolder() {
        let set = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") ?? "~/Desktop"
        let path = URL(fileURLWithPath: (set as NSString).expandingTildeInPath).resolvingSymlinksInPath().path
        var me = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        guard let stream = FSEventStreamCreate(nil, { _, info, _, paths, _, _ in
            let store = Unmanaged<ClipStore>.fromOpaque(info!).takeUnretainedValue()
            let new = (Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []).filter(ClipStore.looksLikeShot)
            guard !new.isEmpty else { return }
            // Erst der Name, dann die Marke in der Datei: Schon der Blick hinein kann macOS fragen lassen.
            Task.detached {
                for path in new where getxattr(path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0 { await store.shot(URL(fileURLWithPath: path)) }
            }
        }, &me, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
           FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)) else { return }
        FSEventStreamSetDispatchQueue(stream, .main); FSEventStreamStart(stream)
        folder = stream
    }

    /// „Bildschirmfoto 2026-12-28 um 17.22.51.png“: Datum und Uhrzeit stehen in jeder Sprache so da.
    public nonisolated static func looksLikeShot(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return !name.hasPrefix(".") && name.range(of: #"\d{4}-\d{2}-\d{2}\D.*\d{1,2}\.\d{2}\.\d{2}\D.*$"#, options: .regularExpression) != nil
    }

    public func shot(_ url: URL) {
        guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true else { return }    // auch Bildschirmvideos tragen die Marke
        guard taken.insert(url.path).inserted else { return }
        Task {
            // Nicht auf dem Haupt-Thread: Das Lesen wartet, solange die Frage von macOS offen ist.
            let got = await Task.detached { () -> Result<Data, Error> in Result { try Data(contentsOf: url) } }.value
            switch got {
            case .success(let data): image(data, png: url.pathExtension.lowercased() == "png", app: "com.apple.screenshot.launcher")
            case .failure(let error): onTrouble?("Screenshot nicht lesbar (\((error as NSError).code))")
            }
        }
    }

    private func image(_ data: Data, png: Bool, app: String?) {
        guard data.count < Self.biggest else { onTrouble?("Bild mit \(data.count / 1_000_000) MB ist zu gross"); return }
        Task {
            let made = await Task.detached { () -> (Data, String)? in
                guard let rep = NSBitmapImageRep(data: data), let out = png ? data : rep.representation(using: .png, properties: [:]) else { return nil }
                return (out, "\(rep.pixelsWide) × \(rep.pixelsHigh)")
            }.value
            if let made { add(.image, made.1, app: app, blob: made.0) } else { onTrouble?("Bild nicht lesbar") }
        }
    }

    /// Hat der Nutzer das Mitlesen in den Systemeinstellungen unterbunden (macOS 15.4+)? Dann nicht bei jedem Kopieren nachfragen lassen.
    public static var blocked: Bool {
        guard NSPasteboard.general.responds(to: NSSelectorFromString("accessBehavior")),
              let n = NSPasteboard.general.value(forKey: "accessBehavior") as? Int else { return false }
        return n == 1 || n == 3    // fragen, nie erlauben
    }

    /// Zugangsschluessel gehoeren in keinen Verlauf. Passwoerter erkennt man so nicht: die melden Passwortmanager selbst als geheim.
    public static func isSecret(_ s: String) -> Bool {
        let key = #"^\s*(sk-|dk_|[srp]k_(live|test)_|gh[opsu]_|github_pat_|glpat-|xox[abeprs]-|AKIA|AIza|ops_ey|eyJ[\w-]+\.eyJ)[\w.+/=-]{12,}\s*$|-----BEGIN [A-Z ]*PRIVATE KEY-----"#
        return s.range(of: key, options: .regularExpression) != nil
    }

    public func look(_ board: NSPasteboard) {
        guard board.changeCount != seen else { return }
        seen = board.changeCount
        let types = board.types ?? []
        guard !types.isEmpty, !types.contains(where: Self.skip.contains), !Self.blocked else { return }
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if types.contains(.fileURL), let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            add(.files, urls.map(\.path).joined(separator: "\n"), app: app)
        } else if let text = Self.text(board), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard !Self.isSecret(text) else { return }
            add(.text, text, app: app)
        } else if let type = [NSPasteboard.PasteboardType.png, .tiff].first(where: types.contains), let data = board.data(forType: type) {
            image(data, png: type == .png, app: app)
        }
    }

    /// Manche Programme legen nur formatierten Text oder nur eine Adresse ab. Bilder haben Vorrang vor beidem.
    private static func text(_ board: NSPasteboard) -> String? {
        if let plain = board.string(forType: .string) { return plain }
        guard board.availableType(from: [.png, .tiff]) == nil else { return nil }
        return board.data(forType: .rtf).flatMap { NSAttributedString(rtf: $0, documentAttributes: nil)?.string } ?? board.string(forType: .URL)
    }

    /// Passwoerter, Fluechtiges, Selbstgemachtes, und vom iPhone Kopiertes (das zu holen kann Sekunden dauern).
    private static let skip: Set<NSPasteboard.PasteboardType> = [
        mine, .init("org.nspasteboard.ConcealedType"), .init("org.nspasteboard.TransientType"), .init("org.nspasteboard.AutoGeneratedType"),
        .init("com.agilebits.onepassword"), .init("com.apple.is-remote-clipboard"),
    ]

    public func add(_ kind: Clip.Kind, _ text: String, app: String?, blob: Data? = nil, at: Date = Date()) {
        // Dasselbe noch einmal kopiert: der alte Eintrag rueckt nach oben, statt doppelt dazustehen.
        let short = String(text.prefix(Self.preview))
        if kind != .image, let old = items.first(where: { $0.kind == kind && $0.text == ($0.file == nil ? text : short) && fullText($0) == text }) {
            var moved = old; moved.at = at; moved.app = app
            return put(moved)
        }
        var clip = Clip(id: UUID().uuidString.lowercased(), at: at, kind: kind, text: text, app: app)
        if let data = blob ?? (text.utf16.count > Self.preview ? Data(text.utf8) : nil) {
            clip.file = clip.id + (kind == .image ? ".png" : ".txt")
            if kind != .image { clip.text = short }
            guard write({ try data.write(to: self.dir.appendingPathComponent(clip.file!), options: .atomic) }) else { return }
        }
        put(clip)
    }

    private func put(_ clip: Clip) {
        items.removeAll { $0.id == clip.id }
        items.insert(clip, at: items.firstIndex { $0.at <= clip.at } ?? items.count)
        append(clip)
        onAdd?(clip.kind)
    }

    // MARK: Benutzen

    public func image(_ clip: Clip) -> URL? { clip.kind == .image ? clip.file.map(dir.appendingPathComponent) : nil }

    /// Was sich als Bild zeigen laesst: ein kopiertes Bild oder eine einzelne Bilddatei, solange es sie noch gibt (so kopiert z. B. CleanShot).
    public func preview(_ clip: Clip) -> URL? {
        guard clip.kind == .files else { return image(clip) }
        let url = URL(fileURLWithPath: clip.text)
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image), type != .svg,
              FileManager.default.fileExists(atPath: clip.text) else { return nil }
        return url
    }

    public func fullText(_ clip: Clip) -> String {
        guard clip.kind == .text, let file = clip.file else { return clip.text }
        return (try? String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)) ?? clip.text
    }

    public func copy(_ clip: Clip) {
        let board = NSPasteboard.general
        var objects: [NSPasteboardWriting] = []
        switch clip.kind {
        case .text: objects = [item(fullText(clip).data(using: .utf8), .string)]
        case .image: objects = [item(image(clip).flatMap { try? Data(contentsOf: $0) }, .png)]
        case .files: objects = clip.text.split(separator: "\n").map { NSURL(fileURLWithPath: String($0)) }
        }
        board.clearContents()
        board.writeObjects(objects)
        board.addTypes([Self.mine], owner: nil)
        seen = board.changeCount
    }

    private func item(_ data: Data?, _ type: NSPasteboard.PasteboardType) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        if let data { item.setData(data, forType: type) }
        return item
    }

    public func remove(_ clip: Clip) {
        items.removeAll { $0.id == clip.id }
        rewrite()    // wirklich weg, nicht nur als geloescht vermerkt
        if let file = clip.file { try? FileManager.default.removeItem(at: dir.appendingPathComponent(file)) }
    }

    // MARK: Platte

    private func load() {
        var latest: [String: Clip] = [:], lines = 0
        for line in ((try? Data(contentsOf: index)) ?? Data()).split(separator: 10) {
            lines += 1
            guard let clip = try? JSONDecoder().decode(Clip.self, from: line) else { continue }
            latest[clip.id] = clip
        }
        items = latest.values.sorted { $0.at > $1.at }
        if lines > items.count + 200 { rewrite() }
        prune()
    }

    /// Text bleibt fuer immer. Bilder nur 30 Tage, sonst waechst der Ordner um Gigabytes.
    public func prune(now: Date = Date()) {
        let old = items.filter { $0.kind == .image && now.timeIntervalSince($0.at) > Self.imageDays * 86400 }
        guard !old.isEmpty else { return }
        items.removeAll { clip in old.contains { $0.id == clip.id } }
        rewrite()
        for clip in old { if let url = image(clip) { try? FileManager.default.removeItem(at: url) } }
    }

    private func append(_ clip: Clip) {
        guard var line = try? JSONEncoder().encode(clip) else { return }
        line.append(10)
        _ = write {
            if let h = try? FileHandle(forWritingTo: self.index) {
                defer { try? h.close() }
                try h.seekToEnd(); try h.write(contentsOf: line)
            } else { try line.write(to: self.index); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: self.index.path) }
        }
    }

    private func rewrite() {
        var out = Data()
        for clip in items.reversed() { if let line = try? JSONEncoder().encode(clip) { out += line; out.append(10) } }
        if write({ try out.write(to: self.index, options: .atomic) }) { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: index.path) }
    }

    private func write(_ work: () throws -> Void) -> Bool {
        do { try work(); return true } catch { onTrouble?(error.localizedDescription); return false }
    }
}

extension Clip {
    public static func test(_ text: String, at: Date, kind: Kind = .text, app: String? = nil) -> Clip { Clip(id: UUID().uuidString, at: at, kind: kind, text: text, app: app) }
}
