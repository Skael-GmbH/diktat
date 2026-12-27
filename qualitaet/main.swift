import Foundation
// Jede Datei durch den echten Weg der App: Schnitt wie bei der Aufnahme, Loesch-Regel, Transkription. Ergebnis als JSON.
let dir = URL(fileURLWithPath: CommandLine.arguments[1]), pick = CommandLine.arguments[3...]
let files = try! FileManager.default.contentsOfDirectory(atPath: dir.path).filter { f in f.hasSuffix(".wav") && pick.contains { f.hasPrefix($0) } }.sorted()
let t = Transcriber(), done = DispatchSemaphore(value: 0)
Task {
    var all: [String: [String: Any]] = [:]
    await withTaskGroup(of: (String, [String: Any]).self) { g in
        var running = 0
        for f in files {
            if running >= 10, let r = await g.next() { all[r.0] = r.1; running -= 1 }
            running += 1
            g.addTask {
                let u = dir.appendingPathComponent(f), total = Wav.seconds(u), s = try! Wav.pcm(u, from: 0, to: total).int16
                var seg = Segmenter(), segs: [Segment] = []
                for k in stride(from: 0, to: s.count, by: 1600) { segs += seg.feed(Array(s[k..<min(s.count, k + 1600)])) }
                if let last = seg.finish(total: total) { segs.append(last) }
                var out: [String: Any] = ["s": total, "cuts": segs.dropLast().map { $0.end }, "voiced": segs.map { $0.voiced }]
                if dropped(u, total, segs) { out["text"] = ""; out["geloescht"] = true; return (f, out) }
                var texts: [String] = [], engines: [String] = [], skipped = 0
                for x in segs {
                    let pcm = try! Wav.pcm(u, from: x.start, to: x.end); if skips(pcm, x.voiced) { skipped += 1 }
                    do { let r = try await t.transcribe(pcm, voiced: x.voiced); texts.append(r.text); engines.append(r.engine.rawValue) } catch { out["fehler"] = error.localizedDescription }
                }
                out["text"] = texts.joined(separator: " "); out["engine"] = engines; out["uebersprungen"] = skipped
                return (f, out)
            }
        }
        for await r in g { all[r.0] = r.1 }
    }
    try! JSONSerialization.data(withJSONObject: all, options: [.sortedKeys]).write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    print("fertig", files.count); done.signal()
}
done.wait()
