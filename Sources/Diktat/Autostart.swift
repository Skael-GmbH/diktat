import AppKit
import DiktatCore
import ServiceManagement

/// Start bei der Anmeldung, und nach einem Absturz von selbst wieder. Wer aus dem Quelltext baut, bekommt das von install.sh.
@MainActor enum Autostart {
    nonisolated static let label = "de.skael.diktat"
    nonisolated static let byScript = FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist")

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

    /// Hat es jemand in den Systemeinstellungen abgeschaltet?
    nonisolated static var refused: Bool { !byScript && Bundle.main.bundlePath.hasPrefix("/Applications/") && SMAppService.agent(plistName: "\(label).plist").status == .requiresApproval }

    /// Der Dienst ist auf genau das Programm festgelegt, mit dem er angemeldet wurde. Nach einem Update schiesst macOS darum das neue ab, sobald
    /// launchd es startet („Code Signature Invalid“), und Diktat blieb weg, bis es jemand oeffnete. Also oeffnen wir es selbst, und `ensure` meldet den Dienst neu an.
    /// Das laeuft im Selbsttest der neuen Version, bevor die alte sie einsetzt: So kommen auch Versionen durch, die davon noch nichts wissen.
    /// Wartet auf das Ende der alten und tut nichts, wenn dann keine neue daliegt. `set -m`: eigene Prozessgruppe, sonst raeumt launchd den Helfer mit ab.
    nonisolated static func returnAfterUpdate() {
        guard Bundle.main.bundlePath == Paths.base.appendingPathComponent("Update/Diktat.app").path else { return }
        let script = """
        set -m; (while kill -0 $0; do sleep 3; done; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do sleep 1
        [ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' /Applications/Diktat.app/Contents/Info.plist)" = $1 ] || exit
        pgrep -U $(id -u) -x Diktat || open -g /Applications/Diktat.app; sleep 2; done) >/dev/null 2>&1 &
        """
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", script, "\(getppid())", "\(Updater.build)"]
        try? p.run(); p.waitUntilExit()
    }

    static func ensure(idle: @escaping () -> Bool) {
        guard Bundle.main.bundlePath.hasPrefix("/Applications/"), !byScript, ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] != label else { return }
        let agent = SMAppService.agent(plistName: "\(label).plist")
        // Hat es jemand in den Systemeinstellungen abgeschaltet, steht hier .requiresApproval: dann bleibt es aus.
        guard agent.status != .requiresApproval else { return }
        Task {
            while !idle() { try? await Task.sleep(for: .seconds(1)) }    // der Dienst beendet dieses Exemplar: nie mitten in ein Diktat
            // Schon angemeldet, aber nicht als Dienst gestartet: neu anmelden. Der Eintrag kann noch zu einer aelteren Signatur gehoeren.
            if agent.status == .enabled { try? await agent.unregister(); try? await Task.sleep(for: .seconds(1)) }
            do { try agent.register() } catch { Log.write("Autostart: \(error.localizedDescription)") }
        }
    }
}
