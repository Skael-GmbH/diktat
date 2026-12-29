import AppKit
import DiktatCore

let args = CommandLine.arguments
if args.count > 1, args[1].hasPrefix("--"), args[1] != Setup.again { SelfTest.run(Array(args.dropFirst())) }

Transcriber.adoptInvitation()
MainActor.assumeIsolated { Autostart.moveHome() }
let label = Bundle.main.bundleIdentifier ?? Autostart.label
let others = NSRunningApplication.runningApplications(withBundleIdentifier: label).filter { $0 != .current }
if !others.isEmpty {
    // Der Dienst (launchd) hat Vorrang vor einem per Doppelklick gestarteten Exemplar, sonst startete er endlos neu.
    guard ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label else { exit(0) }
    // Als Signal, nicht mit terminate(): Das schickt ein AppleEvent. Tut die App das, bevor NSApplication sie angemeldet hat, erreicht sie
    // selbst nie wieder eins, und der Finder sagt bei jedem Doppelklick „nicht mehr geöffnet“ (-600).
    others.forEach { kill($0.processIdentifier, SIGTERM) }
    for _ in 0..<60 where others.contains(where: { kill($0.processIdentifier, 0) == 0 }) { usleep(50_000) }
}
try? FileManager.default.createDirectory(at: Paths.recordings, withIntermediateDirectories: true)
let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { App() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
// Unsichtbar, aber noetig: ohne Bearbeiten-Menue gaebe es im Suchfeld kein Cmd+V, Cmd+A und Cmd+C.
let edit = NSMenu(title: "Bearbeiten"), root = NSMenu(), slot = NSMenuItem()
for (title, action, key) in [("Ausschneiden", "cut:", "x"), ("Kopieren", "copy:", "c"), ("Einsetzen", "paste:", "v"), ("Alles auswählen", "selectAll:", "a"), ("Widerrufen", "undo:", "z")] {
    edit.addItem(withTitle: title, action: Selector((action)), keyEquivalent: key)
}
slot.submenu = edit; root.addItem(slot); app.mainMenu = root
app.run()
