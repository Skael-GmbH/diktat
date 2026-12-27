import ClipKit
import DiktatCore
import Foundation

/// Ein Eintrag im Verlauf: Diktat oder Kopiertes.
enum Entry: Identifiable {
    case rec(Recording), clip(Clip)
    var id: String { switch self { case .rec(let r): r.id; case .clip(let c): c.id } }
    var at: Date { switch self { case .rec(let r): r.startedAt; case .clip(let c): c.at } }
    var text: String { switch self { case .rec(let r): r.text; case .clip(let c): c.kind == .image ? "Bild " + c.text : c.text } }
}

/// Heute, gestern und die letzten Tage einzeln, davor je Woche, nach fuenf Wochen je Monat.
struct Chapter: Identifiable {
    let id: String, title: String
    var days: [(title: String?, entries: [Entry])]    // in Wochen und Monaten mit Tagesueberschrift
    var count: Int { days.reduce(0) { $0 + $1.entries.count } }

    static func make(_ entries: [Entry], now: Date = Date()) -> [Chapter] {
        var cal = Calendar(identifier: .iso8601); cal.timeZone = .current    // Woche beginnt montags
        let today = cal.startOfDay(for: now)
        var out: [Chapter] = [], day: Date?
        for entry in entries.sorted(by: { $0.at > $1.at }) {
            let start = min(cal.startOfDay(for: entry.at), today)
            if start == day { out[out.count - 1].days[out[out.count - 1].days.count - 1].entries.append(entry); continue }
            day = start
            let ago = cal.dateComponents([.day], from: start, to: today).day ?? 0
            let id: String, title: String
            switch ago {
            case ..<7:
                id = "t\(start.timeIntervalSince1970)"
                title = ago <= 0 ? "Heute" : ago == 1 ? "Gestern" : name.string(from: start)
            case ..<36:
                let monday = cal.dateInterval(of: .weekOfYear, for: start)?.start ?? start
                id = "w\(monday.timeIntervalSince1970)"
                // Die juengste Woche endet, wo die einzelnen Tage anfangen.
                let last = min(cal.date(byAdding: .day, value: 6, to: monday) ?? monday, cal.date(byAdding: .day, value: -7, to: today) ?? today)
                title = last == monday ? date.string(from: monday)
                    : (cal.isDate(monday, equalTo: last, toGranularity: .month) ? dayOnly : date).string(from: monday) + " bis " + date.string(from: last)
            default:
                id = "m" + month.string(from: start); title = month.string(from: start)
            }
            let part = (title: ago < 7 ? nil : full.string(from: start), entries: [entry])
            if out.last?.id == id { out[out.count - 1].days.append(part) } else { out.append(Chapter(id: id, title: title, days: [part])) }
        }
        return out
    }

    private static let name = format("EEEE"), full = format("EEEE, d. MMMM"), date = format("d. MMMM"), dayOnly = format("d."), month = format("MMMM yyyy")
    private static func format(_ f: String) -> DateFormatter {
        let d = DateFormatter(); d.locale = Locale(identifier: "de_DE"); d.dateFormat = f; return d
    }
}
