import AppKit
import DiktatCore
import ServiceManagement

/// Start bei der Anmeldung, und nach einem Absturz oder Update von selbst wieder: ueber eine Startdatei in ~/Library/LaunchAgents.
/// Nicht ueber SMAppService: Den legt macOS auf genau das Programm fest, das angemeldet wurde, und schiesst nach jedem Update das neue ab
/// („Launch Constraint Violation“). Auch neu anmelden half auf echten Macs nicht zuverlaessig. Auf Test-Macs ohne Systemschutz faellt das nicht auf.
@MainActor enum Autostart {
    nonisolated static let label = "de.skael.diktat"
    nonisolated static let isService = ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label
    nonisolated private static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    /// Von install.sh eingerichtet: launchd startet es auch nach „Beenden“ wieder.
    nonisolated static var keptAlive: Bool { NSDictionary(contentsOf: file)?["KeepAlive"] as? Bool == true }

    /// „Mit dem Mac starten“ unter „…“: an, bis es jemand abschaltet.
    nonisolated private(set) static var wanted: Bool {
        get { UserDefaults.standard.object(forKey: "mitMacStarten") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "mitMacStarten") }
    }
    nonisolated static let possible = Bundle.main.bundlePath.hasPrefix("/Applications/")

    /// Abschalten nimmt nur die Startdatei weg. Den laufenden Dienst zu beenden, beendete auch dieses Exemplar; er endet mit der Abmeldung.
    static func set(_ on: Bool, idle: @escaping () -> Bool) {
        wanted = on
        if !on { try? FileManager.default.removeItem(at: file); if !isService { Task { try? await old.unregister() } } }
        else if isService { try? writeFile() } else { ensure(idle: idle) }
    }

    /// Aus dem DMG oder aus „Downloads“ gestartet: in „Programme“ umziehen und dort weitermachen. Eine aeltere Version wird ersetzt.
    static func moveHome() {
        let me = Bundle.main.bundleURL, home = URL(fileURLWithPath: "/Applications/\(Paths.name).app"), files = FileManager.default
        let loose = ["/Volumes/", "/AppTranslocation/", NSHomeDirectory() + "/Downloads/", NSHomeDirectory() + "/Desktop/"].contains { me.path.contains($0) }
        guard loose, me.pathExtension == "app" else { return }
        let there = Int(NSDictionary(contentsOf: home.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String ?? "")
        if there.map({ $0 < Updater.build }) ?? true {
            let new = home.deletingLastPathComponent().appendingPathComponent(".\(Paths.name).neu.app")
            do {
                try? files.removeItem(at: new)
                try files.copyItem(at: me, to: new)
                // Der Nutzer hat das Oeffnen eben erlaubt. Mit dem Vermerk aus dem Netz fragte macOS fuer die Kopie noch einmal.
                try? Process.run(URL(fileURLWithPath: "/usr/bin/xattr"), arguments: ["-dr", "com.apple.quarantine", new.path]).waitUntilExit()
                NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? label).filter { $0 != .current }.forEach { $0.terminate() }
                guard (there == nil ? rename(new.path, home.path) : renamex_np(new.path, home.path, UInt32(RENAME_SWAP))) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
                try? files.removeItem(at: new)
            } catch {
                try? files.removeItem(at: new)
                let alert = NSAlert()
                alert.messageText = "Zieh Diktat in den Ordner „Programme“"
                alert.informativeText = "Öffne es danach dort. Von selbst ging es nicht: \(error.localizedDescription)"
                NSApp.activate(ignoringOtherApps: true); alert.runModal(); exit(0)
            }
        }
        reopen(home.path, eject: "/Volumes/Diktat")                  // das Image hat ausgedient
    }

    /// Erst oeffnen, wenn dieses Exemplar weg ist, sonst holt macOS nur dieses hier nach vorn.
    static func reopen(_ path: String = Bundle.main.bundlePath, _ flag: String = "", eject: String = "") -> Never {
        _ = try? Process.run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "sleep 1; open \"$0\" ${1:+--args \"$1\"}; [ -d \"$2\" ] && hdiutil detach -quiet \"$2\"", path, flag, eject])
        exit(0)
    }

    /// So waren Versionen bis 49 angemeldet.
    nonisolated private static var old: SMAppService { .agent(plistName: "\(label).plist") }
    /// Hat es jemand in den Systemeinstellungen abgeschaltet? Dann bleibt es aus.
    nonisolated static var refused: Bool {
        !isService && possible && (old.status == .requiresApproval || SMAppService.statusForLegacyPlist(at: file) == .requiresApproval)
    }

    /// Bis Version 49 startete launchd die neue Version nicht (siehe oben), und Diktat blieb weg, bis es jemand oeffnete. Das tut darum dieser Helfer.
    /// Er laeuft im Selbsttest der neuen Version, bevor die alte sie einsetzt: So kommen auch Versionen durch, die davon noch nichts wissen.
    /// Wartet auf das Ende der alten und tut nichts, wenn dann keine neue daliegt. `set -m`: eigene Prozessgruppe, sonst raeumt launchd den Helfer mit ab.
    nonisolated static func returnAfterUpdate() {
        guard Bundle.main.bundlePath == Paths.base.appendingPathComponent("Update/Diktat.app").path else { return }
        // Von macOS erfragt: Dienste aus SMAppService nennen ihr Programm in `ps` nur relativ („Contents/MacOS/Diktat“).
        var path = [CChar](repeating: 0, count: 4096); proc_pidpath(getppid(), &path, UInt32(path.count))
        let old = URL(fileURLWithPath: String(cString: path)).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = """
        set -m; (while kill -0 $0; do sleep 3; done; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do sleep 1
        [ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$2/Contents/Info.plist")" = $1 ] || exit
        pgrep -U $(id -u) -x Diktat || open -g "$2"; sleep 2; done) >/dev/null 2>&1 &
        """
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", script, "\(getppid())", "\(Updater.build)", old.path]
        try? p.run(); p.waitUntilExit()
    }

    /// Uebergibt an den Dienst. Der beendet dieses Exemplar beim Start (main.swift), darum nie mitten in ein Diktat.
    static func ensure(idle: @escaping () -> Bool) {
        guard possible, wanted, !isService else { return }
        Task {
            while !idle() { try? await Task.sleep(for: .seconds(1)) }
            await Task.detached { await install() }.value
        }
    }

    nonisolated private static func writeFile() throws {
        let program = Bundle.main.executablePath ?? ""
        guard (NSDictionary(contentsOf: file)?["ProgramArguments"] as? [String])?.first != program,
              var plist = NSDictionary(contentsOf: Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchAgents/\(label).plist")) as? [String: Any] else { return }
        plist["BundleProgram"] = nil; plist["ProgramArguments"] = [program]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: file, options: .atomic)
    }

    nonisolated private static func install() async {
        guard wanted, !refused else { return }
        if old.status == .enabled {
            Task { do { try await old.unregister() } catch { Log.write("Autostart, alte Anmeldung: \(error.localizedDescription)") } }
            for _ in 0..<50 where old.status == .enabled { try? await Task.sleep(for: .milliseconds(100)) }
        }
        do { try writeFile() } catch { return Log.write("Autostart, Startdatei: \(error.localizedDescription)") }
        let domain = "gui/\(getuid())"
        _ = launchctl("bootout", "\(domain)/\(label)")
        var answer = ""
        for _ in 0..<5 {    // das Abmelden braucht manchmal einen Moment
            try? await Task.sleep(for: .seconds(1))
            answer = launchctl("bootstrap", domain, file.path)
            if answer.isEmpty { break }
        }
        try? await Task.sleep(for: .seconds(15))    // laengst vorbei, wenn der Dienst uebernimmt
        let job = launchctl("print", "\(domain)/\(label)").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        Log.write("Autostart: Dienst uebernimmt nicht. \(answer) \(job.filter { $0.hasPrefix("state") || $0.hasPrefix("last exit") || $0.hasPrefix("path") || $0.hasPrefix("properties") }.joined(separator: ", "))")
    }

    nonisolated private static func launchctl(_ args: String...) -> String {
        let p = Process(), pipe = Pipe(); p.executableURL = URL(fileURLWithPath: "/bin/launchctl"); p.arguments = args; p.standardOutput = pipe; p.standardError = pipe
        do { try p.run() } catch { return error.localizedDescription }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); p.waitUntilExit()
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
