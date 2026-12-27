import AppKit
import DiktatCore
import ServiceManagement

/// Start bei der Anmeldung, und nach einem Absturz von selbst wieder. Wer aus dem Quelltext baut, bekommt das von install.sh.
@MainActor enum Autostart {
    static let byScript = FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/LaunchAgents/de.skael.diktat.plist")

    static func ensure() {
        let path = Bundle.main.bundlePath
        if path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") {
            let alert = NSAlert()
            alert.messageText = "Zieh Diktat zuerst in den Ordner „Programme“"
            alert.informativeText = "Danach dort öffnen."
            NSApp.activate(ignoringOtherApps: true); alert.runModal(); exit(0)
        }
        guard path.hasPrefix("/Applications/"), !byScript else { return }
        let agent = SMAppService.agent(plistName: "de.skael.diktat.plist")
        // Hat es jemand in den Systemeinstellungen abgeschaltet, steht hier .requiresApproval: dann bleibt es aus.
        guard agent.status == .notRegistered || agent.status == .notFound else { return }
        do { try agent.register() } catch { Log.write("Autostart: \(error.localizedDescription)") }
    }
}
