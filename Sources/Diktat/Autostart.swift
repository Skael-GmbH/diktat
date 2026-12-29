import AppKit
import DiktatCore
import ServiceManagement

/// Start bei der Anmeldung, und nach einem Absturz von selbst wieder. Wer aus dem Quelltext baut, bekommt das von install.sh.
@MainActor enum Autostart {
    nonisolated static let label = "de.skael.diktat"
    static let byScript = FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist")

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

    private static let began = NSRunningApplication.current.launchDate ?? Date()

    /// Wer vom Finder geoeffnet wurde und sofort endet, hinterlaesst dort „Das Programm ist nicht mehr geöffnet“ (-600). Also erst ankommen, dann gehen.
    static func leave() -> Never {
        guard !NSApplication.shared.isRunning else { exit(0) }
        NSApp.setActivationPolicy(.accessory)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { exit(0) }
        NSApp.run(); exit(0)
    }

    /// Es laeuft schon eins: Das soll sich zeigen, sonst sieht der Doppelklick aus, als taete er nichts.
    static let hello = Notification.Name("de.skael.diktat.zeigdich")
    static func greet() { DistributedNotificationCenter.default().postNotificationName(hello, object: nil, userInfo: nil, deliverImmediately: true) }

    /// Erst oeffnen, wenn dieses Exemplar weg ist, sonst holt macOS nur dieses hier nach vorn.
    static func reopen(_ path: String = Bundle.main.bundlePath, _ flag: String = "", eject: String = "") -> Never {
        _ = try? Process.run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "for i in $(seq 60); do kill -0 $3 2>/dev/null || break; sleep 0.1; done; sleep 0.3; open \"$0\" ${1:+--args \"$1\"} || { sleep 1; open \"$0\" ${1:+--args \"$1\"}; }; [ -d \"$2\" ] && hdiutil detach -quiet \"$2\"", path, flag, eject, "\(getpid())"])
        leave()
    }

    static func ensure(idle: @escaping () -> Bool) {
        guard Bundle.main.bundlePath.hasPrefix("/Applications/"), !byScript, ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] != label else { return }
        let agent = SMAppService.agent(plistName: "\(label).plist")
        // Hat es jemand in den Systemeinstellungen abgeschaltet, steht hier .requiresApproval: dann bleibt es aus.
        guard agent.status != .requiresApproval else { return }
        Task {
            // Der Dienst beendet dieses Exemplar. Haelt macOS es da noch fuer „wird geoeffnet“, meldet der Finder Fehler -600: „nicht mehr geöffnet“.
            try? await Task.sleep(for: .seconds(max(0, 10 - Date().timeIntervalSince(began))))
            while !idle() { try? await Task.sleep(for: .seconds(1)) }    // nie mitten in ein Diktat
            // Schon angemeldet, aber nicht als Dienst gestartet: neu anmelden. Der Eintrag kann noch zu einer aelteren Signatur gehoeren.
            if agent.status == .enabled { try? await agent.unregister(); try? await Task.sleep(for: .seconds(1)) }
            do { try agent.register() } catch { Log.write("Autostart: \(error.localizedDescription)") }
        }
    }
}
