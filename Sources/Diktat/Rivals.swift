import AppKit
import CoreAudio

/// Wer hoert noch auf Fn? macOS fuehrt darueber kein Buch. Beweisen laesst es sich trotzdem: wer das Mikrofon mit unserer
/// Aufnahme oeffnet und mit ihr wieder schliesst, haengt an derselben Taste.
enum Rivals {
    /// Diktier-Apps, die auf Fn liegen koennen. Nur fuer den Hinweis beim Einrichten, nie als Beweis.
    private static let dictation = ["wispr", "whisper", "voiceink", "willow", "aqua voice", "typeless", "clicky", "spokenly", "monologue", "fluidvoice"]

    static func dictating() -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { app in
            app.activationPolicy != .prohibited && !ours(app) && dictation.contains { app.localizedName?.lowercased().contains($0) ?? false }
        }
    }

    /// Fremde Programme, die Tasten nicht nur mitlesen, sondern auch verschlucken koennen.
    static func swallowing() -> [NSRunningApplication] {
        var n: UInt32 = 0
        CGGetEventTapList(0, nil, &n)
        var taps = [CGEventTapInformation](repeating: .init(), count: Int(n))
        CGGetEventTapList(n, &taps, &n)
        let found = taps.prefix(Int(n)).filter { $0.enabled && $0.options == .defaultTap && $0.eventsOfInterest & 1 << CGEventMask(CGEventType.flagsChanged.rawValue) != 0 }
        return Array(Set(found.compactMap { owner($0.tappingProcess) }))
    }

    /// Prozesse, die gerade vom Mikrofon lesen. Dauert bis 90 ms, darum abseits des Haupt-Threads. Vor macOS 14.2 leer.
    static func recording() async -> Set<pid_t> {
        await Task.detached {
            let all: [AudioObjectID] = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
            return Set(all.filter { (read($0, kAudioProcessPropertyIsRunningInput) as [UInt32]).first == 1 }
                .compactMap { (read($0, kAudioProcessPropertyPID) as [pid_t]).first })
        }.value
    }

    /// Das Programm hinter einem Prozess, auch wenn ein Helfer in seinem Paket die Arbeit macht.
    static func owner(_ pid: pid_t) -> NSRunningApplication? {
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, 4096) > 0, let end = String(cString: path).range(of: ".app/") else { return nil }
        let home = String(cString: path)[..<end.lowerBound] + ".app"
        return NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == String(home) && !ours($0) }
    }

    /// Krisp geht von selbst ans Mikrofon, sobald irgendwer aufnimmt: kein Zeichen fuer eine Taste.
    private static func ours(_ app: NSRunningApplication) -> Bool {
        let id = app.bundleIdentifier ?? ""
        return app == .current || ["com.apple.", "ai.krisp.", Autostart.label].contains { id.hasPrefix($0) }
    }

    private static func read<T: ExpressibleByIntegerLiteral>(_ object: AudioObjectID, _ what: AudioObjectPropertySelector) -> [T] {
        var address = AudioObjectPropertyAddress(mSelector: what, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == 0, size > 0 else { return [] }
        var values = [T](repeating: 0, count: Int(size) / MemoryLayout<T>.stride)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &values) == 0 ? values : []
    }
}
