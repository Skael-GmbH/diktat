// parakeet <parakeet|cohere|canary> <Ordner mit Aufnahmen> <Modellordner> <Namen, je Zeile einer>
// Schreibt je Abschnitt, was das Modell auf dem Mac versteht und wie lange es braucht. Nur zum Messen, die Texte bleiben auf dem Rechner.
import FluidAudio
import Foundation

struct Rec: Decodable { struct Seg: Decodable { var start: Double; var end: Double; var text: String?; var engine: String?; var voiced: Double? }; var segments: [Seg] }
typealias Hear = ([Float]) async throws -> (String, Double)
let args = CommandLine.arguments, root = URL(fileURLWithPath: args[2]), folder = URL(fileURLWithPath: args[3]), t0 = Date()
let names = try String(contentsOfFile: args[4], encoding: .utf8).split(separator: "\n").map(String.init)
var ways: [(String, Hear)] = []
switch args[1] {
case "parakeet":
    let models = try await AsrModels.downloadAndLoad(to: folder)
    for (label, words) in [("frei", []), ("namen", names)] {
        let asr = AsrManager(models: models)
        await asr.setCustomVocabulary(words.map { CustomVocabularyTerm(text: $0) })
        ways.append((label, { part in
            var state = try TdtDecoderState(decoderLayers: await asr.decoderLayerCount)
            let r = try await asr.transcribe(part + [Float](repeating: 0, count: max(0, 16000 - part.count)), decoderState: &state, language: .german)
            return (r.text, Double(r.confidence))
        }))
    }
case "cohere":
    let models = try await CoherePipeline.loadModels(encoderDir: folder, decoderDir: folder, vocabDir: folder, model: .transcribe2Nano, wordTimestamps: false); let pipe = CoherePipeline()
    ways = [("wort", { (try await pipe.transcribeLong(audio: $0, models: models, language: .german, transcriptMode: .verbatim).text, 1) }),
            ("sauber", { (try await pipe.transcribeLong(audio: $0, models: models, language: .german, transcriptMode: .clean).text, 1) }),
            ("auto", { (try await pipe.transcribeLong(audio: $0, models: models, language: nil, transcriptMode: .clean).text, 1) })]
default:
    let asr = try await CanaryManager.load(source: .german, target: .german)
    ways = [("canary", { (try await asr.transcribe(audio: $0), 1) })]
}
FileHandle.standardError.write(Data(String(format: "Modell bereit nach %.1f s\n", -t0.timeIntervalSinceNow).utf8))
for way in ways { _ = try? await way.1([Float](repeating: 0, count: 32000)) }    // der erste Aufruf ist immer langsam
for dir in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }) {
    guard let meta = try? Data(contentsOf: dir.appendingPathComponent("meta.json")), let rec = try? JSONDecoder().decode(Rec.self, from: meta),
          let wav = try? Data(contentsOf: dir.appendingPathComponent("audio.wav")), let mark = wav.range(of: Data("data".utf8)) else { continue }
    let raw = wav[(mark.upperBound + 4)...], all = stride(from: raw.startIndex, to: raw.endIndex - 1, by: 2).map { Float(Int16(bitPattern: UInt16(raw[$0]) | UInt16(raw[$0 + 1]) << 8)) / 32768 }
    for (i, seg) in rec.segments.enumerated() {
        let part = Array(all[min(all.count, Int(seg.start * 16000))..<min(all.count, Int(seg.end * 16000))])
        var row: [String: Any] = ["id": dir.lastPathComponent, "i": i, "s": seg.end - seg.start, "wolke": seg.text ?? "", "engine": seg.engine ?? "", "stimme": seg.voiced ?? 0]
        for (label, hear) in ways {
            let began = Date(); var text = "", sure = 0.0
            do { (text, sure) = try await hear(part) } catch { text = "FEHLER \(error)" }
            row[label] = ["ms": -began.timeIntervalSinceNow * 1000, "t": text, "sicher": sure] as [String: Any]
        }
        print(String(decoding: try JSONSerialization.data(withJSONObject: row, options: .withoutEscapingSlashes), as: UTF8.self))
    }
}
