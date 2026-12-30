// parakeet <Ordner mit Aufnahmen> [Modellordner]: schreibt je Abschnitt, was das Modell auf dem Mac versteht und wie lange es braucht.
// Nur zum Messen. Die Texte bleiben auf dem Rechner.
import FluidAudio
import Foundation

struct Rec: Decodable { struct Seg: Decodable { var start: Double; var end: Double; var text: String?; var engine: String?; var voiced: Double? }; var segments: [Seg] }
let root = URL(fileURLWithPath: CommandLine.arguments[1]), t0 = Date()
let models = try await AsrModels.downloadAndLoad(to: CommandLine.arguments.count > 2 ? URL(fileURLWithPath: CommandLine.arguments[2]) : nil)
let asr = AsrManager(models: models)
FileHandle.standardError.write(Data(String(format: "Modell bereit nach %.1f s\n", -t0.timeIntervalSinceNow).utf8))
for dir in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }) {
    guard let meta = try? Data(contentsOf: dir.appendingPathComponent("meta.json")), let rec = try? JSONDecoder().decode(Rec.self, from: meta),
          let wav = try? Data(contentsOf: dir.appendingPathComponent("audio.wav")), let mark = wav.range(of: Data("data".utf8)) else { continue }
    let raw = wav[(mark.upperBound + 4)...], all = stride(from: raw.startIndex, to: raw.endIndex - 1, by: 2).map { Float(Int16(bitPattern: UInt16(raw[$0]) | UInt16(raw[$0 + 1]) << 8)) / 32768 }
    for (i, seg) in rec.segments.enumerated() {
        let part = Array(all[min(all.count, Int(seg.start * 16000))..<min(all.count, Int(seg.end * 16000))])
        var state = try TdtDecoderState(decoderLayers: await asr.decoderLayerCount)
        let began = Date(), pad = max(0, 16000 - part.count)    // unter einer Sekunde nimmt es nichts an
        let text = (try? await asr.transcribe(part + [Float](repeating: 0, count: pad), decoderState: &state, language: .german).text) ?? "FEHLER"
        let row: [String: Any] = ["id": dir.lastPathComponent, "i": i, "s": seg.end - seg.start, "ms": -began.timeIntervalSinceNow * 1000, "hier": text, "wolke": seg.text ?? "", "engine": seg.engine ?? "", "stimme": seg.voiced ?? 0]
        print(String(decoding: try JSONSerialization.data(withJSONObject: row, options: .withoutEscapingSlashes), as: UTF8.self))
    }
}
