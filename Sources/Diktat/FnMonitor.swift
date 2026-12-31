import AppKit
import Carbon.HIToolbox
import DiktatCore

/// Hoert global auf die Fn-Taste. Braucht die Freigabe "Bedienungshilfen".
///
/// Solange der Abgriff steht, wartet macOS bei jedem Tastendruck auf seine Antwort, und alles dahinter (auch die Maus) staut sich.
/// Darum lebt er samt Zustand auf einem eigenen Faden, der sonst nichts tut: Haengt die App, laeuft der Mac weiter.
final class FnMonitor {
    // Beide kommen auf dem Haupt-Thread an.
    var onAction: ((FnGesture.Action) -> Void)?
    var onStolen: (() -> Void)?        // ein anderes Programm hat Fn verschluckt, bevor sie hier ankam
    var onLost: (() -> Void)?          // macOS hat den Abgriff abgeschaltet und er blieb es, weil die Freigabe fehlt
    private let loop: CFRunLoop
    private var gesture = FnGesture()
    private var tap: CFMachPort?
    private var witness: CFMachPort?   // liest Fn eine Ebene frueher mit, dort kommt niemand zuvor
    private var lastDown = 0.0
    private var keys: CFMachPort?      // alle Tasten, aber nur rund um ein Diktat eingeschaltet: sonst liefe jeder Anschlag hier durch
    private var quiet: Timer?
    private var resting = false        // nach einem Stau kurz aus, statt gleich in den naechsten zu laufen
    private var ateEnter = false, sawGlobe = false
    private var poll: Timer?
    private var sawDown = false
    private var downAt = 0.0           // wann Fn gedrueckt wurde, nach der Zeit der Taste
    private var gone: Double?          // seit wann die Taste laut System los ist, ohne dass das Loslassen hier ankam
    private let fnKey: Int64 = 63
    /// Schickt macOS beim Loslassen von Fn hinterher. Daran haengt das Emoji-Fenster, auch bei "Keine Aktion", solange laufende
    /// Programme noch die alte Einstellung kennen.
    private let globeKey: Int64 = 179

    init() {
        var found: CFRunLoop?
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread {
            found = CFRunLoopGetCurrent()
            RunLoop.current.add(Port(), forMode: .common)    // ohne Quelle endete die Schleife sofort
            ready.signal()
            while true { CFRunLoopRun() }
        }
        thread.name = "fn"; thread.qualityOfService = .userInteractive
        thread.start(); ready.wait()
        loop = found!
    }

    /// Auf dem Faden der Taste, und darauf warten. Er wartet umgekehrt nie auf jemanden.
    private func there<T>(_ work: @escaping () -> T) -> T {
        if CFRunLoopGetCurrent() === loop { return work() }
        var result: T?
        let done = DispatchSemaphore(value: 0)
        CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { result = work(); done.signal() }
        CFRunLoopWakeUp(loop); done.wait()
        return result!
    }

    @discardableResult private func later(_ seconds: Double, repeats: Bool = false, _ work: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: seconds, repeats: repeats) { _ in work() }
        RunLoop.current.add(timer, forMode: .common)
        return timer
    }

    private var asked: Double?

    /// Dieser Faden lebt weiter, wenn die App haengt. Kommt sie 30 s nicht zu sich, faengt sie neu an: Von selbst endete sie nie, und niemand
    /// wuesste, warum Fn nichts mehr tut. Aufnahmen liegen auf der Platte. Im Ruhezustand steht die Uhr.
    func watchMain(_ limit: Double = 30) {
        there {
            self.later(limit / 3, repeats: true) { [weak self] in
                guard let self else { return }
                if let asked = self.asked {
                    guard self.now - asked > limit else { return }
                    Log.write(String(format: "App hing %.0f s, Neustart", self.now - asked))
                    // Als Dienst startet macOS sie wieder, sonst dieser Einzeiler.
                    _ = try? Process.run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "sleep 3; open -g \"$0\"", Bundle.main.bundlePath])
                    Thread.sleep(forTimeInterval: 0.3)
                    _exit(1)
                }
                self.asked = self.now
                DispatchQueue.main.async { CFRunLoopPerformBlock(self.loop, CFRunLoopMode.commonModes.rawValue) { self.asked = nil }; CFRunLoopWakeUp(self.loop) }
            }.tolerance = limit / 10
        }
    }

    var running: Bool { there { self.tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false } }
    func start() -> Bool { there { self.connect() } }
    /// Wer zuletzt kommt, steht vorn: neu anlegen holt Fn von einem Programm zurueck, das nach uns gestartet ist.
    func reclaim() { there { self.renew() } }
    /// Ein Tap startet, der naechste beendet, statt Fn zu halten.
    var single: Bool { get { there { self.gesture.single } } set { there { self.gesture.single = newValue } } }
    /// Es laeuft keine Aufnahme: Der naechste Druck soll eine starten, nicht eine beenden, die es nicht gibt.
    func forget() { there { self.gesture.reset(); self.watchKeys() } }
    /// Freigabe entzogen: Tap abbauen, damit `start` ihn spaeter neu anlegen kann.
    func stop() { there { self.disconnect() } }

    private func connect() -> Bool {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true); return CGEvent.tapIsEnabled(tap: tap) }
        guard let port = listen([.flagsChanged]) else { return false }
        tap = port
        witness = listen([.flagsChanged], early: true)
        keys = listen([.keyDown, .keyUp])
        CGEvent.tapEnable(tap: port, enable: true)
        if let keys { CGEvent.tapEnable(tap: keys, enable: false) }
        return true
    }

    private func renew() {
        guard let old = tap, let port = listen([.flagsChanged]) else { return }
        tap = port
        CFMachPortInvalidate(old)
    }

    private func saw(_ event: CGEvent) {
        guard event.getIntegerValueField(.keyboardEventKeycode) == fnKey, event.flags.contains(.maskSecondaryFn) else { return }
        later(0.3) { [weak self] in
            // Welche Ebene sich zuerst meldet, steht unter Last nicht fest, darum die Zeit. In Passwortfeldern haelt macOS selbst Tasten zurueck.
            guard let self, self.now - self.lastDown > 0.6, self.gesture.state == .idle, self.tap != nil, !IsSecureEventInputEnabled() else { return }
            self.renew(); DispatchQueue.main.async { self.onStolen?() }
        }
    }

    private func listen(_ types: [CGEventType], early: Bool = false) -> CFMachPort? {
        guard let port = CGEvent.tapCreate(
            tap: early ? .cghidEventTap : .cgSessionEventTap, place: .headInsertEventTap, options: early ? .listenOnly : .defaultTap,
            eventsOfInterest: types.reduce(0) { $0 | CGEventMask(1) << $1.rawValue },
            callback: early ? { _, type, event, info in
                let me = Unmanaged<FnMonitor>.fromOpaque(info!).takeUnretainedValue()
                if type == .flagsChanged { me.saw(event) } else if let port = me.witness { CGEvent.tapEnable(tap: port, enable: true) }
                return Unmanaged.passUnretained(event)
            } : { _, type, event, info in
                let me = Unmanaged<FnMonitor>.fromOpaque(info!).takeUnretainedValue()
                return me.handle(type, event) ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return nil }
        CFRunLoopAddSource(loop, CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        return port
    }

    /// Tasten mithoeren, solange diktiert wird, und noch eine Sekunde danach (Nachzuegler der Globus-Taste, Loslassen von Enter).
    private func watchKeys() {
        guard let keys else { return }
        quiet?.invalidate(); quiet = nil
        CGEvent.tapEnable(tap: keys, enable: true)
        guard gesture.state == .idle else { return }
        quiet = later(1) { [weak self] in
            guard let self, let keys = self.keys else { return }
            // Enter noch gehalten: eine Runde laenger, sonst kaeme die Wiederholung unten an.
            if self.ateEnter, [36, 76].contains(where: { CGEventSource.keyState(.hidSystemState, key: $0) }) { return self.watchKeys() }
            self.ateEnter = false
            CGEvent.tapEnable(tap: keys, enable: false); self.quiet = nil
        }
    }

    private var listening: Bool { gesture.state != .idle || quiet != nil }

    /// Ohne Freigabe laesst macOS den Abgriff stehen, gibt ihm aber nichts mehr: Tastatur und Maus sind tot, bis er weg ist (gemessen
    /// auf 15, 26 und 27). Darum sofort nachsehen, wenn sich an der Liste etwas aendert. Nur `tccutil reset` meldet sich nicht, und
    /// `AXIsProcessTrusted` sagt dann weiter ja: Wer es aufruft, baut vorher ab.
    func recheck() { there { _ = self.allowed() } }

    private func allowed() -> Bool {
        guard tap != nil, !AXIsProcessTrusted() else { return tap != nil }
        disconnect()
        DispatchQueue.main.async { [weak self] in self?.onLost?() }
        return false
    }

    private func disconnect() {
        if gesture.state != .idle { emit(.stop) }    // sonst liefe die Aufnahme ohne Taste endlos weiter
        quiet?.invalidate(); quiet = nil; ateEnter = false; resting = false
        for port in [tap, keys, witness] { if let port { CFMachPortInvalidate(port) } }
        tap = nil; keys = nil; witness = nil; poll?.invalidate(); poll = nil; gesture.reset()
    }

    /// true = Ereignis verschlucken, damit macOS nicht Emoji-Fenster oder Tastaturwechsel oeffnet.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            guard allowed(), !resting else { return false }
            // Die Meldung kommt auch, wenn `watchKeys` selbst abschaltet. Dann gibt es nichts zu tun.
            let slow = type == .tapDisabledByTimeout
            guard slow || !(tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? true) || listening != (keys.map { CGEvent.tapIsEnabled(tap: $0) } ?? false) else { return false }
            if slow { Log.write("macOS war der Tasten-Abgriff zu langsam, kurze Pause") }
            resting = true
            later(slow ? 1 : 0.02) { [weak self] in
                guard let self else { return }
                self.resting = false
                if let tap = self.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                if let keys = self.keys, self.listening { CGEvent.tapEnable(tap: keys, enable: true) }
            }
            return false
        }
        if type == .keyDown || type == .keyUp { return key(event, down: type == .keyDown) }
        guard type == .flagsChanged, event.getIntegerValueField(.keyboardEventKeycode) == fnKey else { return false }
        let at = Self.pressed(at: event.timestamp, now: now)
        event.flags.contains(.maskSecondaryFn) ? down(at) : up(at)
        return true
    }

    private func key(_ event: CGEvent, down: Bool) -> Bool {
        let code = event.getIntegerValueField(.keyboardEventKeycode), flags = event.flags
        if code == globeKey {
            if !sawGlobe { sawGlobe = true; Log.write("Globus-Taste abgefangen") }
            return true
        }
        if down, event.getIntegerValueField(.eventSourceUnixProcessID) != getpid() { gesture.typed() }    // das eigene Einfuegen zaehlt nicht
        guard code == 36 || code == 76 else { return false }    // Enter, auch auf dem Ziffernblock
        if ateEnter { ateEnter = down; return true }            // Wiederholung und Loslassen gehoeren dazu
        // Mit Umschalt oder Command ist es kein "abschicken", das bleibt der App darunter.
        guard down, flags.isDisjoint(with: [.maskShift, .maskCommand, .maskAlternate, .maskControl]), let action = gesture.enter() else { return false }
        ateEnter = true
        emit(action); watchKeys()
        return true
    }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    /// Wann die Taste wirklich gedrueckt wurde. Stockt der Mac, kommen Druck und Loslassen verschieden spaet an, und ein Tipp saehe aus wie Halten.
    /// Traegt das Ereignis keine glaubhafte Zeit, zaehlt die Ankunft.
    static func pressed(at stamp: UInt64, now: Double) -> Double {
        let at = Double(stamp) / 1e9
        return (now - 5...now).contains(at) ? at : now
    }

    /// Die Flags statt keyState: das meldet gehaltene Tasten als losgelassen, solange ein Passwortfeld aktiv ist.
    private var pressed: Bool { CGEventSource.flagsState(.hidSystemState).contains(.maskSecondaryFn) }

    /// Wann das System zuletzt so ein Ereignis der Tastatur sah, auch wenn es hier nie oder erst spaeter ankommt.
    private func latest(_ type: CGEventType) -> Double {
        let ago = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: type)
        return now - ago
    }

    private func down(_ at: Double) {
        lastDown = now; downAt = at
        // Vor `emit` lesen: Dauert der Start, kann Fn danach schon wieder los sein.
        sawDown = pressed
        let action = gesture.down(at)
        watchKeys()
        emit(action)
        // Geht das Loslassen verloren (z. B. Passwortfeld), liefe die Aufnahme ewig: Taste nachpruefen.
        // Nur gueltig, wenn das System den Druck ueberhaupt schon einmal gemeldet hat.
        // Erst beim zweiten Mal glauben: Nach einem Stocken kommt diese Uhr dran, bevor das Loslassen samt richtiger Zeit eintrifft.
        poll?.invalidate(); gone = nil
        poll = later(0.1, repeats: true) { [weak self] in
            guard let self else { return }
            if self.pressed { self.sawDown = true; self.gone = nil } else if self.sawDown {
                if let gone = self.gone { Log.write("Loslassen von Fn kam nicht an, am Zustand erkannt"); self.up(gone) } else {
                    let at = self.latest(.flagsChanged)    // losgelassen wurde frueher, als es hier auffaellt
                    self.gone = at > self.downAt ? at : self.now
                }
            }
        }
    }

    private func up(_ at: Double) {
        poll?.invalidate(); poll = nil
        if now - at > 0.2 { Log.write(String(format: "Fn kam %.1f s verspaetet an", now - at)) }
        // Kam eine Taste fast zugleich mit Fn, hoerte `keys` noch nicht zu. Die Globus-Taste folgt erst nach dem Loslassen.
        let key = latest(.keyDown)
        if key > downAt, key < at - 0.002 { gesture.typed() }
        emit(gesture.up(at))
        if case .released = gesture.state {
            later(FnGesture.gap) { [weak self] in
                guard let self else { return }
                self.emit(self.gesture.tick(self.now))
                if self.gesture.state == .idle { self.watchKeys() }
            }
        }
    }

    private func emit(_ action: FnGesture.Action?) {
        guard let action else { return }
        let at = now
        DispatchQueue.main.async { [self] in
            // Frueher stand in dieser Zeit der ganze Mac.
            let wait = now - at
            if wait > 0.5 { Log.write(String(format: "App hing %.1f s", wait)); MainActor.assumeIsolated { Health.count(.haenger) } }
            onAction?(action)
        }
    }
}
