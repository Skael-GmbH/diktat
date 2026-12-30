import Foundation
import os

/// Schreibweisen. `woerter.txt` neben den Aufnahmen, je Zeile ein Name ("NXTGO") oder eine Regel ("Next Go = NXTGO").
/// Von Hand oder gelernt: Wer nach dem Einfuegen einen Namen verbessert, muss das nur einmal tun. Gilt sofort, ohne Neustart.
public struct Words: Equatable, Sendable {
    /// Ohne `wrong`: nur ein Name fuer das Modell.
    public struct Rule: Equatable, Sendable {
        public var wrong: String?
        public var right: String
        public init(wrong: String?, right: String) { self.wrong = wrong; self.right = right }
    }
    public var rules: [Rule] = []

    public init(_ text: String) {
        for line in text.split(whereSeparator: \.isNewline) {
            let part = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let right = part.last, !right.isEmpty else { continue }
            rules.append(Rule(wrong: part.count == 2 && !part[0].isEmpty ? part[0] : nil, right: right))
        }
    }

    private static let cache = OSAllocatedUnfairLock(initialState: (stamp: Date.distantPast, words: Words("")))
    public static var current: Words {
        let stamp = (try? FileManager.default.attributesOfItem(atPath: Paths.words.path))?[.modificationDate] as? Date ?? .distantPast
        return cache.withLock { c in
            if c.stamp != stamp { c = (stamp, Words((try? String(contentsOf: Paths.words, encoding: .utf8)) ?? "")) }
            return c.words
        }
    }

    /// Fuer den Hinweis ans Modell. Das Neueste zuletzt, laenger wird die Liste nicht: Je mehr Namen, desto eher hoert es welche, die keiner sagt.
    public var names: [String] {
        var seen = Set<String>()
        return Array(rules.reversed().map(\.right).filter { seen.insert($0).inserted }.prefix(60).reversed())
    }

    public func apply(_ text: String) -> String {
        rules.reduce(text) { text, rule in
            guard let wrong = rule.wrong else { return text }
            // "Next Go", "nextgo" und "Next-Go" sind dasselbe. Nur ganze Woerter.
            let parts = wrong.split { $0 == " " || $0 == "-" }.map { NSRegularExpression.escapedPattern(for: String($0)) }
            return text.replacingOccurrences(of: #"(?<![\p{L}\p{N}])"# + parts.joined(separator: "[ -]?") + #"(?![\p{L}\p{N}])"#,
                                             with: NSRegularExpression.escapedTemplate(for: rule.right), options: [.regularExpression, .caseInsensitive])
        }
    }

    /// Haengt an, was noch fehlt. Zurueck kommt, was neu ist.
    @discardableResult public static func remember(_ new: [Rule], in file: URL = Paths.words) throws -> [Rule] {
        let old = (try? String(contentsOf: file, encoding: .utf8)) ?? "", known = Words(old).rules
        let fresh = new.filter { rule in !known.contains { $0.right == rule.right && ($0.wrong?.lowercased() == rule.wrong?.lowercased() || rule.wrong == nil) } }
        guard !fresh.isEmpty else { return [] }
        let lines = fresh.map { rule in rule.wrong.map { "\($0) = \(rule.right)" } ?? rule.right }
        try ((old.isEmpty || old.hasSuffix("\n") ? old : old + "\n") + lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        return fresh
    }

    public static func forget(_ rules: [Rule], in file: URL = Paths.words) throws {
        let lines = Set(rules.map { rule in rule.wrong.map { "\($0) = \(rule.right)" } ?? rule.right })
        let left = try String(contentsOf: file, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).filter { !lines.contains(String($0)) }
        try left.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    // MARK: Lernen

    private struct Token: Equatable { let core: String; let opens: Bool    // `opens`: Satzanfang, dort ist gross geschrieben kein Zeichen fuer einen Namen
        static func == (a: Token, b: Token) -> Bool { a.core == b.core } }

    private static func tokens(_ s: String) -> [Token] {
        var opens = true
        return s.split(whereSeparator: \.isWhitespace).compactMap { raw in
            let core = raw.trimmingCharacters(in: .punctuationCharacters.union(.symbols))
            defer { if !core.isEmpty { opens = false }; if let c = raw.last, ".!?:".contains(c) { opens = true } }
            return core.isEmpty ? nil : Token(core: core, opens: opens)
        }
    }

    /// Steht der eingefuegte Text noch da, wenigstens zur Haelfte? Sonst ist er abgeschickt oder geloescht.
    public static func holds(_ now: String, _ pasted: String) -> Bool {
        let there = Set(tokens(now).map(\.core)), mine = Set(tokens(pasted).map(\.core))
        return !mine.isEmpty && mine.intersection(there).count * 2 >= mine.count
    }

    /// Was hat jemand am eingefuegten Text verbessert? Nur Namen zaehlen: aehnlicher Klang, und die neue Fassung steht so in keinem Woerterbuch
    /// oder ist ein mehrteiliger Eigenname. Umformuliertes, Tippfehler und Nachgetragenes sind keine Schreibweise.
    /// `known`: Steht das Wort im Woerterbuch?
    public static func learn(pasted: String, now: String, known: (String) -> Bool) -> [Rule] {
        let a = tokens(pasted), b = tokens(now)
        guard a.count >= 1, b.count <= 4000, a != b else { return [] }
        let diff = b.difference(from: a)
        var gone = Set<Int>(), came = Set<Int>()
        for change in diff { switch change { case .remove(let i, _, _): gone.insert(i); case .insert(let i, _, _): came.insert(i) } }
        guard gone.count * 2 <= max(2, a.count) else { return [] }    // das meiste ist weg: anderer Text, keine Korrektur
        var out: [Rule] = [], i = 0, j = 0
        while i < a.count || j < b.count {
            guard gone.contains(i) || came.contains(j) else { i += 1; j += 1; continue }
            let i0 = i, j0 = j
            while gone.contains(i) { i += 1 }
            while came.contains(j) { j += 1 }
            guard (1...3).contains(i - i0), (1...3).contains(j - j0) else { continue }
            // Der Nachbar gehoert zum Namen: "Schmitt" zu "Schmidt" allein waere nichts, "Schmidt Board" schon.
            var (l, r, m, n) = (i0, i, j0, j)
            func big(_ t: Token) -> Bool { t.core.first?.isUppercase == true && !t.opens }
            if big(b[m]) || m > 0, b[m..<n].allSatisfy({ $0.core.first?.isUppercase == true }) {
                if r < a.count, n < b.count, n - m < 3, !gone.contains(r), !came.contains(n), big(b[n]) { r += 1; n += 1 }
                else if l > 0, m > 0, n - m < 3, big(b[m - 1]) { l -= 1; m -= 1 }
            }
            let wrong = a[l..<r].map(\.core), right = b[m..<n].map(\.core)
            guard sounds(wrong.joined(), like: right.joined()), let rule = rule(wrong, right, opens: b[m].opens, known) else { continue }
            if !out.contains(rule) { out.append(rule) }
        }
        return out
    }

    private static func rule(_ wrong: [String], _ right: [String], opens: Bool, _ known: (String) -> Bool) -> Rule? {
        let to = right.joined(separator: " "), from = wrong.joined(separator: " ")
        guard to.count >= 3, to.contains(where: \.isLetter), from != to else { return nil }
        let odd = right.contains { $0.dropFirst().contains(where: \.isUppercase) || $0.contains(where: \.isNumber) || $0.contains(where: \.isUppercase) && !known($0) }
        let named = right.count >= 2 && right.allSatisfy { $0.first?.isUppercase == true } && from.lowercased() != to.lowercased()
        guard odd || named else { return nil }
        // Ein einzelnes gewoehnliches Wort ("Cloud") wird nie blind ersetzt, das meint man meistens auch so. Dann hilft nur der Hinweis ans Modell.
        let common = wrong.count == 1 && known(wrong[0]) && from.lowercased() != to.lowercased()
        return Rule(wrong: common ? nil : from, right: to)
    }

    /// Klingt es aehnlich? Buchstaben ohne Leerzeichen, haeufige Verwechslungen gleichgesetzt, hoechstens zwei von fuenf anders.
    static func sounds(_ a: String, like b: String) -> Bool {
        func plain(_ s: String) -> [Character] {
            var s = s.lowercased().filter { $0.isLetter || $0.isNumber }
            for (x, y) in [("sch", "s"), ("sh", "s"), ("ph", "f"), ("ck", "k"), ("c", "k"), ("ie", "i"), ("ee", "i"), ("y", "i"), ("th", "t"), ("wh", "w"), ("ä", "e"), ("ae", "e")] {
                s = s.replacingOccurrences(of: x, with: y)
            }
            return Array(s)
        }
        let x = plain(a), y = plain(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var before = row[0]; row[0] = i
            for j in 1...y.count { let up = row[j]; row[j] = min(up + 1, row[j - 1] + 1, before + (x[i - 1] == y[j - 1] ? 0 : 1)); before = up }
        }
        return Double(row[y.count]) <= 0.4 * Double(max(x.count, y.count))
    }
}
