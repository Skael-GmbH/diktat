// Das schnelle Sprachmodell als eigener Prozess: Cohere Transcribe 2.0 Nano auf der Neural Engine. Diktat startet ihn und redet ueber stdin und
// stdout mit ihm, je Nachricht vier Byte Laenge (klein zuerst) und der Inhalt: hinein PCM mit 16 kHz und 16 Bit, heraus der Text.
// Die erste Nachricht kommt von hier und ist leer: bereit. Laenge 0xFFFFFFFF: daran gescheitert. Geht Diktat weg, endet stdin und damit auch das hier.
import FluidAudio
import Foundation

let folder = Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("modell")
let input = FileHandle.standardInput, output = FileHandle.standardOutput
func read(_ n: Int) -> Data? {
    var data = Data()
    while data.count < n { guard let more = try? input.read(upToCount: n - data.count), !more.isEmpty else { return nil }; data += more }
    return data
}
func answer(_ text: String?) { withUnsafeBytes(of: text.map { UInt32($0.utf8.count) } ?? .max) { output.write(Data($0) + Data((text ?? "").utf8)) } }

let models = try await CoherePipeline.loadModels(encoderDir: folder, decoderDir: folder, vocabDir: folder, model: .transcribe2Nano, wordTimestamps: false)
let pipe = CoherePipeline()
// `.clean` laesst "aehm" und Versprecher weg, die Sprache steht fest: Von selbst kippte es bei gemischtem Deutsch und Englisch.
func hear(_ audio: [Float]) async throws -> String { try await pipe.transcribeLong(audio: audio, models: models, language: .german, transcriptMode: .clean).text }
_ = try await hear([Float](repeating: 0, count: 32000))    // der erste Durchgang ist immer langsam
answer("")
while let head = read(4) {
    guard let pcm = read(Int(head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })) else { break }
    let audio = pcm.withUnsafeBytes { raw in raw.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
    answer(try? await hear(audio))
}
