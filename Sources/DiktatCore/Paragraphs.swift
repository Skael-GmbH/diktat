import Foundation

/// Absaetze fuer lange Diktate. Ohne Sprachmodell: kostet keine Zeit und aendert nie ein Wort, nur ein Leerzeichen wird zum Umbruch.
public enum Paragraphs {
    /// So faengt beim Sprechen meist ein neuer Gedanke an.
    private static let opening = #"^(?i:und (dann|jetzt|auch|wenn|wir|ich|die|das|der)|außerdem|ansonsten|dann|jetzt|also|okay|ok|genau|aber|noch|was|wie|kannst|können|könnt|ich möchte|ich will|bitte|als nächstes)(?![\p{L}\p{N}])"#

    public static func split(_ text: String) -> String {
        func words(_ s: String) -> Int { s.split(whereSeparator: \.isWhitespace).count }
        var left = words(text)
        guard left >= 60, !text.contains("\n") else { return text }
        // Saetze: nach dem Satzzeichen geht es gross weiter. "z. B. morgen" und "3. januar" trennen nicht.
        let marked = text.replacingOccurrences(of: #"(?<=[\p{L}\p{N})“"]{2}[.!?…]) +(?=\p{Lu})"#, with: "\n", options: .regularExpression)
        var out = "", size = 0
        for sentence in marked.split(separator: "\n") {
            let n = words(String(sentence))
            if size > 0 {
                let fresh = left >= 15 && (size >= 60 || size >= 35 && sentence.range(of: opening, options: .regularExpression) != nil)
                out += fresh ? "\n\n" : " "
                if fresh { size = 0 }
            }
            out += sentence; size += n; left -= n
        }
        return out
    }
}
