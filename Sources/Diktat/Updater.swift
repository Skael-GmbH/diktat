import AppKit
import DiktatCore
import Security

/// Holt neue Versionen von GitHub und tauscht die App aus, sobald gerade niemand etwas von ihr will.
/// Echt ist eine Version nur mit derselben Signatur wie die laufende: ein fremdes Paket auf GitHub genuegt nicht,
/// und die Freigaben fuer Mikrofon und Bedienungshilfen bleiben gueltig.
/// Nur Pakete aus release.sh tun das (DiktatUpdates in der Info.plist). Wer selbst baut, behaelt seinen Stand.
@MainActor final class Updater {
    enum Refusal: LocalizedError {
        case signer(OSStatus), version, broken(String)
        var errorDescription: String? {
            switch self {
            case .signer(let s): return "andere oder beschädigte Signatur (\(s))"
            case .version: return "nicht neuer als diese Version"
            case .broken(let why): return why
            }
        }
    }

    nonisolated static let page = URL(string: "https://github.com/Skael-GmbH/diktat/releases/latest")!
    nonisolated static let build = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
    static let enabled = Bundle.main.infoDictionary?["DiktatUpdates"] as? Bool == true && Bundle.main.bundlePath.hasPrefix("/Applications/")

    enum News { case loading(Int), current, failed(String), restarting }

    var isFree: () -> Bool = { false }         // es geht gerade kein Diktat verloren
    var isQuiet: () -> Bool = { false }        // niemand sitzt gerade davor
    var onNews: (News) -> Void = { _ in }      // nur nach „Jetzt aktualisieren“
    var onStuck: () -> Void = {}               // von selbst geht es nicht, der Nutzer muss einmal neu laden
    private var refused = 0                    // diesen Stand nicht jede Stunde neu laden
    private var busy = false
    private var waiting: Timer?
    private var hurry = false                  // jemand hat „Jetzt aktualisieren“ gewaehlt: nicht auf Ruhe warten
    private(set) var ready: (app: URL, version: Int)?    // geladen und geprueft

    /// `now`: Der Nutzer will es jetzt und bekommt eine Antwort. Laeuft gerade schon eine Suche, gilt es fuer die.
    func check(now: Bool = false) {
        guard Self.enabled else { return }
        if now { hurry = true; refused = 0 }
        if ready != nil { if now { wait() }; return }
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false; if ready == nil { hurry = false } }
            var latest = 0
            do {
                latest = try await number("latest/download")
                // Vorabversionen bekommt nur, wen der Gastgeber dafuer eingetragen hat. Gibt es gerade keine, zaehlt die normale.
                if Health.wantsEarly { latest = max(latest, (try? await number("download/vorab")) ?? 0) }
                guard latest > Self.build, latest != refused else { return tell(.current) }
                tell(.loading(latest))
                let app = try await Self.unpack(try await fetch("download/v\(latest)/Diktat.zip"))
                try await Task.detached { try Self.verify(app); try Self.trial(app) }.value
                Log.write("Version \(latest) geladen und geprueft, \(hurry ? "gleich" : "warte auf Ruhe")")
                ready = (app, latest); wait()
            } catch let error as Refusal {
                refused = latest; Log.write("Version \(latest) abgelehnt: \(error.localizedDescription)")
                if case .signer = error { onStuck() } else { tell(.failed(error.localizedDescription)) }
            } catch { Log.write("Update: \(error.localizedDescription)"); tell(.failed(error.localizedDescription)) }     // kein Netz und Aehnliches: naechste Stunde wieder
        }
    }

    private func tell(_ news: News) { if hurry { onNews(news) } }

    /// Eingesetzt wird nie mitten im Diktat, und von selbst erst, wenn gerade niemand am Mac ist.
    private func wait() {
        tell(.restarting)
        waiting?.invalidate()
        waiting = Timer.scheduledTimer(withTimeInterval: hurry ? 1 : 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let ready = self.ready, self.isFree(), self.hurry || self.isQuiet() else { return }
                self.install(ready.app, ready.version)
            }
        }
    }

    private func number(_ place: String) async throws -> Int {
        Int(String(decoding: try await fetch(place + "/version.txt"), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    private func fetch(_ path: String) async throws -> Data {
        let request = URLRequest(url: URL(string: "https://github.com/Skael-GmbH/diktat/releases/" + path)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        let (data, answer) = try await URLSession.shared.data(for: request)
        let status = (answer as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "GitHub antwortet mit \(status)"]) }
        return data
    }

    private nonisolated static func unpack(_ zip: Data) async throws -> URL {
        let dir = Paths.base.appendingPathComponent("Update"), file = dir.appendingPathComponent("Diktat.zip")
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try zip.write(to: file)
        guard run("/usr/bin/ditto", ["-x", "-k", file.path, dir.path], seconds: 60) == 0 else { throw Refusal.broken("Paket laesst sich nicht entpacken") }
        return dir.appendingPathComponent("Diktat.app")
    }

    /// Gleiche Signatur wie wir, jede Datei unveraendert, und wirklich neuer (sonst liesse sich eine alte Luecke zurueckholen).
    nonisolated static func verify(_ app: URL) throws {
        var me: SecCode?, mine: SecStaticCode?, rule: SecRequirement?, new: SecStaticCode?
        SecCodeCopySelf([], &me)
        guard let me, SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine,
              SecCodeCopyDesignatedRequirement(mine, [], &rule) == errSecSuccess, let rule else { throw Refusal.broken("eigene Signatur nicht lesbar") }
        var status = SecStaticCodeCreateWithPath(app as CFURL, [], &new)
        if status == errSecSuccess, let new {
            status = SecStaticCodeCheckValidity(new, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode), rule)
        }
        guard status == errSecSuccess else { throw Refusal.signer(status) }
        // Direkt aus der Datei: Bundle(url:) merkt sich, was frueher an diesem Pfad lag.
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard let theirs = Int(info?["CFBundleVersion"] as? String ?? ""), theirs > build else { throw Refusal.version }
    }

    /// Eine Version, die auf diesem Mac nicht startet, koennte niemand mehr aus der Ferne reparieren.
    private nonisolated static func trial(_ app: URL) throws {
        let code = run(app.appendingPathComponent("Contents/MacOS/Diktat").path, ["--test"], seconds: 120)
        guard code == 0 else { throw Refusal.broken("Selbsttest endet mit \(code)") }
    }

    private nonisolated static func run(_ path: String, _ args: [String], seconds: Double) -> Int32 {
        let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { if p.isRunning { p.terminate() } }
        p.waitUntilExit()
        return p.terminationStatus
    }

    private func install(_ app: URL, _ version: Int) {
        waiting?.invalidate(); waiting = nil; ready = nil; let asked = hurry; hurry = false
        let me = Bundle.main.bundleURL, new = me.deletingLastPathComponent().appendingPathComponent(".Diktat.neu.app"), files = FileManager.default
        do {
            try? files.removeItem(at: new)
            try files.copyItem(at: app, to: new)
            // Ein einziger Schritt: es gibt keinen Moment ohne App, auch nicht bei Stromausfall.
            guard renamex_np(new.path, me.path, UInt32(RENAME_SWAP)) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        } catch {
            try? files.removeItem(at: new)
            refused = version; Log.write("Version \(version) nicht eingesetzt: \(error.localizedDescription)")
            return onStuck()
        }
        try? files.removeItem(at: new); try? files.removeItem(at: app.deletingLastPathComponent())
        Log.write("Version \(version) eingesetzt, starte neu")
        if asked { UserDefaults.standard.set(true, forKey: "geradeAktualisiert"); UserDefaults.standard.synchronize() }    // `exit` wartet nicht aufs Schreiben
        exit(1)    // launchd startet den Dienst nach einem Fehler neu. Sonst oeffnet ihn der Helfer aus dem Selbsttest, siehe Autostart.returnAfterUpdate.
    }
}
