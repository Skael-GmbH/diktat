import AppKit
import ClipKit
import DiktatCore
import NotchKit
import SwiftUI

/// `Diktat --test` prueft die Logik, `Diktat --probe datei.wav [tempo]` spielt eine Datei durch Aufnahme, Schnitt und Transkription.
/// `Diktat --annehmen Diktat.app` sagt, ob die laufende Version dieses Update einspielen wuerde.
enum SelfTest {
    static func run(_ args: [String]) -> Never {
        switch args[0] {
        case "--test": ear(); steps(); gestures(); segments(); spellings(); voice(); MainActor.assumeIsolated { history() }; 
            for (before, follows, gap) in [("n", false, true), (".", false, true), ("?", false, true), ("“", false, true), ("7", false, true), (nil, false, false), (" ", false, false), ("\u{a0}", false, false), ("\n", false, false),
                                           ("(", false, false), ("„", false, false), ("/", false, false), ("@", false, false), ("❯", false, false), (nil, true, true)] as [(Character?, Bool, Bool)] {
                check(Paster.needsGap(after: before, follows: follows) == gap, "Leerzeichen nach \(before.map(String.init) ?? "nichts")")
            }
            Autostart.returnAfterUpdate(); print("ok"); exit(0)
        case "--probe": probe(args)
        case "--messen" where args.count == 2: measure(URL(fileURLWithPath: args[1]))
        case "--laden": Task.detached { do { try await Ear.install { _ in }; print("geladen"); exit(0) } catch { print("FEHLER: \(error.localizedDescription)"); exit(1) } }; dispatchMain()
        case "--autostart" where args.count == 2: MainActor.assumeIsolated { Autostart.set(args[1] == "an") { true }; RunLoop.main.run(until: Date().addingTimeInterval(8)) }; exit(0)
        // Nacheinander in die vorderste App, „#36“ drueckt dazwischen Enter, „kalt“ vorweg weckt sie nicht: bilder/leerzeichen.sh prueft, was dort steht.
        case "--einfuegen": MainActor.assumeIsolated { deliver(Array(args.dropFirst())) }
        case "--absatz" where args.count == 2: MainActor.assumeIsolated { put(args[1]) }
        case "--lernen" where args.count == 4: MainActor.assumeIsolated { learn(args[1], args[2], back: Int(args[3]) ?? 0) }
        case "--notch": MainActor.assumeIsolated { _ = NSApplication.shared; let wrong = NotchController.hoverTest(); print(wrong.isEmpty ? "ok: Notch und Maus" : "FEHLER: Notch und Maus: \(wrong)"); exit(wrong.isEmpty ? 0 : 1) }; exit(0)
        case "--fern" where args.count == 3: FileHandle.standardOutput.write(ClipStore.readRemote(args[1], Int(args[2]) ?? -1)); exit(0)
        case "--bild" where args.count == 2: MainActor.assumeIsolated { pictures(URL(fileURLWithPath: args[1])) }; exit(0)
        // Die App haengt, der Abgriff laeuft: bilder/einfrieren.sh misst solange, ob Tasten noch durchkommen.
        case "--haengen": let fn = FnMonitor(); print("verbunden", fn.start()); if args.count > 1 { fn.watchMain(6) }; Thread.sleep(forTimeInterval: args.count > 1 ? 25 : 8); exit(0)
        case "--dieb" where args.count == 2: MainActor.assumeIsolated { thief(URL(fileURLWithPath: args[1])) }
        case "--tasten" where args.count == 2: MainActor.assumeIsolated { ownPaste(URL(fileURLWithPath: args[1])) }
        case "--annehmen" where args.count == 2:
            do { try Updater.verify(URL(fileURLWithPath: args[1])); print("ja"); exit(0) } catch { print("nein: \(error.localizedDescription)"); exit(1) }
        default: print("--test | --probe datei.wav [tempo]"); exit(2)
        }
    }

    @MainActor private static func deliver(_ parts: [String]) -> Never {
        Task {
            if parts.first != "kalt" { Paster.prepare(); try? await Task.sleep(for: .seconds(2)) }    // wie beim Aufnahmestart
            for part in parts where part != "kalt" {
                if part.hasPrefix("#"), let code = CGKeyCode(part.dropFirst()) {
                    for down in [true, false] { CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: down)?.post(tap: .cghidEventTap) }
                } else { print(await Paster.deliver(part, begun: Paster.touched())) }
                try? await Task.sleep(for: .seconds(0.7))
            }
            exit(0)
        }
        while true { RunLoop.main.run() }
    }

    /// Fuegt einen Text ein wie nach einem Diktat.
    @MainActor private static func put(_ text: String) -> Never {
        Task { Paster.prepare(); try? await Task.sleep(for: .seconds(2)); print(await Paster.deliver(text, begun: Paster.touched())); exit(0) }
        while true { RunLoop.main.run() }
    }

    /// Fuegt ein, markiert wie ein Mensch die letzten Zeichen und tippt darueber: bilder/lernen.sh.
    @MainActor private static func learn(_ text: String, _ right: String, back: Int) -> Never {
        func press(_ code: CGKeyCode, _ flags: CGEventFlags = [], _ typed: Character? = nil) async {
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: down)
                event?.flags = flags; if let typed { let u = Array(String(typed).utf16); event?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
                event?.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(for: .seconds(0.05))
        }
        Task {
            Paster.prepare(); try? await Task.sleep(for: .seconds(2))
            print(await Paster.deliver(text, begun: Paster.touched()))
            var over = false; let watch = Task { await Paster.corrections(of: text) { !over } }
            try? await Task.sleep(for: .seconds(1.5))
            for _ in 0..<back { await press(123, .maskShift) }
            for c in right { await press(0, [], c) }
            try? await Task.sleep(for: .seconds(4)); over = true
            print((try? Words.remember(await watch.value)) ?? []); exit(0)
        }
        while true { RunLoop.main.run() }
    }

    private static func check(_ ok: Bool, _ what: String) { if !ok { print("FEHLER: \(what)"); exit(1) } }

    /// Ablauf als Liste: "d" druecken, "u" loslassen, je mit Zeitpunkt. Liefert alle Aktionen; tick wie in der App nach jedem Loslassen.
    private static func play(single: Bool = false, _ steps: [(String, Double)]) -> [FnGesture.Action] {
        var g = FnGesture(), out: [FnGesture.Action] = []
        g.single = single
        for (i, step) in steps.enumerated() {
            if step.0 == "k" { g.typed() } else if let a = step.0 == "d" ? g.down(step.1) : step.0 == "e" ? g.enter() : g.up(step.1) { out.append(a) }
            let next = i + 1 < steps.count ? steps[i + 1].1 : .infinity
            if step.0 == "u", step.1 + FnGesture.gap < next, let a = g.tick(step.1 + FnGesture.gap) { out.append(a) }
        }
        return out
    }

    /// Jeder Schritt der Einrichtung als Bild, zum Ansehen nach einer Aenderung.
    @MainActor static func pictures(_ dir: URL) {
        _ = NSApplication.shared
        let views: [(String, NSView)] = [
            ("1-zugang", Setup.picture(.access, denied: false, problem: nil, speaking: false, text: "")),
            ("2-zugang-falsch", Setup.picture(.access, denied: false, problem: "Dieser Zugang gilt nicht mehr. Frag nach einem neuen.", speaking: false, text: "")),
            ("3-mikrofon", Setup.picture(.microphone, denied: false, problem: nil, speaking: false, text: "")),
            ("4-mikrofon-gesperrt", Setup.picture(.microphone, denied: true, problem: nil, speaking: false, text: "")),
            ("5-fn", Setup.picture(.fn, denied: false, problem: nil, speaking: false, text: "")),
            ("6-probieren", Setup.picture(.say, denied: false, problem: nil, speaking: false, text: "")),
            ("7-spricht", Setup.picture(.say, denied: false, problem: nil, speaking: true, text: "")),
            ("8-fertig", Setup.picture(.say, denied: false, problem: nil, speaking: false, text: "Hey, ich bin in zehn Minuten da. Bestell mir schon mal einen Kaffee und such uns einen Platz am Fenster.")),
        ]
        let someone = NSWorkspace.shared.runningApplications.first { $0.activationPolicy == .regular }
        let extra: [(String, NSView)] = [
            ("9-zweite-app", Setup.picture(.say, denied: false, problem: nil, speaking: false, text: "", rival: someone)),
            ("karte-ziehen", NSHostingView(rootView: AccessCard(viaPicker: false) {})), ("karte-ab-27.3", NSHostingView(rootView: AccessCard(viaPicker: true) {})),
        ]
        for (name, view) in views + extra {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: name.hasPrefix("karte") ? view.fittingSize : SetupView.size), styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua); window.contentView = view
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
        }
    }

    /// Ein zweites Programm stiehlt Fn: merkt Diktat es, und holt es sie zurueck? Braucht die Freigabe, darum aus dem signierten
    /// Paket starten: `open -n -g -W dist/Diktat.app --args --dieb /tmp/dieb.txt`. Drueckt Fn nur zum Schein.
    @MainActor static func thief(_ out: URL) -> Never {
        nonisolated(unsafe) var stolen = 0, started = 0, taken = 0
        let fn = FnMonitor()
        fn.onStolen = { stolen += 1 }; fn.onAction = { if $0 == .start { started += 1 } }
        let ready = fn.start()
        let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: 1 << CGEventMask(CGEventType.flagsChanged.rawValue),
                                     callback: { _, _, event, info in
                                         guard event.getIntegerValueField(.keyboardEventKeycode) == 63 else { return Unmanaged.passUnretained(event) }
                                         info!.assumingMemoryBound(to: Int.self).pointee += 1; return nil
                                     }, userInfo: withUnsafeMutablePointer(to: &taken) { UnsafeMutableRawPointer($0) })
        if let port { CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes) }
        func press() {
            for flags in [CGEventFlags.maskSecondaryFn, []] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: 63, keyDown: flags != []); e?.type = .flagsChanged; e?.flags = flags; e?.post(tap: .cghidEventTap)
                RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        }
        press(); let first = (stolen, started, taken)
        press(); let second = (stolen, started, taken)
        let ok = ready && Permissions.trusted && port != nil && first == (1, 0, 2) && second == (1, 1, 2)
        try? "\(ok ? "ok" : "FEHLER"): verbunden \(ready), stille Abfrage \(CGPreflightPostEventAccess()), gestohlen/gestartet/beim Dieb \(first) dann \(second)\nfaengt sonst ab: \(Rivals.swallowing().compactMap(\.localizedName)), diktiert auch: \(Rivals.dictating()?.localizedName ?? "niemand")\n".write(to: out, atomically: true, encoding: .utf8)
        fn.stop(); exit(ok ? 0 : 1)
    }

    /// Fuegt Diktat gerade den vorigen Text ein, waehrend jemand den naechsten Tipp macht, ist das keine fremde Taste. Wie `thief` aus dem signierten Paket starten.
    @MainActor static func ownPaste(_ out: URL) -> Never {
        nonisolated(unsafe) var seen: [FnGesture.Action] = []
        let fn = FnMonitor()
        fn.single = true; fn.onAction = { seen.append($0) }
        let ready = fn.start()
        func post(_ key: CGKeyCode, _ flags: CGEventFlags) {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: flags != []); e?.type = .flagsChanged; e?.flags = flags; e?.post(tap: .cghidEventTap)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        post(0, [])    // das erste Ereignis haengt auf frischen Macs
        let start = Date()
        post(63, .maskSecondaryFn); Paster.pressPaste(); RunLoop.main.run(until: Date().addingTimeInterval(0.1)); post(63, [])
        let held = Date().timeIntervalSince(start)
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        let ok = ready && seen == [.start, .lock]
        try? "\(ok ? "ok" : "FEHLER"): eigenes Einfuegen mitten im Tipp, Aktionen \(seen), Dauer \(held)\n".write(to: out, atomically: true, encoding: .utf8)
        fn.stop(); exit(ok ? 0 : 1)
    }

    static func steps() {
        precondition(Setup.next(access: false, microphone: true, trusted: true) == .access)
        precondition(Setup.next(access: true, microphone: false, trusted: true) == .microphone)
        precondition(Setup.next(access: true, microphone: true, trusted: false) == .fn)
        precondition(Setup.next(access: true, microphone: true, trusted: true) == .say)
    }

    private static func gestures() {
        check(play([("d", 0), ("u", 60)]) == [.start, .stop], "halten und loslassen")
        check(play([("d", 0), ("u", 0.1), ("d", 0.25), ("u", 0.35)]) == [.start, .lock], "Doppel-Tap sperrt")
        check(play([("d", 0), ("u", 0.1), ("d", 0.25), ("u", 0.35), ("d", 300), ("u", 300.1)]) == [.start, .lock, .unlock, .stop], "ein Tap beendet den Lock")
        check(play([("d", 0), ("u", 60), ("d", 60.2), ("u", 60.3), ("d", 60.45), ("u", 60.55)]) == [.start, .lock, .unlock, .lock], "halten, dann Doppel-Tap laeuft weiter")
        check(play([("d", 0), ("u", 60), ("d", 60.2), ("u", 90)]) == [.start, .stop], "kurz abgesetzt, weiter gehalten")
        check(play([("d", 0), ("u", 0.1), ("d", 0.25), ("u", 0.35), ("d", 300), ("u", 320)]) == [.start, .lock, .unlock, .stop], "im Lock lang halten endet erst beim Loslassen")
        check(play([("d", 0), ("u", 0.1), ("d", 0.25), ("u", 0.35), ("d", 300), ("u", 300.1), ("d", 300.25), ("u", 300.35)]) == [.start, .lock, .unlock, .lock], "Doppel-Tap im Lock laeuft weiter")
        check(play([("d", 0), ("u", 0.1), ("d", 0.25), ("u", 0.35), ("d", 300), ("u", 320), ("d", 320.2), ("u", 320.3)]) == [.start, .lock, .unlock, .lock], "im Lock halten, loslassen, Tap: weiter")
        check(play([("d", 0), ("u", 0.1)]) == [.start, .stop], "einzelner Tap")
        check(play([("d", 0), ("u", 0.1), ("d", 0.25), ("u", 0.35), ("e", 300)]) == [.start, .lock, .stop], "Enter beendet den Lock")
        check(play([("e", 0), ("d", 1), ("e", 2), ("u", 3), ("e", 5)]) == [.start, .stop], "Enter ohne Lock geht an die App")
        check(play([("d", 0), ("k", 0.1), ("u", 0.2), ("d", 0.3), ("k", 0.35), ("u", 0.4)]) == [.start, .stop], "Fn+Entf zweimal sperrt nicht")
        // Fn antippen statt halten
        check(play(single: true, [("d", 0), ("u", 0.1), ("d", 60), ("u", 60.1)]) == [.start, .lock, .stop], "ein Tap startet, einer beendet")
        check(play(single: true, [("d", 0), ("u", 0.5), ("d", 60), ("u", 63), ("d", 70), ("u", 70.1)]) == [.start, .lock, .stop, .start, .lock], "langsame Taps, danach die naechste Aufnahme")
        check(play(single: true, [("d", 0), ("u", 0.1), ("d", 0.25), ("u", 0.35), ("d", 60), ("u", 60.1)]) == [.start, .lock, .unlock, .lock, .stop], "Doppel-Tap aus Gewohnheit laeuft weiter")
        check(play(single: true, [("d", 0), ("u", 0.1), ("d", 60), ("u", 60.1), ("d", 60.2), ("u", 60.3)]) == [.start, .lock, .stop], "doppelt beendet startet nicht neu")
        check(play(single: true, [("d", 0), ("u", 60)]) == [.start, .stop], "halten geht weiterhin")
        check(play(single: true, [("d", 0), ("u", 0.1), ("e", 60), ("d", 61), ("u", 61.1)]) == [.start, .lock, .stop, .start, .lock], "Enter beendet auch hier")
        check(play(single: true, [("d", 0), ("k", 0.05), ("u", 0.1)]) == [.start, .stop], "Fn+Entf laesst nichts laufen")
        check(FnMonitor.pressed(at: 99_500_000_000, now: 100) == 99.5 && FnMonitor.pressed(at: 0, now: 100) == 100 && FnMonitor.pressed(at: 101_000_000_000, now: 100) == 100, "Zeit der Taste")
        var rec = Recording(id: "x", startedAt: Date())
        rec.segments = [("Hallo", 0), ("", 15), ("", 40)].map { Segment(start: $0.1, end: $0.1 + 20, voiced: 0, text: $0.0) }; let still = rec.quiet
        rec.segments.append(Segment(start: 60, end: 75, voiced: 0)); check(still == 40 && rec.quiet == 0, "Stille am Ende: \(still), \(rec.quiet)")
    }

    private static func segments() {
        func tone(_ s: Double, _ amp: Double) -> [Int16] { (0..<Int(s * 16000)).map { Int16(amp * 32767 * sin(Double($0) * 0.2)) } }
        var seg = Segmenter(), out: [Segment] = [], total = 0.0
        for _ in 0..<5 { for part in [tone(9, 0.1), tone(0.8, 0.0002)] { out += seg.feed(part); total += Double(part.count) / 16000 } }
        if let last = seg.finish(total: total) { out.append(last) }
        check(out.first?.start == 0 && abs((out.last?.end ?? 0) - total) < 0.001, "Abschnitte decken alles ab")
        check(zip(out, out.dropFirst()).allSatisfy { $0.end == $1.start }, "Abschnitte ohne Luecke")
        check(out.count == 3 && abs(out[0].end - 19.4) < 0.5, "Schnitt in der Pause: \(out)")
        check(abs(out.reduce(0) { $0 + $1.voiced } - 45) < 1.5, "Sprechzeit stimmt")
        var hard = Segmenter(); let long = hard.feed(tone(100, 0.1))
        check(long.count >= 2 && long.allSatisfy { $0.end - $0.start <= 40 && $0.end - $0.start >= 29.9 }, "ohne Pause harter Schnitt: \(long)")
        var loud = Segmenter(), noisy: [Segment] = []
        for _ in 0..<4 { for part in (0..<30).flatMap({ _ in [tone(0.22, 0.3), tone(0.08, 0.08)] }) + [tone(0.8, 0.08)] { noisy += loud.feed(part) } }    // Rauschen -25 dB, Stimme -13
        check(noisy.count == 2 && abs(noisy[0].end - 19.0) < 0.7 && noisy[0].voiced > 15, "Pause auch in lauter Umgebung: \(noisy)")
        check(Transcriber.tidy(names: "Skael", "… dass Scale OS das macht. Und dann …") == "dass Skael OS das macht. Und dann", "Kanten und Firmenname")
        var silent = Segmenter(); _ = silent.feed(tone(5, 0.0002))
        check((silent.finish(total: 5)?.voiced ?? 1) < 0.25, "Stille ist keine Sprache")
    }

    /// Das Modell auf dem Mac darf haengen und abstuerzen, wie es will: Es gibt dann zuegig keine Antwort, und beim naechsten Mal ist es wieder da.
    private static func ear() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ohr-\(getpid())"), file = dir.appendingPathComponent("ohr"), mode = dir.appendingPathComponent("modus")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        try? """
        #!/usr/bin/perl
        $| = 1; print pack("V", 0); while (read(STDIN, $h, 4) == 4) { $n = unpack("V", $h); read(STDIN, $d, $n); open(F, "\(mode.path)"); $m = <F>; close F;
          if ($m =~ /langsam/) { sleep 3 } if ($m =~ /haengt/) { sleep 60 } elsif ($m =~ /stirbt/) { exit 3 } elsif ($m =~ /kann nicht/) { print pack("V", 0xFFFFFFFF) } else { $t = $m =~ /kurz/ ? "Hallo?" : $m =~ /stumm/ ? "" : "gehört " . length $d; print pack("V", length $t), $t } }
        """.write(to: file, atomically: true, encoding: .utf8)
        chmod(file.path, 0o755); setenv("DIKTAT_OHR", dir.path, 1)
        let ear = Ear(), pcm = Data(count: 200_000)
        func ready() -> Bool { ear.warm(); for _ in 0..<100 where !ear.ready { usleep(50_000) }; return ear.ready }
        func hear(_ how: String) -> (String?, Double) {
            try? how.write(to: mode, atomically: true, encoding: .utf8)
            let began = Date(), done = DispatchSemaphore(value: 0); var text: String?
            Task.detached { text = try? await ear.hear(pcm, limit: 0.5); done.signal() }; done.wait()
            return (text, -began.timeIntervalSinceNow)
        }
        check(hear("gut").0 == nil, "Mac-Modell: vor dem Laden sofort weiter zur Cloud")
        check(ready() && hear("gut").0 == "gehört 200000" && hear("gut").0 == "gehört 200000", "Mac-Modell antwortet")
        for how in ["haengt", "stirbt", "kann nicht"] {
            let (text, took) = hear(how); check(text == nil && took < 1.5, "Mac-Modell \(how): keine Antwort nach \(took) s")
            check(ready() && hear("gut").0 == "gehört 200000", "Mac-Modell \(how): danach wieder da")
        }
        // Die ganze Kette mit toter Cloud: Auch ein langsamer Mac liefert, ein unsicherer ist besser als nichts, ein Absturz kostet nur diesen Versuch.
        let key = dir.appendingPathComponent("schluessel"); try? ("dk_" + String(repeating: "P", count: 43)).write(to: key, atomically: true, encoding: .utf8)
        setenv("DIKTAT_BASE_URL", "http://127.0.0.1:9", 1); setenv("DIKTAT_KEY_FILE", key.path, 1); setenv("DIKTAT_OHNE_WHISPER", "1", 1)
        let whole = Transcriber(), noise = (0..<32_000).map { Int16(8000 * sin(Double($0) / 9) * ($0 % 8000 < 6000 ? 1 : 0.02)) }.withUnsafeBytes { Data($0) }
        whole.ear.warm(); for _ in 0..<100 where !whole.ear.ready { usleep(50_000) }
        for (how, voiced, want, most) in [("gut", 1.5, "gehört 64000", 0.6), ("langsam", 1.5, "gehört 64000", 4.0), ("kurz", 0.5, "Hallo?", 1.5), ("stirbt", 1.5, nil, 12), ("gut", 1.5, "gehört 64000", 0.6)] as [(String, Double, String?, Double)] {
            for _ in 0..<100 where !whole.ear.ready { usleep(50_000) }
            try? how.write(to: mode, atomically: true, encoding: .utf8)
            let began = Date(), done = DispatchSemaphore(value: 0); var text: String?
            Task.detached { text = try? await whole.transcribe(noise, voiced: voiced).text; done.signal() }; done.wait()
            check(text == want && -began.timeIntervalSinceNow < most, "Kette ohne Cloud, Mac \(how): \(text ?? "nichts") nach \(-began.timeIntervalSinceNow) s")
        }
        for _ in 0..<3 { _ = ready(); _ = hear("stirbt") }
        check(!ready(), "Mac-Modell: nach drei Abstuerzen in Folge bleibt es aus")
    }

    /// Einmal verbessert, fuer immer gemerkt. Umformuliertes darf dagegen nie zur Regel werden.
    private static func spellings() {
        let words: Set = ["next", "go", "gmbh", "schmitt", "board", "cloud", "code", "whisper", "flow", "haus", "maus", "das", "ist", "heute", "morgen", "brief", "plan", "straße", "schmidt", "wetter"]
        func learn(_ a: String, _ b: String) -> [String] { Words.learn(pasted: a, now: b) { words.contains($0.lowercased()) }.map { ($0.wrong ?? "") + ">" + $0.right } }
        check(learn("Schick das an Next Go bitte heute.", "Schick das an NXTGO bitte heute.") == ["Next Go>NXTGO"], "Name gelernt")
        check(learn("Das liegt im Schmitt Board von gestern.", "Das liegt im Schmidt Board von gestern.") == ["Schmitt Board>Schmidt Board"], "Nachbar gehoert zum Namen")
        check(learn("Frag mal Cloud Code danach.", "Frag mal Claude Code danach.") == ["Cloud Code>Claude Code"], "zwei Woerter, eins falsch")
        check(learn("So wie Whisper Flow das macht.", "~ zsh\nSo wie Wispr Flow das macht. Und noch mehr Text danach") == ["Whisper Flow>Wispr Flow"], "auch mit Text davor und dahinter")
        check(learn("Frag cloud danach.", "Frag Claude danach.") == [">Claude"], "gewoehnliches Wort nie ersetzen, nur vormerken")
        check(learn("Das ist nextgo und so.", "Das ist NXTGO und so.") == ["nextgo>NXTGO"], "zusammengeschrieben")
        for (a, b) in [("Das Haus ist heute gut.", "Die Maus ist morgen gut."), ("das ist gut", "Das ist gut"), ("Wir gehen morgen hin.", "Wir fahren morgen hin."), ("Guten Tag zusammen", ""), ("Das ist ein Tset hier.", "Das ist ein Test hier."),
                       ("Ich komme heute", "Ich komme heute mit NXTGO"), ("Eins zwei drei vier fünf", "Ganz anderer Text steht jetzt hier drin"), ("Der Plan ist gut", "Der Brief ist gut")] {
            check(learn(a, b).filter { !$0.hasPrefix(">Test") }.isEmpty, "keine Schreibweise: \(a) -> \(b): \(learn(a, b))")
        }
        for (a, b) in [("Ähm, ja.", "Ja."), ("Ja, ähm, dann machen wir das.", "Ja, dann machen wir das."), ("Das ist, äh, gut.", "Das ist, gut."), ("Das ist äh gut. Ähm, und dann?", "Das ist gut. Und dann?"), ("Ähm", "Ähm"), ("Die Ähre und die Höhe", "Die Ähre und die Höhe"), ("Genau, ähm.", "Genau.")] {
            check(Transcriber.fluent(a) == b, "ohne Ähm: \(a) -> \(Transcriber.fluent(a))")
        }
        let thought = "Das hier ist ein ganz normaler Satz mit genau zehn Wörtern.", long = Array(repeating: thought, count: 4).joined(separator: " ")
        let both = Paragraphs.split(long + " Und dann kommt etwas Neues dran. " + thought + " " + thought)
        check(both == long + "\n\nUnd dann kommt etwas Neues dran. " + thought + " " + thought, "Absatz beim neuen Gedanken: \(both)")
        check(Paragraphs.split(long) == long, "kurzes Diktat bleibt ein Absatz")
        let spoken = String(repeating: "Wir treffen uns am 3. Januar um z. B. Vier Uhr und reden weiter ohne Punkt ", count: 8)
        check(Paragraphs.split(spoken) == spoken, "kein Umbruch nach Datum und Abkürzung")
        check(!Paragraphs.split(long + " " + long + " Danke dir!").hasSuffix("\n\nDanke dir!"), "kein einzelner Rest als Absatz")
        for (role, app, want) in [("AXTextArea", "com.tinyspeck.slackmacgap", true), ("AXTextArea", "company.thebrowser.dia", true), ("AXTextField", "company.thebrowser.dia", false), (nil, "net.whatsapp.WhatsApp", false), ("AXTextArea", "dev.warp.Warp-Stable", false), ("AXTextArea", "com.apple.Terminal", false), ("AXTextArea", "com.googlecode.iterm2", false), ("AXTextArea", "com.mitchellh.ghostty", false), ("AXTextArea", "com.microsoft.VSCode", false), ("AXTextArea", "com.todesktop.230313mzl4w4u92", false)] as [(String?, String, Bool)] {
            check(Paster.takesParagraphs(role, in: app) == want, "Absätze in \(app), \(role ?? "kein Element")")
        }
        let list = Words("Skael\nNext Go = NXTGO\n\nSchmitt Board = Schmidt Board\nC# = C#\n")
        check(list.apply("next go, Next-Go und nextgo. Aber nextgold nicht. Schmitt  Board") == "NXTGO, NXTGO und NXTGO. Aber nextgold nicht. Schmitt  Board", "Regeln: \(list.apply("next go, Next-Go und nextgo. Aber nextgold nicht. Schmitt  Board"))")
        check(list.names == ["Skael", "NXTGO", "Schmidt Board", "C#"], "Namen fuers Modell")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("woerter-\(getpid()).txt"); defer { try? FileManager.default.removeItem(at: file) }
        try? "Skael".write(to: file, atomically: true, encoding: .utf8)
        let rule = Words.Rule(wrong: "Next Go", right: "NXTGO"), first = try? Words.remember([rule, .init(wrong: nil, right: "Skael")], in: file), second = try? Words.remember([rule], in: file)
        check(first == [rule] && second == [] && (try? String(contentsOf: file, encoding: .utf8)) == "Skael\nNext Go = NXTGO\n", "merken, aber nur einmal")
        try? Words.forget([rule], in: file); check((try? String(contentsOf: file, encoding: .utf8)) == "Skael\n", "und wieder vergessen")
    }

    /// Laerm ist keine Stimme, eine Stimme bleibt auch fast unhoerbar eine.
    private static func voice() {
        func pcm(_ s: [Double]) -> Data { s.map { Int16(max(-32768, min(32767, $0 * 32767))) }.withUnsafeBytes { Data($0) } }
        var low = 0.0
        let hiss = (0..<80_000).map { _ in Double.random(in: -0.1...0.1) }, hum = hiss.map { low = 0.98 * low + $0; return low * 0.3 }
        check(!Transcriber.hearsVoice(pcm(hiss)) && !Transcriber.hearsVoice(pcm(hum)) && !Transcriber.hearsVoice(Data(count: 160_000)), "Laerm ist keine Stimme")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("diktat-test-\(getpid()).wav"); defer { try? FileManager.default.removeItem(at: file) }
        let say = Process(); say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", file.path, "--data-format=LEI16@16000", "Schick mir bitte die Rechnung von letzter Woche."]
        try? say.run(); say.waitUntilExit()
        guard let spoken = (try? Data(contentsOf: file))?.dropFirst(4096), spoken.count > 32_000 else { return check(false, "say liefert Ton") }
        let quiet = Data(spoken).withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Double($0) / 32767 * 0.03 } }
        check(Transcriber.hearsVoice(Data(spoken)) && Transcriber.hearsVoice(pcm(quiet)), "Stimme erkannt, auch sehr leise")
        let word = Data(spoken).prefix(20_000)
        check(Transcriber.hearsVoice(Data(word)) && Transcriber.hearsVoice(Data(count: 64_000) + word), "Stimme erkannt, auch unter einer Sekunde und ganz am Ende")
        let faint = pcm(quiet.map { $0 * 0.03 }), still = pcm(hiss.map { $0 * 0.01 })
        check(!Transcriber.nothingSaid(faint, voiced: 0) && Transcriber.nothingSaid(still, voiced: 0) && Transcriber.nothingSaid(Data(count: 160_000), voiced: 0), "still ist nur, was nicht herausragt")
    }

    @MainActor private static func history() {
        var cal = Calendar(identifier: .iso8601); cal.timeZone = .current
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 15))!    // Sonntag
        let clips = [0, 0, 1, 2, 6, 7, 8, 13, 14, 60].map { d in
            Entry.clip(Clip.test("\(d)", at: cal.date(byAdding: .day, value: -d, to: now)!)) }
        let got = Chapter.make(clips.shuffled(), now: now)
        check(got.map(\.title) == ["Heute", "Gestern", "Freitag", "Montag", "14. bis 20. Dezember", "7. bis 13. Dezember", "Oktober 2026"], "Abschnitte: \(got.map(\.title))")
        check(got.map(\.count) == [2, 1, 1, 1, 3, 1, 1] && got[4].days.count == 3, "Zahlen: \(got.map(\.count))")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("diktat-test-\(getpid())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("schluessel"), good = "sk-or-v1-" + String(repeating: "0a", count: 12)
        check(!Transcriber.saveKey("mein Passwort", to: file) && !Transcriber.saveKey("sk-ant-0123456789abcdef0123", to: file) && Transcriber.saveKey(" \(good)\n", to: file)
              && (try? String(contentsOf: file, encoding: .utf8)) == good
              && (try? FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int) == 0o600, "Schlüssel: nur echtes Format, nur fuer mich lesbar")
        let app = dir.appendingPathComponent("Probe.app").path, code = "dk_" + String(repeating: "b", count: 43)
        try? FileManager.default.createDirectory(atPath: app, withIntermediateDirectories: true)
        for mark in ["dk_" + String(repeating: "X", count: 43), code] { setxattr(app, "de.skael.einladung", mark, mark.utf8.count, 0, 0); Transcriber.adoptInvitation(from: app, to: file)
            check((try? String(contentsOf: file, encoding: .utf8)) == (mark == code ? code : good) && getxattr(app, "de.skael.einladung", nil, 0, 0, 0) < 0, "Einladung aus dem Download: \(mark.prefix(6))") }
        let clean = Report.scrub("\(NSHomeDirectory())/x Bearer \(good) dk_\(String(repeating: "a", count: 43)) fertig")
        check(!clean.contains(good) && !clean.contains("aaaa") && !clean.contains(NSHomeDirectory()) && clean.hasSuffix("fertig"), "Bericht ohne Schlüssel und Namen: \(clean)")
        check(Report.crash("{}\n{\"termination\":{\"namespace\":\"CODESIGNING\",\"indicator\":\"Launch Constraint Violation\"},\"faultingThread\":0,\"exception\":{\"type\":\"EXC_BREAKPOINT\"},\"usedImages\":[{\"name\":\"Diktat\"}],\"threads\":[{\"frames\":[{\"imageIndex\":0,\"symbol\":\"finish\"},{\"imageIndex\":7,\"imageOffset\":5}]}]}")?.contains("CODESIGNING: Launch Constraint Violation\n  Diktat finish\n  ? +5") == true, "Absturz lesbar")
        check(!ClipStore.isSecret("sk-learn ist gut") && !ClipStore.isSecret("Schick mir ghp_0123456789abcdef0123 bitte"), "normaler Text ist kein Schluessel")
        let board = NSPasteboard(name: .init("diktat-test-\(getpid())")); defer { board.releaseGlobally() }
        let store = ClipStore(dir), long = String(repeating: "lang ", count: 2000)
        func put(_ s: String, _ extra: String? = nil) {
            board.clearContents(); board.setString(s, forType: .string)
            if let extra { board.addTypes([.init(extra)], owner: nil) }
            look()
        }
        func look() { var done = false; Task { @MainActor in await store.look(board); done = true }; while !done { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) } }
        put("eins"); put("zwei"); put("geheim", "org.nspasteboard.ConcealedType"); put("selbst", ClipStore.mine.rawValue); put("sk-or-v1-" + String(repeating: "0a", count: 12)); put("ghp_0123456789abcdef0123\n"); put(long); put("eins"); put(long)
        check(store.items.map { $0.text.prefix(4) } == ["lang", "eins", "zwei"], "Kopiertes: \(store.items.map { $0.text.prefix(9) })")
        check(ClipStore(dir).items.map(\.id) == store.items.map(\.id) && store.fullText(store.items[0]) == long, "Kopiertes nach Neustart")
        // So legen Programme ihr Kopiertes wirklich ab: was, und was im Verlauf stehen soll (nil = nichts)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 7, pixelsHigh: 5, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        func images() -> [String] { for _ in 0..<40 where store.items.first?.kind != .image { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }; return store.items.filter { $0.kind == .image }.map(\.text) }
        let png = rep.representation(using: .png, properties: [:])!, tiff = rep.tiffRepresentation!, styled = NSAttributedString(string: "formatiert"), all = NSRange(location: 0, length: 10)
        let rtf = styled.rtf(from: all, documentAttributes: [:])!, rtfd = styled.rtfd(from: all, documentAttributes: [:])!
        let page = NSMutableData(); var box = CGRect(x: 0, y: 0, width: 30, height: 20)
        let pdf = CGContext(consumer: CGDataConsumer(data: page)!, mediaBox: &box, nil)!; pdf.beginPDFPage(nil); pdf.fill([box]); pdf.endPDFPage(); pdf.closePDF()
        func other(_ type: String) -> Data { let d = NSMutableData(), to = CGImageDestinationCreateWithData(d, type as CFString, 1, nil)!; CGImageDestinationAddImage(to, rep.cgImage!, nil); CGImageDestinationFinalize(to); return d as Data }
        let pad = dir.appendingPathComponent("CleanShot 2026-12-28 at 17.22.51@2x.png"); try? png.write(to: pad)
        func t(_ s: String) -> Data { Data(s.utf8) }
        let cases: [(String, [[String: Data]], String?)] = [
            ("Texteditor", [["public.utf8-plain-text": t("a\nb"), "public.rtf": rtf]], "a\nb"),
            ("Word", [["public.utf8-plain-text": t("Absatz"), "public.rtf": rtf, "public.html": t("<p>Absatz</p>"), "com.adobe.pdf": page as Data]], "Absatz"),
            ("Excel, Text und Bild davon", [["public.utf8-plain-text": t("1\t2\r3\t4"), "public.html": t("<table>"), "public.png": png, "com.adobe.pdf": page as Data]], "1\t2\r3\t4"),
            ("Chrome, Text", [["public.utf8-plain-text": t("Hallo"), "public.html": t("<b>Hallo</b>"), "org.chromium.source-url": t("https://skael.de")]], "Hallo"),
            ("Chrome, Bild", [["public.png": png, "public.html": t("<img src=x>")]], "7 × 5"),
            ("Safari, Bild mit Adresse", [["public.tiff": tiff, "public.url": t("https://skael.de/x.png"), "public.utf8-plain-text": t("https://skael.de/x.png")]], "7 × 5"),
            ("Adresse allein", [["public.url": t("https://skael.de/")]], "https://skael.de/"),
            ("nur RTF", [["public.rtf": rtf]], "formatiert"), ("nur RTFD", [["com.apple.flat-rtfd": rtfd]], "formatiert"),
            ("nur HTML", [["public.html": t("<style>p{}</style><p>Grüße&nbsp;&amp;&#32;mehr</p><p>zwei</p>")]], "Grüße & mehr\nzwei"),
            ("mehrere Teile", [["public.utf8-plain-text": t("eins")], ["public.utf8-plain-text": t("zwei")]], "eins\nzwei"),
            ("Emoji und Arabisch", [["public.utf8-plain-text": t("👩‍👩‍👧 مرحبا")]], "👩‍👩‍👧 مرحبا"),
            ("JPEG", [["public.jpeg": other("public.jpeg")]], "7 × 5"), ("GIF", [["com.compuserve.gif": other("com.compuserve.gif")]], "7 × 5"), ("HEIC", [["public.heic": other("public.heic")]], "7 × 5"),
            ("PDF aus Vorschau", [["com.adobe.pdf": page as Data]], "60 × 40"),
            ("Figma-Objekt", [["public.html": t("<meta charset='utf-8'><span data-metadata=\"x\"></span>")]], nil),
            ("Webseite, nur ein Bild markiert", [["public.html": t("<img alt=\"a\" src=\"https://skael.de/a.png?x=1&amp;y=2\" width=3>")]], "https://skael.de/a.png?x=1&y=2"),
            ("nur Leerzeichen", [["public.utf8-plain-text": t("  \n")]], nil),
            ("kaputtes Bild", [["public.png": t("kein Bild")]], nil),
            ("vom iPhone", [["public.utf8-plain-text": t("fern"), "com.apple.is-remote-clipboard": t("")]], "fern"),
            ("vom iPhone, Foto", [["public.jpeg": other("public.jpeg"), "com.apple.is-remote-clipboard": t("")]], "7 × 5"),
            ("vom iPhone, Foto als Datei", [["public.file-url": Data(pad.absoluteString.utf8), "com.apple.is-remote-clipboard": t("")]], "7 × 5"),
            ("vom iPhone, Schluessel", [["public.utf8-plain-text": t("sk-or-v1-" + String(repeating: "0a", count: 12)), "com.apple.is-remote-clipboard": t("")]], nil),
            ("vom iPhone, leer", [["com.apple.is-remote-clipboard": t("")]], nil),
            ("Text aus einem Hilfsprogramm", [["public.utf8-plain-text": t("auto"), "org.nspasteboard.AutoGeneratedType": t("")]], nil),
            ("Bild aus einem Hilfsprogramm", [["public.png": png, "org.nspasteboard.AutoGeneratedType": t("")]], "7 × 5"),
            ("Datei aus dem Finder", [["public.file-url": t("file:///Volumes/Platte/Rechnung%201.pdf"), "public.utf8-plain-text": t("Rechnung 1.pdf")]], "/Volumes/Platte/Rechnung 1.pdf"),
            ("zwei Dateien", [["public.file-url": t("file:///Volumes/Platte/a.png")], ["public.file-url": t("file:///Volumes/Platte/b.png")]], "/Volumes/Platte/a.png\n/Volumes/Platte/b.png"),
            ("CleanShot, Zwischendatei", [["public.file-url": Data(pad.absoluteString.utf8)]], "7 × 5"),
        ]
        for (name, parts, want) in cases {
            let before = store.items.count
            board.clearContents()
            board.writeObjects(parts.map { part in let item = NSPasteboardItem(); for (type, data) in part { item.setData(data, forType: .init(type)) }; return item })
            look()
            let got = store.items.count > before ? store.items[0].text : nil
            check(got == want, "Kopiert aus \(name): \(got ?? "nichts")")
            if got != nil { store.remove(store.items[0]) }
        }
        check(ClipStore.fleeting("/x/Library/Application Support/CleanShot/media/a.png") && !ClipStore.fleeting("/x/Library/Mobile Documents/com~apple~CloudDocs/a.png") && !ClipStore.fleeting("/x/Library/CloudStorage/GoogleDrive/a.png"), "Bild in iCloud bleibt eine Datei")
        // Erst kopiert, gleich darauf auch als Datei abgelegt: ein Eintrag
        board.clearContents(); board.setData(png, forType: .png); look(); store.shot(pad); RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        check(images() == ["7 × 5"], "Bild kopiert und gespeichert: \(images())"); store.remove(store.items[0])
        let shot = dir.appendingPathComponent("Bildschirmfoto.png"), film = dir.appendingPathComponent("Film.mov")
        try? rep.representation(using: .png, properties: [:])?.write(to: shot); try? Data([0]).write(to: film)
        check(["Bildschirmfoto 2026-12-28 um 17.22.51.png", "Screenshot 2026-12-28 at 4.22.51\u{202F}PM.png", "Capture d’écran 2026-12-28 à 17.22.51 (2).png", pad.path, "SCR-20261228-qwer.png"].allSatisfy(ClipStore.looksLikeShot)
              && !["Rechnung 2026-12-28.pdf", ".Screenshot 2026-12-28 at 4.22.51 PM.png-x1", "Urlaub.png"].contains(where: ClipStore.looksLikeShot), "Name eines Screenshots")
        store.shot(film); store.shot(shot); store.shot(shot)
        check(images() == ["7 × 5"] && store.image(store.items[0]) != nil, "Screenshot aus einer Datei: \(store.items.map(\.text))"); store.remove(store.items[0])
        let usual = ["OpenRouter: 18 Wörter aus 6.3 s Audio in 0.8 s", "Einfuegen: com.a, AXTextArea, pasted", "Mikrofon X an nach 0.05 s", "gestartet, 3 Aufnahmen"].map { "2026-12-28T15:46:27Z " + $0 + "\n" }.joined()
        check(Health.troubles(usual + "2026-12-28T15:46:27Z OpenRouter: Fehler 500\n") == ["2026-12-28T15:46:27Z OpenRouter: Fehler 500"], "Zustand nennt nur Fehler")
        check(JSONSerialization.isValidJSONObject(Health.state(hurdles: ["x"], copies: true)), "Zustand laesst sich verschicken")
        store.remove(store.items[1])
        check(ClipStore(dir).items.count == 2 && (try? String(contentsOf: dir.appendingPathComponent("verlauf.jsonl"), encoding: .utf8).contains("eins")) == false, "Geloeschtes ist weg")
    }

    /// Alle Abschnitte eines Ordners mit Aufnahmen noch einmal, wie beim Diktieren: je Zeile Weg, Dauer, alter und neuer Text.
    private static func measure(_ root: URL) -> Never {
        Task.detached {
            let transcriber = Transcriber(); transcriber.ear.warm()
            for _ in 0..<600 where !transcriber.ear.ready { try? await Task.sleep(for: .milliseconds(100)) }
            for dir in ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).sorted(by: { $0.path < $1.path }) {
                guard let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")), let rec = try? JSONDecoder().decode(Recording.self, from: data) else { continue }
                for seg in rec.segments {
                    guard let pcm = try? Wav.pcm(dir.appendingPathComponent("audio.wav"), from: seg.start, to: seg.end) else { continue }
                    let began = Date(), now = try? await transcriber.transcribe(pcm, voiced: seg.voiced), took = -began.timeIntervalSinceNow
                    let row: [String: Any] = ["s": seg.end - seg.start, "stimme": seg.voiced, "wolke": seg.text ?? "", "engine": seg.engine ?? "", "neu": ["ms": took * 1000, "t": now?.text ?? "FEHLER", "weg": now?.engine.rawValue ?? ""]]
                    print(String(decoding: (try? JSONSerialization.data(withJSONObject: row)) ?? Data(), as: UTF8.self))
                }
            }
            exit(0)
        }
        dispatchMain()
    }

    private static func probe(_ args: [String]) -> Never {
        guard args.count > 1 else { print("Datei fehlt"); exit(2) }
        let speed = args.count > 2 ? Double(args[2]) ?? 1 : 1
        let source = URL(fileURLWithPath: args[1])
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("diktat-probe-\(getpid()).wav")
        Task.detached {
            let transcriber = Transcriber(); transcriber.ear.warm()    // wie beim Start der App
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            print("Wege: \(await transcriber.check()) online=\(transcriber.online)")
            let rec = Recorder(url: target), lock = NSLock(), t0 = Date()
            var tasks: [(Segment, Task<Transcript, Error>)] = []
            rec.onSegment = { seg in
                let task = Task { try await transcriber.transcribe(Wav.pcm(target, from: seg.start, to: seg.end), voiced: seg.voiced) }
                lock.withLock { tasks.append((seg, task)) }
                print(String(format: "%6.2f s  Abschnitt %.1f-%.1f (Sprache %.1f)", Date().timeIntervalSince(t0), seg.start, seg.end, seg.voiced))
            }
            do {
                try rec.simulate(Wav.pcm(source, from: 0, to: Wav.seconds(source)), speed: speed)
                let total = await withCheckedContinuation { c in rec.stop { c.resume(returning: $0) } }
                let stopped = Date()
                for (seg, task) in lock.withLock({ tasks }) {
                    let r = try await task.value
                    print("[\(Int(seg.start)) s, \(r.engine.rawValue)] \(r.text)")
                }
                print(String(format: "Audio %.1f s, Text %.2f s nach dem Stopp", total, Date().timeIntervalSince(stopped)))
                try? FileManager.default.removeItem(at: target)
                exit(0)
            } catch { print("FEHLER: \(error)"); exit(1) }
        }
        dispatchMain()
    }
}
