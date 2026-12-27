import Foundation
func skips(_ pcm: Data, _ voiced: Double) -> Bool { Transcriber.nothingSaid(pcm, voiced: voiced) }
// Streng: Einzelwoerter so, als waere nebenbei getippt worden (dann gilt die Loesch-Regel bis 10 s).
func dropped(_ u: URL, _ total: Double, _ segs: [Segment]) -> Bool {
    total < (u.lastPathComponent.hasPrefix("2") ? 10 : 1.2) && segs.reduce(0) { $0 + $1.voiced } < Transcriber.leastVoiced && !Transcriber.hearsVoice(try! Wav.pcm(u, from: 0, to: total))
}
