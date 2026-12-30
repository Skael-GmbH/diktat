// parakeet <Ordner mit Aufnahmen> <Modellordner> <Namen, je Zeile einer>: schreibt je Abschnitt, was das Modell auf dem Mac versteht und wie lange es braucht.
// Nur zum Messen. Die Texte bleiben auf dem Rechner.
import FluidAudio
import Foundation

struct Rec: Decodable { struct Seg: Decodable { var start: Double; var end: Double; var text: String?; var engine: String?; var voiced: Double? }; var segments: [Seg] }
let root = URL(fileURLWithPath: CommandLine.arguments[1]), t0 = Date()
let models = try await AsrModels.downloadAndLoad(to: URL(fileURLWithPath: CommandLine.arguments[2]))
let names = try String(contentsOfFile: CommandLine.arguments[3], encoding: .utf8).split(separator: "\n").map(String.init)
let asr = AsrManager(models: models), knowing = AsrManager(models: models)
await knowing.setCustomVocabulary(names.map { CustomVocabularyTerm(text: $0) })
FileHandle.standardError.write(Data(String(format: "Modell bereit nach %.1f s\n", -t0.timeIntervalSinceNow).utf8))
for dir in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }) {
    guard let meta = try? Data(contentsOf: dir.appendingPathComponent("meta.json")), let rec = try? JSONDecoder().decode(Rec.self, from: meta),
          let wav = try? Data(contentsOf: dir.appendingPathComponent("audio.wav")), let mark = wav.range(of: Data("data".utf8)) else { continue }
    let raw = wav[(mark.upperBound + 4)...], all = stride(from: raw.startIndex, to: raw.endIndex - 1, by: 2).map { Float(Int16(bitPattern: UInt16(raw[$0]) | UInt16(raw[$0 + 1]) << 8)) / 32768 }
    for (i, seg) in rec.segments.enumerated() {
        let part = Array(all[min(all.count, Int(seg.start * 16000))..<min(all.count, Int(seg.end * 16000))])
        let pad = [Float](repeating: 0, count: max(0, 16000 - part.count))    // unter einer Sekunde nimmt es nichts an
        func hear(_ asr: AsrManager) async throws -> (String, Double) {
            var state = try TdtDecoderState(decoderLayers: await asr.decoderLayerCount); let began = Date()
            do { return (try await asr.transcribe(part + pad, decoderState: &state, language: .german).text, -began.timeIntervalSinceNow * 1000) } catch { return ("FEHLER \(error)", 0) }
        }
        let (text, ms) = try await hear(asr), (named, msNamed) = try await hear(knowing)
        let row: [String: Any] = ["id": dir.lastPathComponent, "i": i, "s": seg.end - seg.start, "ms": ms, "hier": text, "msNamen": msNamed, "mitNamen": named, "wolke": seg.text ?? "", "engine": seg.engine ?? "", "stimme": seg.voiced ?? 0]
        print(String(decoding: try JSONSerialization.data(withJSONObject: row, options: .withoutEscapingSlashes), as: UTF8.self))
    }
}
