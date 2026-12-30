import Foundation

/// Eine Antwort, geprueft. Beide Modelle erfinden bei Stille und Rauschen Text und bleiben manchmal haengen.
/// Zweifel heisst nur: die andere Engine auch fragen. Echte kurze Saetze gehen so nicht verloren.
struct Answer {
    let engine: Engine
    let text: String              // ohne Schleife, Prompt-Echo und Untertitel-Floskeln
    let keys: [String]            // Woerter klein, ohne Satzzeichen
    let doubtful: Bool
    private let invented: Bool    // zu viel Text fuer so wenig Sprache: nur glauben, wenn die andere Engine auch Sprache hoert
    private let nothing: Bool     // Floskel, und die Erkennung hoert niemanden
    private let filler: Bool      // whisper sagt auf Stille gern "Vielen Dank."

    /// `heard`: Spricht da laut Erkennung jemand? Dann ist auch Text zu leiser Sprache echt. Wird nur im Zweifel gefragt.
    init(_ raw: String, engine: Engine, voiced: Double, flat: Bool, heard: @autoclosure () -> Bool = true) {
        let given = Self.tidy(raw.split(whereSeparator: \.isWhitespace).joined(separator: " "))
        let clean = Self.withoutSubtitles(Self.withoutEcho(Self.withoutLoop(given)))
        keys = Self.words(clean).map(\.key)
        text = keys.isEmpty ? "" : clean
        self.engine = engine
        invented = !keys.isEmpty && (flat || Double(keys.count) > 5 * voiced + 3) && !(engine == .cloud && heard())
        filler = engine != .cloud && (Self.fillers.contains(keys.joined(separator: " ")) || keys.count == 1 && keys[0].hasPrefix("www"))
        nothing = filler && !heard()
        // Leer ist glaubhaft, wenn auch die Erkennung niemanden hoert: dann muss das lokale Modell nicht anlaufen.
        // Sonst sind 2,5 bis 4 Woerter je Sekunde Sprache normal.
        // Das schnelle Modell hoert in Klicks und Atmen gern "Hallo?" oder "Okay.": Bei so wenig fragt es nach.
        let short = engine == .ear && (1...2).contains(keys.count) && voiced < 1 || (keys.isEmpty ? engine == .local || heard() : voiced >= 2 && Double(keys.count) < voiced * (voiced >= 10 ? 1.2 : 0.7))
        doubtful = clean != given || short || invented || filler
    }

    static func best(cloud: Answer?, local: Answer?) -> Answer? {
        let empty = Answer("", engine: .cloud, voiced: 0, flat: false)
        guard let l = local else { return cloud }
        guard let c = cloud else { return l.nothing ? empty : l }
        if !c.doubtful || c.keys.isEmpty && l.invented { return c }    // hoert die Cloud nichts, zaehlt kein lokaler Text aus reinem Geraeusch
        if l.keys.isEmpty || l.filler { return c.invented ? empty : c }
        if c.invented { return Set(c.keys).intersection(l.keys).count * 2 >= Set(l.keys).count ? c : l }
        return Double(l.keys.count) > 1.2 * Double(c.keys.count) ? l : c   // fast gleich lang: beide haben alles, die Cloud schreibt besser
    }

    /// An Schnittkanten setzt das Modell "…", und den Firmennamen kennt es trotz Hinweis nicht immer.
    static func tidy(_ s: String, names: String = Transcriber.names) -> String {
        let clean = s.replacingOccurrences(of: #"^(…|\.\.\.) ?| ?(…|\.\.\.)$"#, with: "", options: .regularExpression)
        guard names.contains("Skael") else { return clean }    // nur wer die Firma in seinen Woertern hat
        return clean.replacingOccurrences(of: #"\b(Scale|Skale|Skail|Skayl|Skäl|Skel)([ -]?)(OS|GmbH|API)\b"#, with: "Skael$2$3", options: .regularExpression)
    }

    /// Ohne "ähm". Das Modell auf dem Mac laesst es von selbst weg, die Cloud schreibt es mit.
    static func fluent(_ s: String) -> String {
        let um = #"(?i:äh+m*|öh+m*|ehm)(?![\p{L}\p{N}-])"#
        var out = s.replacingOccurrences(of: #", "# + um + #"(?=[,.!?])"#, with: "", options: .regularExpression)    // "ja, ähm, dann" behaelt ein Komma
        out = out.replacingOccurrences(of: #"(?<![\p{L}\p{N}-])"# + um + #"[,.…]* ?"#, with: "", options: .regularExpression)
        guard out != s else { return s }
        out = out.trimmingCharacters(in: .whitespaces)
        guard out.contains(where: \.isLetter) else { return s }    // wer nur "Ähm" sagt, bekommt es
        // Stand es am Satzanfang, beginnt der Satz jetzt beim naechsten Wort.
        for match in s.matches(of: try! Regex(#"(?:^|[.!?] )"# + um + #"[,.…]* (\p{Ll}\p{L}*)"#)) {
            guard let word = match.output[1].substring, let place = out.range(of: #"(^|[.!?] )"# + word + #"(?!\p{L})"#, options: .regularExpression) else { continue }
            let i = out.index(place.upperBound, offsetBy: -word.count); out.replaceSubrange(i...i, with: out[i].uppercased())
        }
        return out
    }
    static let fillers: Set = ["vielen dank", "danke", "tschüss", "amen", "musik", "applaus", "you", "thank you", "bis zum nächsten mal"]

    private static func words(_ s: String) -> [(key: String, range: Range<String.Index>)] {
        s.split(separator: " ").compactMap { w in
            let key = w.lowercased().filter { $0.isLetter || $0.isNumber }
            return key.isEmpty ? nil : (key, w.startIndex..<w.endIndex)
        }
    }

    /// Dieselben 1 bis 6 Woerter mindestens achtmal hintereinander: einmal reicht.
    private static func withoutLoop(_ s: String) -> String {
        let w = words(s)
        for i in w.indices {
            for n in 1...6 where i + 8 * n <= w.count {
                var end = i + n
                while end < w.count, w[end].key == w[end - n].key { end += 1 }
                let repeats = (end - i) / n
                guard repeats >= 8 else { continue }
                var cut = s
                cut.removeSubrange(w[i + n - 1].range.upperBound..<w[i + repeats * n - 1].range.upperBound)
                return withoutLoop(cut)
            }
        }
        return s
    }

    /// Bei Stille liest die Cloud den Prompt vor.
    private static func withoutEcho(_ s: String) -> String {
        let w = words(s), least = min(6, max(4, w.count)), promptKeys = words(Transcriber.prompt).map(\.key)
        for i in w.indices where i + least <= w.count {
            var longest = 0
            for p in promptKeys.indices {
                var n = 0
                while i + n < w.count, p + n < promptKeys.count, w[i + n].key == promptKeys[p + n] { n += 1 }
                longest = max(longest, n)
            }
            guard longest >= least else { continue }
            var cut = s
            cut.removeSubrange(w[i].range.lowerBound..<w[i + longest - 1].range.upperBound)
            return withoutEcho(cut.trimmingCharacters(in: .whitespaces))
        }
        return s
    }

    private static let subtitles = #"^((vielen dank|danke) f(ü|ue)r('?s| das) (zuschauen|zusehen|zuhören)|thank(s| you) for watching|untertitel(ung)?( (im auftrag|der|des|von) .*)?|copyright (wdr|swr|ndr|zdf|ard).*)$"#

    /// Nur wenn der ganze Abschnitt aus Floskeln oder einer Regieanweisung wie "*Musik*" besteht; mitten im Diktat sind es echte Worte.
    private static func withoutSubtitles(_ s: String) -> String {
        if s.range(of: #"^[*\[(♪][^*\])♪]*[*\])♪]$"#, options: .regularExpression) != nil { return "" }
        let sentences = s.lowercased().replacingOccurrences(of: #"[.!?…]+(\s|$)"#, with: "\n", options: .regularExpression)
            .split(separator: "\n").map { $0.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) }.filter { !$0.isEmpty }
        let all = !sentences.isEmpty && sentences.allSatisfy {
            $0.range(of: subtitles, options: .regularExpression) != nil || (sentences.count >= 3 && fillers.contains($0))
        }
        return all ? "" : s
    }

    /// Gleichmaessiges Geraeusch wie Luefter oder Fahrt? Gemessen: Rauschen schwankt 0 bis 6 dB zwischen leisen und lauten
    /// Stellen, Sprache um 20 bis 50, selbst mitten in lautem Rauschen (5 dB Abstand) noch 10.
    static func isFlat(_ pcm: Data) -> Bool {
        let s = pcm.int16, frame = Segmenter.frame
        let levels = stride(from: 0, through: s.count - frame, by: frame).map { at -> Float in
            10 * log10(max(s[at..<(at + frame)].reduce(Float(0)) { $0 + Float($1) * Float($1) } / Float(frame), 0.01))
        }.sorted()
        return !levels.isEmpty && levels[levels.count * 95 / 100] - levels[levels.count / 10] < 7
    }
}
