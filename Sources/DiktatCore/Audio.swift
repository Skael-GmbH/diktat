import AVFoundation

/// Alles laeuft mit 16 kHz, mono, 16 Bit.
public enum Wav {
    public static let rate = 16_000
    public static let bytesPerSecond = rate * 2

    public static func header(_ bytes: Int) -> Data {
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(clamping: v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(rate); u32(bytesPerSecond); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        return d
    }

    public static func seconds(_ url: URL) -> Double {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return Double(max(0, size - 44)) / Double(bytesPerSecond)
    }

    /// Rohes PCM eines Abschnitts. Verlaesst sich auf die Dateigroesse, nicht auf den Kopf: gilt auch nach Absturz.
    public static func pcm(_ url: URL, from: Double, to: Double) throws -> Data {
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }
        let a = Int(from * Double(rate)) * 2, b = Int(to * Double(rate)) * 2
        try h.seek(toOffset: UInt64(44 + a))
        return try h.read(upToCount: max(0, b - a)) ?? Data()
    }

    public static func fixHeader(_ url: URL) {
        guard let h = try? FileHandle(forUpdating: url) else { return }
        defer { try? h.close() }
        guard let size = try? h.seekToEnd(), size >= 44 else { return }
        try? h.seek(toOffset: 0); try? h.write(contentsOf: header(Int(size) - 44))
    }
}

/// Schneidet laufendes Audio an Sprechpausen, wie das Live-Diktat in Skael OS.
public struct Segmenter {
    // Gemessen an echten Diktaten in lauter Umgebung: so weicht der Text in 0 bis 3 Woertern vom Text am Stueck ab.
    // Bei 8 bis 20 s doppelt so viele, und das letzte Stueck ist trotzdem kaum schneller da (0,8 statt 1 bis 2 s).
    var minSeconds = 15.0        // fruehestens hier wird geschnitten
    var maxSeconds = 40.0        // ohne Pause: Schnitt an der leisesten Stelle der letzten 10 s
    static let pause = 0.4
    static let frame = Wav.rate / 50   // 20 ms

    private var rest: [Int16] = []
    private var history: [Float] = []    // Pegel der letzten 10 s, fuer den Grundpegel
    private var levels: [Float] = []     // Pegel je Frame im laufenden Abschnitt
    private var voicedFrames = 0
    private var quiet = 0
    private var threshold: Float = -45   // darueber zaehlt es als Sprache
    private var hush: Float = -45        // darunter zaehlt es als Pause
    private var startFrame = 0
    private var frames = 0
    private var low: Float = -50, high: Float = -25    // Rauschen und laute Stimme der letzten 10 s
    private(set) var level: Float = 0    // 0...1 zwischen beiden: so schlagen die Balken auch in lauter Umgebung nur bei Sprache aus

    public init(minSeconds: Double = 15, maxSeconds: Double = 40) { self.minSeconds = minSeconds; self.maxSeconds = maxSeconds }

    static func seconds(_ frames: Int) -> Double { Double(frames) / 50 }

    public mutating func feed(_ samples: [Int16]) -> [Segment] {
        rest += samples
        var out: [Segment] = []
        var i = 0
        while i + Self.frame <= rest.count {
            var sum: Float = 0
            for s in rest[i..<(i + Self.frame)] { let v = Float(s) / 32768; sum += v * v }
            i += Self.frame
            if let seg = push(10 * log10(max(sum / Float(Self.frame), 1e-9))) { out.append(seg) }
        }
        rest.removeFirst(i)
        return out
    }

    private mutating func push(_ db: Float) -> Segment? {
        level = min(1, max(0, (db - low - 2) / max(high - low, 14)))
        frames += 1
        history.append(db); if history.count > 500 { history.removeFirst(100) }
        if frames % 25 == 0 {
            // Grundrauschen + 10 dB, in Grenzen: leise Stimmen zaehlen lieber mit, als verloren zu gehen. Unten weit offen, denn an einem
            // leise eingestellten Mikrofon liegt die Stimme unter -55 dB, und gaelte sie als Pause, ginge der Schnitt mitten ins Wort.
            let sorted = history.sorted(), floor = sorted[history.count / 10], peak = sorted[history.count * 95 / 100]
            threshold = min(max(floor + 10, -75), -38)
            // Laute Umgebung (gemessen: Rauschen -25 dB, Stimme -13): Pause ist dann knapp ueber dem Rauschen, sonst gaebe es nie eine.
            // Die Sprechzeit bleibt grosszuegig: zu wenig davon, und richtiger Text gilt als erfunden.
            hush = peak - floor < 7 ? threshold : max(threshold, floor + (peak - floor) * 0.25)
            low = max(floor, -58); high = max(peak, low)
        }
        levels.append(db)
        if db > threshold { voicedFrames += 1 }
        quiet = db > hush ? 0 : quiet + 1
        let length = Self.seconds(levels.count)
        if length >= minSeconds, Self.seconds(quiet) >= Self.pause { return cut(levels.count - quiet / 2) }
        if length >= maxSeconds {
            var best = levels.count, lowest = Float.infinity
            for a in max(0, levels.count - 500)..<(levels.count - 10) {
                let sum: Float = levels[a..<(a + 10)].reduce(0, +)
                if sum < lowest { lowest = sum; best = a + 5 }
            }
            return cut(best)
        }
        return nil
    }

    private mutating func cut(_ at: Int) -> Segment {
        let tail = Array(levels[at...])
        let tailVoiced = tail.filter { $0 > threshold }.count
        let seg = Segment(start: Self.seconds(startFrame), end: Self.seconds(startFrame + at),
                          voiced: Self.seconds(max(0, voicedFrames - tailVoiced)))
        startFrame += at; levels = tail; voicedFrames = tailVoiced; quiet = min(quiet, tail.count)
        return seg
    }

    public mutating func finish(total: Double) -> Segment? {
        guard total - Self.seconds(startFrame) > 0.05 else { return nil }
        let seg = Segment(start: Self.seconds(startFrame), end: total, voiced: Self.seconds(voicedFrames))
        startFrame = frames; levels = []; voicedFrames = 0; quiet = 0
        return seg
    }

    /// Fertige Datei in Abschnitte teilen (Neu erzeugen, Wiederherstellen).
    public static func split(_ url: URL, minSeconds: Double) throws -> [Segment] {
        let total = Wav.seconds(url)
        var seg = Segmenter(minSeconds: minSeconds, maxSeconds: 60), out: [Segment] = [], at = 0.0
        while at < total {
            let end = min(total, at + 30)
            out += seg.feed(try Wav.pcm(url, from: at, to: end).int16)
            at = end
        }
        if let last = seg.finish(total: total) { out.append(last) }
        return out
    }
}

extension Data {
    var int16: [Int16] {
        var out = [Int16](repeating: 0, count: count / 2)
        _ = out.withUnsafeMutableBytes { copyBytes(to: $0, count: $0.count) }
        return out
    }
}

/// Eine Aufnahme: Mikrofon -> Datei, laufend. Was gesprochen ist, liegt sofort auf der Platte.
public final class Recorder: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    public enum Trouble: Equatable { case reconnecting, reconnected, noMic(String), disk(String), mute }

    public var onSegment: ((Segment) -> Void)?
    public var onLevel: ((Float) -> Void)?
    public var onLive: (() -> Void)?
    public var onTrouble: ((Trouble) -> Void)?

    private let url: URL
    private let queue = DispatchQueue(label: "aufnahme", qos: .userInteractive)
    private var session: AVCaptureSession?
    private var file: FileHandle?
    private var bytes = 0
    private var segmenter = Segmenter()
    private var lastBuffer = Date()
    private var watchdog: DispatchSourceTimer?
    private var live = false, stopped = false, broken = false, reported = false
    private var backlog = Data()          // noch nicht geschrieben, weil die Platte voll war
    private var full = false, muted = false, heard = false
    private var silent = 0                // Bytes reiner Nullpegel am Stueck
    private var device: String?

    public init(url: URL) { self.url = url }

    public func start() throws {
        try Wav.header(0).write(to: url)
        file = try FileHandle(forUpdating: url)
        _ = try file?.seekToEnd()
        queue.async { self.connect() }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.5, repeating: 0.5)
        t.setEventHandler { [weak self] in self?.check() }
        t.resume()
        watchdog = t
    }

    /// Eingebautes Mikrofon zuerst: es haengt nicht an AirPods, und deren Klang bleibt gut.
    /// Zugeklapptes MacBook meldet es als "suspended", dann gilt das Standardgeraet.
    public static func microphone() -> AVCaptureDevice? {
        let built = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
            .devices.first { $0.transportType == Int32(bitPattern: kAudioDeviceTransportTypeBuiltIn) && !$0.isSuspended }
        return built ?? AVCaptureDevice.default(for: .audio)
    }

    private func connect() {
        guard !stopped else { return }
        session?.stopRunning(); session = nil
        lastBuffer = Date()
        guard let mic = Self.microphone() else { return fail("Kein Mikrofon gefunden") }
        do {
            let s = AVCaptureSession(), input = try AVCaptureDeviceInput(device: mic), out = AVCaptureAudioDataOutput()
            out.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Wav.rate, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ]
            out.setSampleBufferDelegate(self, queue: queue)
            guard s.canAddInput(input), s.canAddOutput(out) else { return fail("Mikrofon ist blockiert") }
            s.addInput(input); s.addOutput(out)
            let asked = Date()
            s.startRunning()    // blockiert, bis es laeuft oder scheitert; einen Fehler wirft es nicht
            guard s.isRunning else { return fail("Es startet nicht. Ich versuche es weiter.") }
            session = s
            device = mic.uniqueID
            lastBuffer = Date() + 2.5    // bis zum ersten Ton 4 s Geduld (Bluetooth), danach gelten 1,5 s
            Log.write(String(format: "Mikrofon %@ an nach %.2f s", mic.localizedName, -asked.timeIntervalSinceNow))
        } catch { fail(error.localizedDescription) }
    }

    private func fail(_ why: String) {
        broken = true
        if !reported { reported = true; Log.write("Mikrofon: \(why)"); onTrouble?(.noMic(why)) }
    }

    /// Geraetewechsel, Ruhezustand, andere App greift zu: neu verbinden, gleiche Datei weiterschreiben.
    private func check() {
        guard !stopped else { return }
        if Date().timeIntervalSince(lastBuffer) > 1.5 {
            if !broken {
                if live { broken = true; onTrouble?(.reconnecting) } else { fail("Es kommt kein Ton an. Ich versuche es weiter.") }
            }
            Log.write("Mikrofon liefert nichts, verbinde neu")
            connect()
        }
    }

    public func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !stopped, let block = CMSampleBufferGetDataBuffer(buffer) else { return }
        var data = Data(count: CMBlockBufferGetDataLength(block))
        let status = data.withUnsafeMutableBytes {
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
        }
        guard status == kCMBlockBufferNoErr, !data.isEmpty else { return }
        lastBuffer = Date()
        if broken { broken = false; reported = false; onTrouble?(.reconnected) }
        if !live { live = true; onLive?() }
        append(data)
    }

    private func append(_ new: Data) {
        // Geht das Schreiben nicht, bleibt der Ton im Speicher (2 MB je Minute) und wird nachgeholt, sobald Platz ist.
        backlog += new
        do { try file?.write(contentsOf: backlog) } catch {
            try? file?.truncate(atOffset: UInt64(44 + bytes))
            if !full { full = true; Log.write("Schreiben: \(error.localizedDescription)"); onTrouble?(.disk(error.localizedDescription)) }
            return
        }
        let data = backlog
        backlog = Data()
        bytes += data.count
        let samples = data.int16
        listen(samples, bytes: data.count)
        let done = segmenter.feed(samples)
        onLevel?(segmenter.level)
        for seg in done { sync(); onSegment?(seg) }
    }

    /// Nur Nullen heisst: Mikrofon stumm oder in Hardware getrennt (Deckel zu). Echte Stille rauscht immer ein wenig.
    private func listen(_ samples: [Int16], bytes: Int) {
        if samples.contains(where: { abs(Int($0)) >= 4 }) { silent = 0; heard = true; return }
        silent += bytes
        // Mitten im Diktat mehr Geduld: Headsets mit Rauschsperre liefern in Denkpausen auch Nullen.
        guard !muted, silent >= (heard ? 5 : 2) * Wav.bytesPerSecond else { return }
        muted = true
        onTrouble?(.mute)
        if session != nil, let better = Self.microphone()?.uniqueID, better != device { queue.async { self.connect() } }
    }

    private func sync() {
        guard let file else { return }
        try? file.seek(toOffset: 0); try? file.write(contentsOf: Wav.header(bytes)); _ = try? file.seekToEnd()
        try? file.synchronize()
    }

    /// `done` kommt nach dem letzten Abschnitt, mit der Gesamtdauer.
    public func stop(_ done: @escaping (Double) -> Void) {
        queue.async {
            guard !self.stopped else { return }
            self.stopped = true
            self.watchdog?.cancel()
            self.session?.stopRunning(); self.session = nil
            if !self.backlog.isEmpty { self.append(Data()) }
            self.sync()
            let total = Double(self.bytes) / Double(Wav.bytesPerSecond)
            if let last = self.segmenter.finish(total: total) { self.onSegment?(last) }
            try? self.file?.close(); self.file = nil
            done(total)
        }
    }

    /// Test: Datei statt Mikrofon einspielen, `speed`-fach schnell.
    public func simulate(_ pcm: Data, speed: Double) throws {
        try Wav.header(0).write(to: url)
        file = try FileHandle(forUpdating: url); _ = try file?.seekToEnd()
        let step = Wav.bytesPerSecond / 10
        for at in stride(from: 0, to: pcm.count, by: step) {
            let part = pcm.subdata(in: at..<min(pcm.count, at + step))
            queue.sync { self.append(part) }
            Thread.sleep(forTimeInterval: 0.1 / speed)
        }
    }
}
