import Foundation
import FoundationModels
// apple <Regeln.txt> < texte.jsonl: laesst Apples Modell auf dem Mac jeden Text ({"t": …}) ueberarbeiten, je Zeile {"t","n","s"}. Nichts verlaesst den Rechner.
let m = SystemLanguageModel(guardrails: .permissiveContentTransformations)
FileHandle.standardError.write(Data("bereit: \(m.availability), Deutsch: \(m.supportsLocale(Locale(identifier: "de_DE")))\n".utf8))
guard case .available = m.availability, let regeln = try? String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8) else { exit(1) }
while let zeile = readLine() {
    guard let j = try? JSONSerialization.jsonObject(with: Data(zeile.utf8)) as? [String: Any], let t = j["t"] as? String else { continue }
    let s = LanguageModelSession(model: m, instructions: regeln), a = Date()
    var n = ""
    do { n = try await s.respond(to: t, options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 40 + t.count / 2)).content } catch { n = "FEHLER \(error)" }
    let r = try JSONSerialization.data(withJSONObject: ["t": t, "n": n, "s": -a.timeIntervalSinceNow])
    print(String(decoding: r, as: UTF8.self)); fflush(stdout)
}
