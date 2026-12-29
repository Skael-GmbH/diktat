import AppKit
import CryptoKit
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
    public nonisolated static let mine = NSPasteboard.PasteboardType("de.skael.diktat")
    static let preview = 2000, imageDays = 30.0, biggest = 200_000_000    // roh: ein 6K-Schirm hat als TIFF 80 MB, als PNG dann wenige

    public var onTrouble: ((String) -> Void)?
    public var onAdd: ((Clip.Kind) -> Void)?
    private let dir: URL
    private var index: URL { dir.appendingPathComponent("verlauf.jsonl") }
    private var timer: Timer?
    private var shots: NSMetadataQuery?
    private var folder: FSEventStreamRef?
    private var folders: Set<String> = [], beat = 0
    public private(set) var denied = false    // macOS laesst Diktat nicht in den Ordner der Screenshots
    private var taken: Set<String> = []       // schon uebernommen, denn Ordner und Spotlight melden beide
    private var seen = -1, tries = 0
    private var latest: (id: String, size: String, hash: SHA256Digest, at: Date, file: Bool)?    // Manche Programme kopieren ein Bild und legen es auch als Datei ab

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
        let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.poll() } }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
        watchShots()
    }

    public func stop() { timer?.invalidate(); timer = nil; shots?.stop(); shots = nil; folder.map { FSEventStreamStop($0); FSEventStreamInvalidate($0); FSEventStreamRelease($0) }; folder = nil }

    /// Screenshots, die macOS als Datei ablegt (⇧⌘3, ⇧⌘4), kommen nie in die Zwischenablage. Spotlight kennt sie, egal in welchem Ordner,
    /// und meldet neue von selbst. Erst beim Lesen des ersten fragt macOS einmal, ob Diktat in den Ordner darf.
    private func watchShots() {
        let q = NSMetadataQuery()
        q.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "kMDItemFSCreationDate >= %@", Date() as NSDate),
            NSCompoundPredicate(orPredicateWithSubpredicates: [NSPredicate(format: "kMDItemIsScreenCapture == 1")] + Self.tools.map { NSPredicate(format: "kMDItemFSName BEGINSWITH %@", $0) }),
        ])
        q.searchScopes = [NSMetadataQueryLocalComputerScope]
        NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidUpdate, object: q, queue: .main) { [weak self] note in
            let new = (note.userInfo?[NSMetadataQueryUpdateAddedItemsKey] as? [NSMetadataItem] ?? []).compactMap { $0.value(forAttribute: NSMetadataItemPathKey) as? String }
            MainActor.assumeIsolated { for path in new { self?.shot(URL(fileURLWithPath: path)) } }
        }
        q.start()
        shots = q
        watchFolder()
    }

    private static func places() -> Set<String> {
        let all = [UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"), UserDefaults(suiteName: "pl.maketheweb.cleanshotx")?.string(forKey: "exportPath"), "~/Desktop"]
        return Set(all.compactMap { $0.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).resolvingSymlinksInPath().path } })
    }

    /// Auf einem neuen Mac haengt Spotlight Stunden nach, und mancher hat es aus. Der Ordner selbst meldet sofort und ohne Freigabe.
    private func watchFolder() {
        folder.map { FSEventStreamStop($0); FSEventStreamInvalidate($0); FSEventStreamRelease($0) }; folder = nil
        folders = Self.places()
        var me = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        guard let stream = FSEventStreamCreate(nil, { _, info, _, paths, _, _ in
            let store = Unmanaged<ClipStore>.fromOpaque(info!).takeUnretainedValue()
            let new = (Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []).filter(ClipStore.looksLikeShot)
            guard !new.isEmpty else { return }
            // Erst der Name, dann die Marke in der Datei: Schon der Blick hinein kann macOS fragen lassen.
            Task.detached {
                for path in new where ClipStore.fresh(path) {
                    let marked = getxattr(path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0, locked = !marked && errno == EPERM
                    if marked || locked || ClipStore.byTool(path) { await store.shot(URL(fileURLWithPath: path)) }    // gesperrt: `shot` sagt, woran es liegt
                }
            }
        }, &me, Array(folders) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
           FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)) else { return }
        FSEventStreamSetDispatchQueue(stream, .main); FSEventStreamStart(stream)
        folder = stream
    }

    /// „Bildschirmfoto 2026-12-28 um 17.22.51.png“: Datum und Uhrzeit stehen in jeder Sprache so da. Andere Programme erkennt man am Namen.
    public nonisolated static func looksLikeShot(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return !name.hasPrefix(".") && (byTool(path) || name.range(of: #"\d{4}-\d{2}-\d{2}\D.*\d{1,2}\.\d{2}\.\d{2}\D.*$"#, options: .regularExpression) != nil)
    }

    /// Umbenannt, bearbeitet oder verschoben meldet der Ordner auch. Gemeint ist nur, was gerade entstand.
    private nonisolated static func fresh(_ path: String) -> Bool {
        guard let made = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.creationDateKey]).creationDate else { return false }
        return Date().timeIntervalSince(made) < 60
    }

    /// Sie setzen die Marke von macOS nicht. „SCR-“ ist Shottr.
    nonisolated static let tools = ["CleanShot ", "SCR-", "Shottr", "Snagit", "Monosnap", "Xnapper", "Lightshot", "Skitch", "Capto", "Flameshot", "Gyazo", "Zight"]
    nonisolated static func byTool(_ path: String) -> Bool { let name = (path as NSString).lastPathComponent; return tools.contains { name.hasPrefix($0) } }

    public func shot(_ url: URL) {
        // Auch Bildschirmvideos tragen die Marke.
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) || type.conforms(to: .pdf), taken.insert(url.path).inserted else { return }
        Task {
            // Nicht auf dem Haupt-Thread: Das Lesen wartet, solange die Frage von macOS offen ist. Mancher schreibt noch, waehrend die Datei schon da ist.
            for pause in [0, 0.5, 1.5] {
                try? await Task.sleep(for: .seconds(pause))
                let got = await Task.detached { () -> Result<Data, Error> in Result { try Data(contentsOf: url) } }.value
                switch got {
                case .success(let data): denied = false; if await image(data, app: "com.apple.screenshot.launcher", file: true) { return }
                case .failure(let error):
                    taken.remove(url.path); denied = (error as? CocoaError)?.code == .fileReadNoPermission
                    onTrouble?("Screenshot nicht lesbar (\((error as NSError).code))"); return
                }
            }
            onTrouble?("Screenshot ist kein Bild (.\(url.pathExtension))")
        }
    }

    /// Jedes Format, das macOS kennt, wird ein PNG. false = kein Bild.
    @discardableResult private func image(_ data: Data, app: String?, file: Bool = false) async -> Bool {
        guard data.count < Self.biggest else { onTrouble?("Bild mit \(data.count / 1_000_000) MB ist zu gross"); return true }
        guard let made = await Task.detached(operation: { Self.png(data).map { ($0.0, $0.1, SHA256.hash(data: $0.0)) } }).value else { return false }
        if let last = latest, last.hash == made.2 || (last.size == made.1 && last.file != file && Date().timeIntervalSince(last.at) < 5), var old = items.first(where: { $0.id == last.id }) {
            old.at = Date(); put(old)
            return true
        }
        add(.image, made.1, app: app, blob: made.0)
        if let new = items.first(where: { $0.kind == .image }) { latest = (new.id, made.1, made.2, Date(), file) }
        return true
    }

    private nonisolated static func png(_ data: Data) -> (Data, String)? {
        var rep = NSBitmapImageRep(data: data)
        if rep == nil, data.starts(with: Data("%PDF".utf8)), let page = NSPDFImageRep(data: data), page.bounds.width >= 1, page.bounds.height >= 1 {
            // Eine Seite in doppelter Groesse, damit Text lesbar bleibt.
            let k = min(2, 8000 / max(page.bounds.width, page.bounds.height)), size = NSSize(width: page.bounds.width * k, height: page.bounds.height * k)
            rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            guard let rep, let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
            NSColor.white.setFill(); NSRect(origin: .zero, size: size).fill(); page.draw(in: NSRect(origin: .zero, size: size))
            NSGraphicsContext.restoreGraphicsState()
        }
        guard let rep, let out = data.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? data : rep.representation(using: .png, properties: [:]) else { return nil }
        return (out, "\(rep.pixelsWide) × \(rep.pixelsHigh)")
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

    // MARK: Lesen

    enum Found: Equatable, Codable { case none, skip, text(String), files([String]), image(Data), picture(URL) }

    /// Immer auf dem Haupt-Thread: Zwei Faeden an einer Zwischenablage stuerzen in AppKit ab (gemessen, `_updateTypeCacheIfNeeded`).
    private func poll() {
        beat += 1
        if beat % 150 == 0, folder != nil, Self.places() != folders { watchFolder() }    // Screenshot-Ordner umgestellt
        let board = NSPasteboard.general, count = board.changeCount
        guard count != seen else { return }
        guard !Self.blocked else { seen = count; return }
        if Self.isRemote(board) {
            seen = count; tries = 0
            Task { await takeRemote(board, count) }
            return
        }
        let (found, types) = Self.read(board)
        // Leer heisst oft nur: noch nicht fertig. Manche leeren zuerst und legen dann ab, ohne dass der Zaehler noch einmal steigt.
        if found == .none, tries < 8 { tries += 1; return }
        tries = 0; seen = count
        if found == .none, !types.isEmpty { onTrouble?("Kopiertes nicht erkannt: \(types.filter { !$0.hasPrefix("dyn.") }.prefix(8).joined(separator: ", "))") }
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        Task { await take(found, app) }
    }

    /// Dasselbe an Ort und Stelle, fuer den Selbsttest.
    public func look(_ board: NSPasteboard) async {
        guard board.changeCount != seen else { return }
        seen = board.changeCount
        if Self.isRemote(board) { return await takeRemote(board, seen) }
        await take(Self.read(board).0, NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }

    private func take(_ found: Found, _ app: String?) async {
        switch found {
        case .none, .skip: break
        case .files(let paths): add(.files, paths.joined(separator: "\n"), app: app)
        case .text(let text): if !Self.isSecret(text) { add(.text, text, app: app) }
        case .image(let data): if await !image(data, app: app) { onTrouble?("Bild nicht lesbar") }
        case .picture(let url):
            let data = await Task.detached { try? Data(contentsOf: url) }.value
            if let data, await image(data, app: app) { return }
            add(.files, url.path, app: app)
        }
    }

    /// Woher, wenn es vom iPhone oder einem anderen Mac stammt
    public nonisolated static let remote = "com.apple.is-remote-clipboard"
    private static func isRemote(_ board: NSPasteboard) -> Bool { board.types?.contains(.init(remote)) == true }

    /// Der Inhalt kommt erst beim Lesen herueber, ein Foto braucht Sekunden, ein iPhone ausser Reichweite antwortet nie. So lange stuende die
    /// App, darum liest ein eigener kurzer Prozess: `Diktat --fern`.
    private func takeRemote(_ board: NSPasteboard, _ count: Int) async {
        let name = board.name.rawValue
        let found = await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                let reader = Process(), pipe = Pipe()
                reader.executableURL = Bundle.main.executableURL; reader.arguments = ["--fern", name, "\(count)"]; reader.standardOutput = pipe
                guard (try? reader.run()) != nil else { return done.resume(returning: [Found]()) }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                reader.waitUntilExit()
                done.resume(returning: (try? PropertyListDecoder().decode([Found].self, from: data)) ?? [])
            }
        }
        if found.isEmpty { onTrouble?("Vom iPhone kam nichts an") }
        for one in found { await take(one, Self.remote) }
    }

    /// Laeuft im eigenen Prozess und endet spaetestens nach 20 s.
    public nonisolated static func readRemote(_ name: String, _ count: Int) -> Data {
        alarm(20)
        let board = NSPasteboard(name: .init(name)), items = board.pasteboardItems ?? []
        // Mehrere Fotos auf einmal
        let photos = items.count < 2 ? [] : items.compactMap { item in pictures.first(where: item.types.contains).flatMap { item.data(forType: $0) } }
        var found = photos.count == items.count && !photos.isEmpty ? photos.map(Found.image) : [read(board).0]
        // Die Datei gehoert dem System und verschwindet mit dem naechsten Kopieren.
        if case .picture(let url) = found[0] { found = [(try? Data(contentsOf: url)).map(Found.image) ?? .none] }
        if board.changeCount != count { found = [.skip] }    // inzwischen wurde hier etwas anderes kopiert
        let out = PropertyListEncoder(); out.outputFormat = .binary
        return (try? out.encode(found.filter { $0 != .none })) ?? Data()
    }

    nonisolated static func read(_ board: NSPasteboard) -> (Found, [String]) {
        let types = board.types ?? [], names = types.map(\.rawValue)
        guard !types.isEmpty else { return (.none, []) }
        guard !types.contains(where: skip.contains) else { return (.skip, names) }
        let urls = types.contains(.fileURL) ? board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [] : []
        if let only = urls.first, urls.count == 1, fleeting(only.path), UTType(filenameExtension: only.pathExtension)?.conforms(to: .image) == true {
            return (.picture(only), names)    // Screenshot-Programme raeumen ihre Zwischendatei wieder weg
        }
        let picture = pictures.first(where: types.contains)
        if types.contains(.init(remote)), urls.count == 1, let picture, let data = board.data(forType: picture) { return (.image(data), names) }
        if !urls.isEmpty { return (.files(urls.map(\.path)), names) }
        let auto = types.contains(.init("org.nspasteboard.AutoGeneratedType"))
        let plain = (board.pasteboardItems ?? []).compactMap { $0.string(forType: .string) }.joined(separator: "\n")
        if !auto, !blank(plain), picture == nil || !address(plain) { return (.text(plain), names) }    // Tabellen legen neben den Text auch ein Bild davon
        if let picture, let data = board.data(forType: picture) { return (.image(data), names) }
        guard !auto else { return (.skip, names) }
        // Nur formatiert, oder nur eine Adresse
        let rich = board.data(forType: .rtf).flatMap { NSAttributedString(rtf: $0, documentAttributes: nil)?.string } ?? board.data(forType: .rtfd).flatMap { NSAttributedString(rtfd: $0, documentAttributes: nil)?.string }
        for text in [rich, board.string(forType: .html).map(bare), board.string(forType: .URL), board.string(forType: .init("public.utf16-plain-text"))] {
            if let text, !blank(text) { return (.text(text), names) }
        }
        // Auf einer Seite nur ein Bild markiert: Es liegt nur als Verweis da.
        if let html = board.string(forType: .html), let hit = html.range(of: #"(?i)<img\b[^>]*?\bsrc="https?://[^"]+"#, options: .regularExpression) {
            return (.text(bare(String(html[html[hit].range(of: "src=\"", options: [.backwards, .caseInsensitive])!.upperBound..<hit.upperBound]))), names)
        }
        // Leerzeichen kopiert, oder ein Objekt aus Figma und Verwandten: da ist nichts zu zeigen.
        return (types.contains(.string) || types.contains(.html) ? .skip : .none, names)
    }

    private nonisolated static let pictures: [NSPasteboard.PasteboardType] = [.png, .tiff, .init("public.jpeg"), .init("public.heic"), .init("org.webmproject.webp"), .init("com.compuserve.gif"), .pdf]
    private nonisolated static func blank(_ s: String) -> Bool { s.allSatisfy { $0.isWhitespace || $0 == "\u{FFFC}" } }
    private nonisolated static func address(_ s: String) -> Bool { !s.contains(where: \.isWhitespace) && s.range(of: #"^(https?|data|file|blob):"#, options: .regularExpression) != nil }
    /// Nicht ganz ~/Library: Dort liegen auch iCloud und Google Drive, und in fremde Container zu sehen laesst macOS fragen.
    public nonisolated static func fleeting(_ path: String) -> Bool { ["/Library/Application Support/", "/Library/Caches/", "/shared-pasteboard/", "/var/folders/", "/tmp/"].contains(where: path.contains) }

    /// HTML ohne WebKit: Das waere langsam und luede fremde Bilder nach.
    nonisolated static func bare(_ html: String) -> String {
        let text = html.replacingOccurrences(of: #"(?is)<(style|script|head)\b.*?</\1>|<!--.*?-->"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<br\s*/?>|</(p|div|li|tr|h\d)>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        return ((CFXMLCreateStringByUnescapingEntities(nil, text as CFString, nil) as String?) ?? text).replacingOccurrences(of: "&nbsp;", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Passwoerter, Fluechtiges, Selbstgemachtes. Vom iPhone kommt keine dieser Marken mit, ein dort kopiertes Passwort steht also im Verlauf (so gewollt).
    private nonisolated static let skip: Set<NSPasteboard.PasteboardType> = [
        mine, .init("org.nspasteboard.ConcealedType"), .init("org.nspasteboard.TransientType"),
        .init("com.agilebits.onepassword"),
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
