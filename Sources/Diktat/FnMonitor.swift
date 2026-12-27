import AppKit
import Carbon.HIToolbox
import DiktatCore

/// Hoert global auf die Fn-Taste. Braucht die Freigabe "Bedienungshilfen".
final class FnMonitor {
    var onAction: ((FnGesture.Action) -> Void)?
    var onStolen: (() -> Void)?        // ein anderes Programm hat Fn verschluckt, bevor sie hier ankam
    private var gesture = FnGesture()
    private var tap: CFMachPort?
    private var witness: CFMachPort?   // liest Fn eine Ebene frueher mit, dort kommt niemand zuvor
    private var lastDown = 0.0
    private var keys: CFMachPort?      // alle Tasten, aber nur rund um ein Diktat eingeschaltet: sonst liefe jeder Anschlag hier durch
    private var quiet: DispatchWorkItem?
    private var ateEnter = false, sawGlobe = false
    private var poll: Timer?
    private var sawDown = false
    private let fnKey: Int64 = 63
    /// Schickt macOS beim Loslassen von Fn hinterher. Daran haengt das Emoji-Fenster, auch bei "Keine Aktion", solange laufende
    /// Programme noch die alte Einstellung kennen.
    private let globeKey: Int64 = 179

    var running: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func start() -> Bool {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true); return running }
        guard let port = listen([.flagsChanged]) else { return false }
        tap = port
        witness = listen([.flagsChanged], early: true)
        keys = listen([.keyDown, .keyUp])
        CGEvent.tapEnable(tap: port, enable: true)
        if let keys { CGEvent.tapEnable(tap: keys, enable: false) }
        return true
    }

    /// Wer zuletzt kommt, steht vorn: neu anlegen holt Fn von einem Programm zurueck, das nach uns gestartet ist.
    func reclaim() {
        guard let old = tap, let port = listen([.flagsChanged]) else { return }
        tap = port
        CFMachPortInvalidate(old)
    }

    private func saw(_ event: CGEvent) {
        guard event.getIntegerValueField(.keyboardEventKeycode) == fnKey, event.flags.contains(.maskSecondaryFn) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            // Welche Ebene sich zuerst meldet, steht unter Last nicht fest, darum die Zeit. In Passwortfeldern haelt macOS selbst Tasten zurueck.
            guard let self, self.now - self.lastDown > 0.6, self.gesture.state == .idle, self.tap != nil, !IsSecureEventInputEnabled() else { return }
            self.reclaim(); self.onStolen?()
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
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        return port
    }

    /// Tasten mithoeren, solange diktiert wird, und noch eine Sekunde danach (Nachzuegler der Globus-Taste, Loslassen von Enter).
    private func watchKeys() {
        guard let keys else { return }
        quiet?.cancel(); quiet = nil
        CGEvent.tapEnable(tap: keys, enable: true)
        guard gesture.state == .idle else { return }
        let off = DispatchWorkItem { [weak self] in
            guard let self, let keys = self.keys else { return }
            // Enter noch gehalten: eine Runde laenger, sonst kaeme die Wiederholung unten an.
            if self.ateEnter, [36, 76].contains(where: { CGEventSource.keyState(.hidSystemState, key: $0) }) { return self.watchKeys() }
            self.ateEnter = false
            CGEvent.tapEnable(tap: keys, enable: false); self.quiet = nil
        }
        quiet = off
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: off)
    }

    /// Freigabe entzogen: Tap abbauen, damit `start` ihn spaeter neu anlegen kann.
    func stop() {
        if gesture.state != .idle { onAction?(.stop) }    // sonst liefe die Aufnahme ohne Taste endlos weiter
        quiet?.cancel(); quiet = nil; ateEnter = false
        for port in [tap, keys, witness] { if let port { CFMachPortInvalidate(port) } }
        tap = nil; keys = nil; witness = nil; poll?.invalidate(); poll = nil; gesture.reset()
    }

    /// true = Ereignis verschlucken, damit macOS nicht Emoji-Fenster oder Tastaturwechsel oeffnet.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            if let keys, gesture.state != .idle || quiet != nil { CGEvent.tapEnable(tap: keys, enable: true) }
            return false
        }
        if type == .keyDown || type == .keyUp { return key(event.getIntegerValueField(.keyboardEventKeycode), down: type == .keyDown, event.flags) }
        guard type == .flagsChanged, event.getIntegerValueField(.keyboardEventKeycode) == fnKey else { return false }
        event.flags.contains(.maskSecondaryFn) ? down() : up()
        return true
    }

    private func key(_ code: Int64, down: Bool, _ flags: CGEventFlags) -> Bool {
        if code == globeKey {
            if !sawGlobe { sawGlobe = true; Log.write("Globus-Taste abgefangen") }
            return true
        }
        guard code == 36 || code == 76 else { return false }    // Enter, auch auf dem Ziffernblock
        if ateEnter { ateEnter = down; return true }            // Wiederholung und Loslassen gehoeren dazu
        // Mit Umschalt oder Command ist es kein "abschicken", das bleibt der App darunter.
        guard down, flags.isDisjoint(with: [.maskShift, .maskCommand, .maskAlternate, .maskControl]), let action = gesture.enter() else { return false }
        ateEnter = true
        emit(action); watchKeys()
        return true
    }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    /// Die Flags statt keyState: das meldet gehaltene Tasten als losgelassen, solange ein Passwortfeld aktiv ist.
    private var pressed: Bool { CGEventSource.flagsState(.hidSystemState).contains(.maskSecondaryFn) }

    private func down() {
        lastDown = now
        // Vor `emit` lesen: Dauert der Start, kann Fn danach schon wieder los sein.
        sawDown = pressed
        let action = gesture.down(now)
        watchKeys()
        emit(action)
        // Geht das Loslassen verloren (z. B. Passwortfeld), liefe die Aufnahme ewig: Taste nachpruefen.
        // Nur gueltig, wenn das System den Druck ueberhaupt schon einmal gemeldet hat.
        poll?.invalidate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.pressed { self.sawDown = true } else if self.sawDown { self.up() }
        }
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
    }

    private func up() {
        poll?.invalidate(); poll = nil
        emit(gesture.up(now))
        if case .released = gesture.state {
            DispatchQueue.main.asyncAfter(deadline: .now() + FnGesture.gap) { [weak self] in
                guard let self else { return }
                self.emit(self.gesture.tick(self.now))
                if self.gesture.state == .idle { self.watchKeys() }
            }
        }
    }

    private func emit(_ action: FnGesture.Action?) { if let action { onAction?(action) } }
}
