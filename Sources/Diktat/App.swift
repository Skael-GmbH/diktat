import AppKit
import ClipKit
import DiktatCore
import NotchKit

/// Der Ablauf: Fn -> Aufnahme -> Abschnitte transkribieren, schon waehrend gesprochen wird -> einfuegen.
@MainActor
final class App: NSObject, NSApplicationDelegate {
    private let store = Store()
    private let clips = ClipStore(Paths.clips)
    private var loading: String?          // Fortschritt des Modells
    private let status = AppStatus()
    private let transcriber = Transcriber()
    private let notch = NotchController()
    private let fn = FnMonitor()
    private let updater = Updater()
    private let setup = Setup()

    private struct Live { let id: String; let recorder: Recorder; var locked = false; var live = false; var lost = false; var free = false
                          let since = Date(); let keys = App.keysPressed(), touched = Paster.touched(); let awake: NSObjectProtocol }
    private var live: Live?
    private var jobs: [String: [Task<Void, Never>]] = [:]    // je Aufnahme ihre laufenden Abschnitte
    private var edits: Task<Void, Never>?                        // sieht nach dem Einfuegen, ob jemand Namen verbessert
    private var pending: Set<String> = []                     // gestoppt, Text noch nicht fertig
    private var delivery: Task<Void, Never>?                  // Einfuegen streng nacheinander
    private var hindrances: [Hindrance] = []
    private var unattended = false                            // „Anmeldeobjekte“ laesst Diktat nicht von selbst starten
    private var warned: Set<String> = []
    private var checkedAt = Date.distantPast
    private var axWait: Timer?
    private var arrived: Task<Void, Never>?                   // solange steht der gruene Haken
    private var fnMisses = 0                                  // Freigabe da, Taste trotzdem nicht erreichbar
    private var hourly: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        store.load()
        notch.setContent(HistoryView(
            store: store, clips: clips, status: status,
            copy: { [weak self] entry in self?.copy(entry) },
            regenerate: { [weak self] rec in self?.regenerate(rec.id) },
            reveal: { NSWorkspace.shared.activateFileViewerSelecting([Paths.audio($0.id)]) },
            fix: { [weak self] fix in self?.run(fix) },
            more: { [weak self] in self?.more() },
            close: { [weak self] in self?.notch.close() }))
        clips.onTrouble = { [weak self] in Log.write("Zwischenablage-Verlauf: \($0)"); Health.count(.merkfehler); self?.refresh(deep: false) }
        fn.watchMain(); fn.single = tapsFn
        clips.onAdd = { [weak self] kind in self?.remembered(kind) }
        if !clips.items.isEmpty { UserDefaults.standard.set(true, forKey: "kopiertesErklaert") }    // kennt es schon
        if remembersCopies { clips.watch() }
        notch.onOpenChange = { [weak self] open in if open { self?.refresh(deep: true) } }
        fn.onAction = { [weak self] action in self?.handle(action) }
        transcriber.onOnlineChange = { [weak self] _ in
            self?.refresh(deep: true, force: true)
        }
        connectFn()
        setup.check = { [weak self] in await self?.transcriber.check() ?? [] }
        setup.onFinish = { [weak self] in UserDefaults.standard.set(true, forKey: "autostartErklaert"); self?.settled() }    // steht dort auf der letzten Seite
        setup.connect = { [weak self] in
            guard let self else { return false }
            if !fn.running { connectFn() }
            return fn.running
        }
        AccessGuide.shared.beforeReset = { [weak self] in self?.fn.stop() }
        fn.onStolen = { [weak self] in self?.stolen() }
        fn.onLost = { [weak self] in Log.write("Freigabe weg, Tasten-Abgriff abgebaut"); self?.connectFn(); self?.refresh(deep: false) }
        if UserDefaults.standard.bool(forKey: "geradeAktualisiert") {
            UserDefaults.standard.removeObject(forKey: "geradeAktualisiert")
            notch.notify(.init(tone: .good, symbol: "checkmark", title: "Diktat ist aktualisiert", detail: "Version \(Updater.build)", sticky: true))
        }
        if Setup.missing == .say { Setup.done = true }    // schon alles da, etwa nach einem Update
        // Eine entzogene Freigabe fuehrt durch dasselbe Fenster. Fehlt nur der Zugang, genuegt spaeter der Hinweis.
        if Setup.done, [.say, .access].contains(Setup.missing) { settled() } else { setup.show() }
        recover()

        // Nur Ereignisse, kein Dauertakt: aufwachen, Freigabe geaendert, einmal je Stunde.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.connectFn(); self?.refresh(deep: true, force: true) }
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.fn.recheck() }
            // Kommt die Freigabe dazu, geht die Meldung dem neuen Zustand voraus.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated {
                Permissions.listChanged = !AccessGuide.shared.resetting
                self?.connectFn(); self?.refresh(deep: false)
            } }
        }
        updater.isFree = { [weak self] in
            guard let self else { return false }
            return live == nil && pending.isEmpty && status.regenerating.isEmpty && NSApp.modalWindow == nil
        }
        updater.isQuiet = { [weak self] in
            self?.loading == nil && CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) > 120
        }
        updater.onNews = { [weak self] news in
            let notice: NotchNotice = switch news {
            case .loading(let n): .init(tone: .neutral, symbol: "arrow.down.circle", title: "Version \(n) wird geladen", detail: "Diktat startet danach kurz neu.", sticky: true)
            case .restarting: .init(tone: .neutral, symbol: "arrow.clockwise", title: "Diktat startet gleich neu", sticky: true)
            case .current: .init(tone: .good, symbol: "checkmark", title: "Du hast die neueste Version", detail: "Version \(Updater.build)", sticky: true)
            case .failed(let why): .init(tone: .warn, symbol: "exclamationmark.triangle.fill", title: "Update hat nicht geklappt", detail: why)
            }
            self?.notch.notify(notice)
        }
        updater.onStuck = { [weak self] in
            self?.notch.notify(.init(tone: .warn, symbol: "arrow.down.circle.fill", title: "Neue Version von Diktat", detail: "Dieses Mal musst du sie einmal selbst laden.",
                                     sticky: true, action: ("Laden", { NSWorkspace.shared.open(Updater.page) })))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in MainActor.assumeIsolated { self?.reportHealth(); self?.updater.check() } }
        // Kein NSBackgroundActivityScheduler: der wartet im Akkubetrieb aufs Ladegeraet, und Updates kaemen dort nie an.
        hourly = .scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh(deep: true, force: true); self?.clips.prune(); self?.reportHealth(); self?.updater.check(); self?.fetchModel(); if Setup.done { self?.becomeService() } }
        }
        hourly?.tolerance = 600
        Log.write("gestartet, \(store.items.count) Aufnahmen"); transcriber.ear.warm()
    }

    /// Eingerichtet: ab jetzt als Dienst, und fuer unterwegs ohne Netz kommt das lokale Modell nach.
    private func settled() {
        becomeService(); explainAutostart()
        warned.insert("Lokales Modell fehlt")
        refresh(deep: true, force: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in MainActor.assumeIsolated { self?.fetchModel() } }
    }

    /// Wer vor Version 53 eingerichtet hat, erfaehrt es einmal hier, sobald es wirklich gilt.
    private func explainAutostart() {
        guard Autostart.isService, Autostart.wanted, !UserDefaults.standard.bool(forKey: "autostartErklaert") else { return }
        Task {
            // Beim Start kommen oft noch andere Meldungen, die diese ersetzten. Darum warten, bis die Notch frei ist.
            repeat { try? await Task.sleep(for: .seconds(20)) } while live != nil || !pending.isEmpty || !notch.isFree
            guard Autostart.wanted, !UserDefaults.standard.bool(forKey: "autostartErklaert") else { return }
            UserDefaults.standard.set(true, forKey: "autostartErklaert")
            notch.notify(.init(tone: .good, symbol: "power", title: "Diktat startet jetzt mit deinem Mac", detail: "Du musst es nicht mehr selbst öffnen. Abschalten kannst du das hier unter „…“.", sticky: true))
        }
    }

    private func becomeService() { Autostart.ensure { [weak self] in self.map { $0.live == nil && $0.pending.isEmpty && !$0.notch.isOpen } ?? true } }

    private func reportHealth() { Health.send(transcriber, Health.state(hurdles: status.hurdles.map(\.title), copies: remembersCopies)) }

    private func fetchModel() {
        guard Setup.done, !Ear.installed, !transcriber.metered, transcriber.online,
              (try? Paths.base.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0 > 10_000_000_000 else { return }
        loadModel(quiet: true)
    }

    /// Doppelklick auf die laufende App: weiter einrichten, sonst gibt es nichts zu zeigen ausser der Notch.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        notch.settleAgain()
        if Setup.done { notch.notify(.init(tone: .good, symbol: "checkmark", title: "Diktat läuft", detail: "\(tapsFn ? "Tipp Fn an" : "Halt Fn") und sprich. Alles Weitere liegt hier oben in der Notch.")) } else { setup.show() }
        return false
    }

    /// diktat://einladung/dk_… von der Einladungsseite. Ein vorhandener Zugang wird nie still ersetzt: den Link kann jede Webseite aufrufen.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first, url.host == "einladung", url.lastPathComponent.hasPrefix("dk_") else { return }
        if Transcriber.access != "keiner", !Transcriber.uses(url.lastPathComponent) {
            let alert = NSAlert()
            alert.messageText = "Einladung übernehmen?"; alert.informativeText = "Dein bisheriger Zugang wird dadurch ersetzt."
            alert.addButton(withTitle: "Übernehmen"); alert.addButton(withTitle: "Abbrechen")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        setup.take(url.lastPathComponent)
        if !Setup.done { return setup.show() }
        refresh(deep: true, force: true)
        notch.notify(.init(tone: .good, symbol: "checkmark", title: "Einladung übernommen"))
    }

    // MARK: Fn

    private func connectFn() {
        if Permissions.trusted {
            if fn.start() {
                guard axWait != nil else { return }
                axWait?.invalidate(); axWait = nil; fnMisses = 0
                Log.write("Freigabe da, Fn-Taste verbunden")
                guard !setup.isOpen else { return }
                return notch.notify(.init(tone: .good, symbol: "checkmark", title: "Diktat ist bereit", detail: "\(tapsFn ? "Tipp Fn an" : "Halt Fn") und sprich."))
            }
            fnMisses += 1
            if fnMisses == 1 { Log.write("Fn-Taste laesst sich trotz Freigabe nicht anbinden") }
        } else { fn.stop() }
        guard axWait == nil else { return }
        axWait = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, Permissions.trusted else { return }
                self.connectFn(); self.refresh(deep: false)
            }
        }
    }

    private func handle(_ action: FnGesture.Action) {
        switch action {
        case .start: start()
        case .stop: stop()
        case .lock where live == nil: fn.forget()    // der Start ging schief
        case .lock: live?.locked = true; live?.free = true; showActivity()
        case .unlock: live?.locked = false; showActivity()
        }
    }

    // MARK: Wer noch auf Fn hoert

    private var rival: (app: NSRunningApplication?, steals: Bool)?    // bewiesen, nicht vermutet
    private var suspect: NSRunningApplication?
    private var thefts = 0

    /// Fn wurde gedrueckt und kam hier nicht an. Der Monitor hat sie sich da schon zurueckgeholt; erst wenn das nicht haelt (zweimal ohne ein Diktat dazwischen), wird es ein Hinweis.
    private func stolen() {
        thefts += 1; Health.count(.fnGestohlen)
        let who = Rivals.swallowing()
        Log.write("Fn kam nicht an, zurueckgeholt (\(thefts)). Tasten faengt auch ab: \(who.compactMap(\.bundleIdentifier).joined(separator: ", "))")
        if thefts == 1 { return notch.notify(.init(tone: .good, symbol: "keyboard", title: "Fn zurückgeholt", detail: "Eine andere App hatte die Taste abgefangen. Drück sie noch einmal.")) }
        rival = (who.count == 1 ? who[0] : nil, true)
        apply(quiet: false)
    }

    /// Oeffnet jemand das Mikrofon mit uns und schliesst es mit uns, haengt er an derselben Taste. Erst beim zweiten Mal gilt es als bewiesen.
    private func watchRivals(_ id: String) {
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard live?.id == id else { return }
            var with = await Rivals.recording()
            with.remove(getpid())
            while live?.id == id, !with.isEmpty { try? await Task.sleep(for: .seconds(1)) }
            if !with.isEmpty { try? await Task.sleep(for: .seconds(1.5)); if live != nil { return }; with.subtract(await Rivals.recording()) }
            let app = with.lazy.compactMap { Rivals.owner($0) }.first
            defer { suspect = app }
            guard let app else { if rival?.steals == false { rival = nil; apply(quiet: true) }; return }
            Log.write("Nimmt mit auf: \(app.bundleIdentifier ?? "?")")
            guard app == suspect else { return fn.reclaim() }    // vielleicht reicht es, wieder vorn zu stehen
            rival = (app, false)
            apply(quiet: false)
        }
    }

    // MARK: Aufnahme

    private func start() {
        guard live == nil else { return }
        transcriber.ear.warm()
        thefts = 0; if rival?.steals == true { rival = nil }    // die Taste kommt an
        refresh(deep: false, quiet: true)
        if let hurdle = status.hurdles.first(where: \.blocking) {
            Log.write("Start geht nicht: \(hurdle.title)")
            if hurdle.fix == nil { Permissions.request { [weak self] in self?.refresh(deep: false) } }
            return notch.notify(.init(tone: .bad, symbol: "mic.slash.fill", title: hurdle.title, detail: hurdle.detail, sticky: true, action: open(hurdle)))
        }
        var id: String?
        do {
            let rec = try store.create()
            id = rec.id
            let recorder = Recorder(url: Paths.audio(rec.id))
            // Der Kern meldet von seinem Aufnahme-Thread; ueber die Hauptschlange bleibt die Reihenfolge erhalten.
            recorder.onSegment = { [weak self] seg in DispatchQueue.main.async { MainActor.assumeIsolated { self?.add(seg, to: rec.id) } } }
            recorder.onLevel = { [weak self] level in DispatchQueue.main.async { MainActor.assumeIsolated { self?.notch.level = level } } }
            recorder.onLive = { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.live?.live = true; self?.showActivity() } } }
            recorder.onTrouble = { [weak self] t in DispatchQueue.main.async { MainActor.assumeIsolated { self?.trouble(t) } } }
            try recorder.start()
            live = Live(id: rec.id, recorder: recorder,
                        awake: ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Aufnahme"))
            Paster.prepare()
            watchRivals(rec.id)
            showActivity()
            apply(quiet: false)
            // Warnen, bevor jemand zehn Minuten umsonst spricht.
            if !Transcriber.canTranscribe(currentHindrances()) {
                notch.notify(.init(tone: .warn, symbol: "exclamationmark.triangle.fill", title: "Transkription geht gerade nicht",
                                   detail: "Ich nehme auf und speichere alles. Den Text holst du dann mit „Nochmal versuchen“.", sticky: true))
            }
        } catch {
            if let id { store.discard(id) }
            Log.write("Start: \(error.localizedDescription)")
            notch.notify(.init(tone: .bad, symbol: "externaldrive.badge.xmark", title: "Aufnahme startet nicht", detail: error.localizedDescription, sticky: true))
        }
    }

    private func stop() {
        guard let done = live else { return }
        live = nil
        // Beim Halten getippt, nie freihaendig: vermutlich war Fn nur Zusatztaste (Fn+Pfeil, Fn+Entf).
        let typed = !done.free && Self.keysPressed() != done.keys
        pending.insert(done.id)
        showActivity()
        done.recorder.stop { [weak self] total in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                ProcessInfo.processInfo.endActivity(done.awake)
                self?.finish(done.id, total: total, gap: Date().timeIntervalSince(done.since) - total, typed: typed, begun: done.touched)
            } }
        }
    }

    private nonisolated static func keysPressed() -> UInt32 {
        CGEventSource.counterForEventType(.hidSystemState, eventType: .keyDown)
    }

    private func add(_ seg: Segment, to id: String) {
        store.update(id) { $0.segments.append(seg); $0.duration = seg.end }
        jobs[id, default: []].append(Task { [weak self] in await self?.transcribe(seg, of: id) })
    }

    private func transcribe(_ seg: Segment, of id: String) async {
        do {
            let result = try await transcriber.transcribe(Wav.pcm(Paths.audio(id), from: seg.start, to: seg.end), voiced: seg.voiced)
            store.update(id) { rec in
                guard let i = rec.segments.firstIndex(where: { $0.start == seg.start }) else { return }
                rec.segments[i].text = result.text; rec.segments[i].engine = result.engine.rawValue
            }
            Health.count(result.engine == .cloud ? .cloud : .lokal)
            endForgotten(id)
            if result.engine == .cloud, !result.text.isEmpty, hindrances.contains(.offline) { hindrances.removeAll { $0 == .offline }; apply(quiet: true) }
        } catch is CancellationError {
            return
        } catch {
            store.update(id) { $0.note = error.localizedDescription }
            Log.write("Abschnitt \(id) ab \(Int(seg.start)) s: \(error.localizedDescription)")
            refresh(deep: true, force: true)
            if live?.id == id {
                notch.notify(.init(tone: .warn, symbol: "exclamationmark.triangle.fill", title: "Text hakt gerade",
                                   detail: "Sprich ruhig weiter, das Audio wird gespeichert.", sticky: true))
            }
        }
    }

    /// Ein einzelner Tap startet auch mal aus Versehen, und das Beenden vergisst sich. Dann soll das Mikrofon nicht stundenlang offen sein.
    private func endForgotten(_ id: String) {
        guard tapsFn, let live, live.id == id, live.locked, store.get(id)?.quiet ?? 0 >= 120 else { return }
        stop(); fn.forget()
        notch.notify(.init(tone: .good, symbol: "mic.slash", title: "Aufnahme beendet", detail: "Zwei Minuten lang hat niemand gesprochen.", sticky: true))
    }

    /// `gap`: so lange lief die Aufnahme, ohne dass Ton auf die Platte kam. Der Anlauf des Mikrofons (unter 3 s) zaehlt nicht.
    private func finish(_ id: String, total: Double, gap: Double, typed: Bool, begun: UInt32) {
        guard let rec = store.get(id) else { return }
        // Versehentlicher Tap (z. B. Fn+Pfeil)? Das Hinhoeren dauert beim ersten Mal, darum abseits des Haupt-Threads.
        let slip = total < (typed ? 10 : 1.2) && rec.segments.reduce(0, { $0 + $1.voiced }) < Transcriber.leastVoiced
        store.update(id) { $0.duration = total; $0.status = .transcribing; $0.gap = gap > 3 ? gap : nil }
        // Einfuegen in der Reihenfolge des Sprechens, nicht des Fertigwerdens.
        let before = delivery
        delivery = Task {
            if slip, await !Task.detached(operation: { Transcriber.hearsVoice((try? Wav.pcm(Paths.audio(id), from: 0, to: total)) ?? Data()) }).value {
                // Nichts gesagt, nichts behalten.
                jobs[id]?.forEach { $0.cancel() }
                jobs[id] = nil; pending.remove(id); store.discard(id); showActivity()
                if gap > 3 {
                    notch.notify(.init(tone: .bad, symbol: "mic.slash.fill", title: "Nichts aufgenommen", detail: "Das Mikrofon lieferte \(Int(gap)) s lang keinen Ton.", sticky: true))
                }
                await before?.value
                return
            }
            for job in jobs[id] ?? [] { await job.value }
            jobs[id] = nil
            // Was unterwegs gescheitert ist, bekommt einen zweiten Versuch, bevor es als Fehler gilt.
            for seg in store.get(id)?.segments ?? [] where seg.text == nil { await transcribe(seg, of: id) }
            settle(id)
            await before?.value
            var landed = false
            if let rec = store.get(id), rec.status == .done { landed = await deliver(rec, begun: begun) }
            pending.remove(id)
            if landed {
                arrived?.cancel()
                arrived = Task { try? await Task.sleep(for: .seconds(1.3)); if !Task.isCancelled { arrived = nil; showActivity() } }
            }
            showActivity()
        }
    }

    /// Alle Abschnitte sind durch: Endzustand festhalten und Fehler laut machen.
    private func settle(_ id: String) {
        guard let rec = store.get(id) else { return }
        let missing = rec.segments.contains { $0.text == nil }
        store.update(id) {
            $0.status = missing ? .failed : rec.text.isEmpty ? .empty : .done
            if !missing { $0.note = nil }
        }
        if missing {
            Health.count(.gescheitert)
            notch.notify(.init(tone: .bad, symbol: "waveform.badge.exclamationmark", title: "Transkription fehlgeschlagen",
                               detail: rec.text.isEmpty ? "Dein Audio ist gespeichert." : "Ein Teil fehlt. Dein Audio ist gespeichert.",
                               sticky: true, action: ("Nochmal versuchen", { [weak self] in self?.regenerate(id) })))
        } else if rec.text.isEmpty {
            notch.notify(.init(tone: .warn, symbol: "ear.trianglebadge.exclamationmark", title: "Nichts gehört", detail: "Das Audio liegt im Verlauf."))
        }
    }

    /// Fuegt dort ein, wo beim Fertigwerden die Tastatur ist.
    /// ponytail: wer in den ein, zwei Sekunden danach das Fenster wechselt, bekommt den Text im neuen. Stoert das: Ziel beim Loslassen merken.
    /// true = angekommen, dann genuegt der kleine Haken. Eine Karte gibt es nur, wenn etwas zu tun ist.
    private func deliver(_ rec: Recording, begun: UInt32) async -> Bool {
        var notice: NotchNotice
        switch await Paster.deliver(rec.text, begun: begun) {
        case .pasted:
            Health.count(.eingefuegt); watchEdits(rec.text)
            guard rec.gap != nil else { return true }
            notice = .init(tone: .good, symbol: "checkmark", title: "Eingefügt")
        case .clipboard(let why):
            Health.count(.danebengefuegt)
            notice = .init(tone: .warn, symbol: "doc.on.clipboard", title: "Hey, drück Command+V",
                           detail: "Es wurde in dein Clipboard kopiert. \(why).", keys: ["⌘", "V"])
        case .lost:
            Health.count(.danebengefuegt)
            notice = .init(tone: .bad, symbol: "doc.on.clipboard", title: "Zwischenablage blockiert", detail: "Dein Text steht hier im Verlauf.", sticky: true)
        }
        if let gap = rec.gap {
            notice.detail = [notice.detail, "Achtung: \(Int(gap)) s fehlen, da kam kein Ton an."].compactMap { $0 }.joined(separator: " ")
            notice.sticky = true
            if notice.tone != .bad { notice.tone = .warn }
        }
        notch.notify(notice)
        return false
    }

    /// Verbessert jemand im eingefuegten Text einen Namen, merkt sich Diktat die Schreibweise. Nichts davon verlaesst den Mac.
    private func watchEdits(_ text: String) {
        edits?.cancel()
        edits = Task {
            let sure = await Paster.corrections(of: text) { live == nil }
            guard !Task.isCancelled, let new = try? Words.remember(sure), !new.isEmpty else { return }
            Log.write("Schreibweisen gelernt: \(new.count)")
            notch.notify(.init(tone: .good, symbol: "character.book.closed.fill", title: "Gemerkt: \(new.map(\.right).joined(separator: ", "))",
                               detail: new.compactMap(\.wrong).first.map { "Ab jetzt statt „\($0)“." }, action: ("Vergessen", { try? Words.forget(new) })))
        }
    }

    private func trouble(_ t: Recorder.Trouble) {
        Log.write("Aufnahme: \(t)")
        // Der Zustand haengt an der Anzeige selbst, nicht nur an einer Meldung, die man wegwischt.
        switch t {
        case .reconnecting, .noMic: live?.lost = true; showActivity()
        case .reconnected: live?.lost = false; showActivity(); ["Mikrofon weg", "Mikrofon geht nicht"].forEach { notch.clearNotice($0) }
        default: break
        }
        switch t {
        case .reconnecting:
            notch.notify(.init(tone: .bad, symbol: "mic.badge.xmark", title: "Mikrofon weg", detail: "Ich verbinde neu. Bisheriges ist gespeichert.", sticky: true))
        case .reconnected:
            notch.notify(.init(tone: .good, symbol: "mic.fill", title: "Mikrofon ist wieder da"))
        case .noMic(let why):
            notch.notify(.init(tone: .bad, symbol: "mic.slash.fill", title: "Mikrofon geht nicht", detail: why, sticky: true))
        case .disk(let why):
            notch.notify(.init(tone: .bad, symbol: "externaldrive.badge.xmark", title: "Speichern geht nicht", detail: "Ich halte den Ton im Speicher. Mach Platz frei. (\(why))", sticky: true))
        case .mute:
            notch.notify(.init(tone: .bad, symbol: "mic.slash.fill", title: "Ich höre nichts", detail: "Das Mikrofon liefert nur Stille.", sticky: true))
        }
    }

    // MARK: Verlauf

    private func copy(_ entry: Entry) {
        switch entry {
        case .clip(let clip): clips.copy(clip)
        case .rec(let rec):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(rec.text, forType: .string)
            NSPasteboard.general.addTypes([ClipStore.mine], owner: nil)
        }
    }

    /// Aus dem gespeicherten Audio neu transkribieren, mit laengeren Abschnitten (mehr Zusammenhang).
    private func regenerate(_ id: String, note: String? = nil) {
        guard let rec = store.get(id), !status.regenerating.contains(id), !pending.contains(id), live?.id != id else { return }
        status.regenerating.insert(id)
        showActivity()
        Task {
            defer { status.regenerating.remove(id); showActivity() }
            // Laufendes Diktat hat Vorrang, besonders ohne Netz: das lokale Modell kann nur einen nach dem anderen.
            while live != nil || !pending.isEmpty { try? await Task.sleep(for: .seconds(1)) }
            let url = Paths.audio(id)
            do {
                // Nach einem Fehlschlag nur nachholen, was fehlt. Ausser die Abschnitte decken nicht das ganze Audio ab (Absturz).
                let keep = rec.status == .failed && abs((rec.segments.last?.end ?? 0) - Wav.seconds(url)) < 0.1
                var segs = keep ? rec.segments : try await Task.detached { try Segmenter.split(url, minSeconds: 30) }.value
                let force = rec.status == .empty    // Der Nutzer sagt: da war etwas. Dann nicht wieder als Stille ueberspringen.
                var failure: Error?
                await withTaskGroup(of: (Int, Result<Transcript, Error>).self) { group in
                    func take(_ n: Int, _ result: Result<Transcript, Error>) {
                        switch result {
                        case .success(let t): segs[n].text = t.text; segs[n].engine = t.engine.rawValue
                        case .failure(let error): failure = error
                        }
                    }
                    var running = 0
                    for (i, seg) in segs.enumerated() where seg.text == nil {
                        // Hoechstens vier zugleich (ohne Netz einer): an langsamer Leitung liefen sonst alle in die Zeitgrenze.
                        while running >= (transcriber.online ? 4 : 1), let (n, r) = await group.next() { take(n, r); running -= 1 }
                        while live != nil { try? await Task.sleep(for: .seconds(1)) }
                        running += 1
                        group.addTask { [transcriber] in
                            do { return (i, .success(try await transcriber.transcribe(Wav.pcm(url, from: seg.start, to: seg.end), voiced: force ? max(seg.voiced, 0.3) : seg.voiced, sure: true))) }
                            catch { return (i, .failure(error)) }
                        }
                    }
                    for await (n, r) in group { take(n, r) }
                }
                if let failure {
                    // Was da ist, bleibt; der naechste Versuch holt nur noch den Rest.
                    if rec.status != .done { store.update(id) { $0.segments = segs } }
                    throw failure
                }
                store.update(id) {
                    $0.segments = segs; $0.duration = Wav.seconds(url)
                    $0.status = $0.text.isEmpty ? .empty : .done
                    $0.note = note
                }
                guard let fresh = store.get(id) else { return }
                if fresh.text.isEmpty {
                    notch.notify(.init(tone: .warn, symbol: "ear.trianglebadge.exclamationmark", title: "Nichts gehört", detail: "Das Audio liegt im Verlauf."))
                } else if rec.status == .failed {
                    copy(.rec(fresh))    // das Diktat kam nie im Feld an
                    notch.notify(.init(tone: .warn, symbol: "doc.on.clipboard", title: "Hey, drück Command+V", detail: "Es wurde in dein Clipboard kopiert.", keys: ["⌘", "V"]))
                } else {
                    notch.notify(.init(tone: note == nil ? .good : .warn, symbol: note == nil ? "checkmark" : "arrow.counterclockwise",
                                       title: note == nil ? "Neu erzeugt" : "Abgebrochene Aufnahme gerettet",
                                       sticky: note != nil, action: ("Kopieren", { [weak self] in self?.copy(.rec(fresh)) })))
                }
            } catch {
                Log.write("Neu erzeugen \(id): \(error.localizedDescription)")
                store.update(id) {
                    guard $0.status != .done else { return }    // der alte Text bleibt gueltig
                    $0.status = .failed; $0.duration = Wav.seconds(url); $0.note = error.localizedDescription
                }
                notch.notify(.init(tone: .bad, symbol: "waveform.badge.exclamationmark", title: "Neu erzeugen fehlgeschlagen",
                                   detail: "Dein Audio ist gespeichert.", sticky: true,
                                   action: ("Nochmal versuchen", { [weak self] in self?.regenerate(id, note: note) })))
            }
        }
    }

    /// Nach Absturz oder Neustart: angefangene Aufnahmen fertig machen.
    private func recover() {
        for rec in store.items where rec.status == .recording || rec.status == .transcribing {
            let url = Paths.audio(rec.id)
            if rec.status == .recording {
                notch.notify(.init(tone: .bad, symbol: "exclamationmark.octagon.fill", title: "Aufnahme abgebrochen", detail: "Bisheriges ist gespeichert. Drück Fn neu.", sticky: true))
            }
            guard Wav.seconds(url) >= 1.2 else { store.discard(rec.id); continue }
            Wav.fixHeader(url)
            store.update(rec.id) { $0.status = .transcribing }
            regenerate(rec.id, note: "Nach Abbruch wiederhergestellt")
        }
    }

    // MARK: Zustand

    private func showActivity() {
        setup.speaking = live != nil; setup.working = !pending.isEmpty
        if let live {
            notch.setActivity(.init(tone: live.lost ? .bad : live.live ? .live : .neutral, lead: live.lost ? .symbol("mic.slash.fill") : .bars, since: live.since, badge: live.locked ? "lock.fill" : nil))
        } else if !pending.isEmpty || !status.regenerating.isEmpty {
            notch.setActivity(.init(tone: .neutral, lead: .spinner, label: status.runsLocal ? "lokal" : "Text"))
        } else if arrived != nil {
            notch.setActivity(.init(tone: .good, lead: .check))
        } else {
            notch.setActivity(nil)
        }
    }

    private func currentHindrances() -> [Hindrance] {
        // `check` meldet auch „WLAN da, OpenRouter nicht erreichbar“ als offline.
        hindrances + (transcriber.online || hindrances.contains(.offline) ? [] : [.offline])
    }

    private func open(_ hurdle: Hurdle) -> (title: String, run: () -> Void)? {
        hurdle.fix.map { fix in (fix.label, { [weak self] in self?.run(fix) }) }
    }

    private func run(_ fix: Hurdle.Fix) {
        if fix == .model { return loadModel() }
        Permissions.run(fix); refresh(deep: fix == .key, force: fix == .key, quiet: true)
        if case .quit = fix { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in MainActor.assumeIsolated { self?.apply(quiet: true) } } }
    }

    /// Kopiertes und Screenshots stehen von Anfang an im Verlauf, bis es jemand abschaltet. Beim ersten Mal sagt Diktat das dazu.
    private var remembersCopies: Bool {
        get { UserDefaults.standard.object(forKey: "kopiertesMerken") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "kopiertesMerken") }
    }

    /// Fn antippen statt halten. Fn zweimal tippen und Halten gehen in beiden Faellen.
    private var tapsFn: Bool { UserDefaults.standard.bool(forKey: "fnAntippen") }

    private func remembered(_ kind: Clip.Kind) {
        Health.count(kind == .image ? .bild : .kopiert)
        guard !UserDefaults.standard.bool(forKey: "kopiertesErklaert"), !setup.isOpen, live == nil else { return }
        UserDefaults.standard.set(true, forKey: "kopiertesErklaert")
        notch.notify(.init(tone: .good, symbol: "doc.on.clipboard", title: "Kopiertes findest du jetzt hier oben", detail: "Auch Screenshots. Es bleibt auf deinem Mac, abschalten kannst du es unter „…“.", sticky: true))
    }

    private func more() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Diktat, Version \(Updater.build)", action: nil, keyEquivalent: "")
        for (title, action) in [("Zugang ändern …", #selector(changeAccess)), ("Problem melden …", #selector(reportProblem))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        let copies = menu.insertItem(withTitle: "Kopiertes und Screenshots merken", action: #selector(toggleCopies), keyEquivalent: "", at: 2)
        copies.target = self; copies.state = remembersCopies ? .on : .off
        let taps = menu.insertItem(withTitle: "Fn antippen statt halten", action: #selector(toggleTaps), keyEquivalent: "", at: 2)
        taps.target = self; taps.state = tapsFn ? .on : .off
        if Autostart.possible {
            let start = menu.insertItem(withTitle: "Mit dem Mac starten", action: #selector(toggleStart), keyEquivalent: "", at: 3)
            start.target = self; start.state = Autostart.wanted && !unattended ? .on : .off
        }
        if Updater.enabled {
            menu.insertItem(withTitle: updater.ready.map { "Jetzt aktualisieren (Version \($0.version) ist da)" } ?? "Jetzt aktualisieren", action: #selector(updateNow), keyEquivalent: "", at: 1).target = self
        }
        if !Autostart.keptAlive {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Diktat beenden", action: #selector(quit), keyEquivalent: "").target = self
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func updateNow() { updater.check(now: true) }

    @objc private func toggleStart() {
        // In den Systemeinstellungen abgeschaltet: Das kann nur der Nutzer dort zuruecknehmen.
        if unattended, Autostart.wanted { Permissions.run(Self.loginItems); return }
        Autostart.set(!Autostart.wanted) { [weak self] in self.map { $0.live == nil && $0.pending.isEmpty && !$0.notch.isOpen } ?? true }
    }
    private static let loginItems = Hurdle.Fix.page(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)

    @objc private func toggleTaps() {
        let on = !tapsFn
        UserDefaults.standard.set(on, forKey: "fnAntippen"); fn.single = on
        notch.notify(.init(tone: .good, symbol: "keyboard", title: on ? "Einmal tippen startet, noch einmal beendet" : "Halten startet, Loslassen beendet",
                           detail: on ? "Enter beendet auch. Halten geht weiterhin." : "Zweimal tippen nimmt auf, ohne dass du hältst."))
    }

    @objc private func toggleCopies() { remembersCopies.toggle(); remembersCopies ? clips.watch() : clips.stop() }
    @objc private func quit() { exit(0) }
    @objc private func changeAccess() { notch.close(); run(.key) }

    @objc private func reportProblem() {
        notch.close()
        guard let text = Report.ask(hurdles: status.hurdles.map(\.title)) else { return }
        guard Transcriber.invited else {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
            return notch.notify(.init(tone: .good, symbol: "checkmark", title: "Bericht kopiert", detail: "Füg ihn in deine Meldung ein."))
        }
        Task {
            do { notch.notify(.init(tone: .good, symbol: "checkmark", title: "Bericht gesendet", detail: "Nummer \(try await transcriber.report(text))")) }
            catch {
                Log.write("Bericht: \(error.localizedDescription)")
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
                notch.notify(.init(tone: .warn, symbol: "exclamationmark.triangle.fill", title: "Nicht gesendet, dafür kopiert", detail: error.localizedDescription))
            }
        }
    }

    /// Das lokale Modell, geprueft an seiner Pruefsumme. Danach gibt es auch ohne Netz Text.
    private func loadModel(quiet: Bool = false) {
        guard loading == nil else { return }
        loading = "Lädt …"; apply(quiet: true)
        Task {
            do {
                try await Ear.install { [weak self] part in
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.loading = "Lädt, \(Int(part * 100)) %"; self?.apply(quiet: true) } }
                }
                transcriber.ear.warm()
                if !quiet { notch.notify(.init(tone: .good, symbol: "checkmark", title: "Lokales Modell ist da", detail: "Diktat ist jetzt schneller und geht auch ohne Netz.")) }
            } catch {
                Log.write("Modell laden: \(error.localizedDescription)")
                if !quiet { notch.notify(.init(tone: .warn, symbol: "exclamationmark.triangle.fill", title: "Modell nicht geladen", detail: error.localizedDescription)) }
            }
            loading = nil; refresh(deep: true, force: true, quiet: true)
        }
    }

    /// Rechte (billig) und auf Wunsch die Transkriptionswege pruefen. Warnt je Problem einmal, bis es weg ist.
    private func refresh(deep: Bool, force: Bool = false, quiet: Bool = false) {
        apply(quiet: quiet)
        guard deep, force || Date().timeIntervalSince(checkedAt) > 600 else { return }
        checkedAt = Date()
        Task { unattended = await Task.detached { Autostart.refused }.value; hindrances = await transcriber.check(); apply(quiet: quiet) }
    }

    private func apply(quiet: Bool) {
        let now = currentHindrances()
        var all = Permissions.hurdles() + engineHurdles(now)
        if fnMisses > 1 {
            all.append(Hurdle(title: "Fn-Taste nicht verbunden", detail: AccessGuide.viaPicker ? "Gib Diktat in der Liste für alle Apps frei, nicht nur für einzelne." : "Schalte Diktat unter „\(AccessGuide.listName)“ einmal aus und wieder ein.",
                              fix: Permissions.accessPage, blocking: false))
        }
        if remembersCopies, let hurdle = Permissions.shots(clips.denied) { all.append(hurdle) }
        if Setup.done, unattended, Autostart.wanted {
            all.append(Hurdle(title: "Diktat startet nicht von selbst", detail: "Es ist unter „Anmeldeobjekte“ ausgeschaltet. Nach einem Neustart oder Absturz bliebe es weg.",
                              fix: Self.loginItems, blocking: false))
        }
        if rival?.app?.isTerminated == true { rival = nil }
        if let rival {
            let name = rival.app?.localizedName
            all.append(Hurdle(title: "\(name ?? "Eine andere App") \(rival.steals ? "nimmt Diktat die Fn-Taste weg" : "nimmt mit auf")",
                              detail: "Sie hört auch auf Fn. Stell dort eine andere Taste ein\(name == nil ? "" : " oder beende sie").",
                              fix: name.flatMap { name in rival.app.map { .quit($0.processIdentifier, name) } }, blocking: false))
        }
        for old in status.hurdles where !all.contains(where: { $0.title == old.title }) { notch.clearNotice(old.title) }
        if all != status.hurdles { status.hurdles = all }
        let runsLocal = now.contains(.offline) && Transcriber.canTranscribe(now)
        if runsLocal != status.runsLocal { status.runsLocal = runsLocal }
        warned.formIntersection(all.map(\.title))
        guard !quiet, !setup.isOpen, let new = all.first(where: { !warned.contains($0.title) }) else { return }
        warned.formUnion(all.map(\.title))
        notch.notify(.init(tone: new.blocking ? .bad : .warn, symbol: "exclamationmark.triangle.fill", title: new.title, detail: new.detail, sticky: true, action: open(new)))
    }

    private func engineHurdles(_ h: [Hindrance]) -> [Hurdle] {
        let works = Transcriber.canTranscribe(h)
        let fallback = works ? "Bis dahin läuft es lokal." : "Aufnahmen werden gespeichert. Den Text holst du danach mit „Nochmal versuchen“."
        return h.compactMap { hindrance in
            switch hindrance {
            case .offline: return works ? nil : Hurdle(title: "Kein Netz und kein lokales Modell", detail: fallback, fix: nil, blocking: false)
            case .noKey: return Hurdle(title: "Zugang fehlt", detail: fallback, fix: .key, blocking: false)
            case .keyRejected: return Hurdle(title: "Zugang ungültig", detail: fallback, fix: .key, blocking: false)
            case .noCredit where Transcriber.invited: return Hurdle(title: "Monatslimit erreicht", detail: fallback, fix: nil, blocking: false)
            case .noCredit: return Hurdle(title: "OpenRouter-Guthaben leer", detail: fallback, fix: URL(string: "https://openrouter.ai/settings/credits").map(Hurdle.Fix.page), blocking: false)
            case .noLocal: return Hurdle(title: "Lokales Modell fehlt", detail: loading ?? "Ohne Netz gibt es gerade keinen Text.", fix: loading == nil ? .model : nil, blocking: false)
            }
        }
    }
}
