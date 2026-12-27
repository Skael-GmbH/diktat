import AVFoundation
import SoundAnalysis

/// Hoert, ob ueberhaupt jemand spricht. Laeuft mit der Geraeusch-Erkennung von macOS auf dem Mac und kostet nichts.
/// Lautstaerke reicht dafuer nicht: in lauter Umgebung zaehlt sonst das Rauschen als Sprache.
enum Voice {
    /// Darunter gilt es als Geraeusch. Gemessen: Rauschen und Brummen bis 0,04, die eigene Stimme in 15-Sekunden-Stuecken ab 0,88.
    /// Ein leises Wort in viel Laerm kommt aber auch einmal so tief: darum entscheidet das nie allein (siehe `Transcriber`).
    static let least = 0.05

    /// Leiser als -60 dB und nichts ragt heraus: nur noch das Eigenrauschen des Mikrofons.
    /// Das Herausragen zaehlt extra, weil ein leise eingestelltes Mikrofon auch Sprache unter -60 dB liefert.
    static func isStill(_ pcm: Data) -> Bool {
        let s = pcm.int16, frame = Wav.rate / 20
        let levels = stride(from: 0, to: s.count, by: frame).map { at -> Float in
            var sum: Float = 0
            for x in s[at..<min(at + frame, s.count)] { let v = Float(x) / 32768; sum += v * v }
            return 10 * log10(max(sum / Float(frame), 1e-9))
        }.sorted()
        guard let loudest = levels.last else { return true }
        return loudest < -60 && loudest - levels[levels.count / 2] < 8
    }

    private static let human = ["speech", "whispering", "shout", "yell", "screaming", "children_shouting", "chatter", "babble",
                                "laughter", "singing", "sigh", "crying_sobbing"]    // ohne "humming": das ist auch Netzbrummen

    private final class Ear: NSObject, SNResultsObserving {
        var best: Double?
        var failed = false
        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let result = result as? SNClassificationResult else { return }
            let now = Voice.human.compactMap { result.classification(forIdentifier: $0)?.confidence }.max() ?? 1
            best = max(best ?? 0, now)
        }
        func request(_ request: SNRequest, didFailWithError error: Error) { failed = true }
    }

    /// Wie sicher eine Stimme dabei ist, 0 bis 1. Hoert auf, sobald `least` erreicht ist: bei normaler Sprache nach der ersten Sekunde.
    /// nil = Fehler. Das heisst nie "niemand spricht".
    static func heard(_ spoken: Data) -> Double? {
        // Beurteilt werden nur ganze Sekunden: mit Stille auffuellen, sonst bliebe ein Wort am Ende oder in kurzer Aufnahme ungehoert.
        let pcm = spoken + Data(count: Wav.bytesPerSecond)
        guard let request = try? SNClassifySoundRequest(classifierIdentifier: .version1), let all = Wav.buffer(pcm) else { return nil }
        request.windowDuration = CMTime(seconds: 1, preferredTimescale: CMTimeScale(Wav.rate))
        request.overlapFactor = 0.5
        let analyzer = SNAudioStreamAnalyzer(format: all.format), ear = Ear()
        guard (try? analyzer.add(request, withObserver: ear)) != nil else { return nil }
        let step = Wav.bytesPerSecond
        for at in stride(from: 0, to: pcm.count, by: step) {
            guard let part = Wav.buffer(pcm.dropFirst(at).prefix(step)) else { return nil }
            analyzer.analyze(part, atAudioFramePosition: AVAudioFramePosition(at / 2))
            if ear.failed { return nil }
            if let best = ear.best, best >= least { return best }
        }
        analyzer.completeAnalysis()
        return ear.failed ? nil : ear.best
    }
}

extension Wav {
    static func buffer(_ pcm: Data) -> AVAudioPCMBuffer? {
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(rate), channels: 1, interleaved: true)!
        let frames = pcm.count / 2
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        _ = pcm.copyBytes(to: UnsafeMutableBufferPointer(start: buffer.int16ChannelData![0], count: frames))
        return buffer
    }
}
