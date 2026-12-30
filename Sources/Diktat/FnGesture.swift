import Foundation

/// Fn-Gesten als reine Zustandsmaschine (Zeit kommt von aussen, darum testbar).
///
/// Halten = aufnehmen, Loslassen = fertig. Doppel-Tap = Lock. Jedes Ende passiert beim LOSLASSEN und
/// wartet noch `gap` Sekunden: kommt in der Zeit ein neuer Druck, laeuft dieselbe Aufnahme weiter.
///
/// Mit `single` reicht ein Tap zum Sperren, und der naechste beendet sofort beim Druecken. Halten geht weiter wie immer.
struct FnGesture {
    enum State: Equatable {
        case idle
        case held(since: Double, chained: Bool)   // chained: Druck kam direkt nach einem Loslassen
        case released(at: Double, done: Bool)     // endet nach `gap`, wenn nichts mehr kommt. done: ist schon beendet, nur ein Prellen soll nicht neu starten
        case locked(since: Double)
    }
    enum Action: Equatable { case start, stop, lock, unlock }

    static let tap = 0.30   // kuerzer gedrueckt = Tap
    static let gap = 0.35   // so schnell muss der zweite Tap kommen
    static let slowTap = 0.6   // mit `single` steht hinter einem Tap keine zweite Haelfte, er darf gemuetlich sein

    var single = false
    private(set) var state: State = .idle

    mutating func down(_ t: Double) -> Action? {
        switch state {
        case .idle: state = .held(since: t, chained: false); return .start
        case .released(_, true): return nil
        case .released: state = .held(since: t, chained: true); return nil
        case .locked(let since) where single && t - since >= Self.gap: state = .released(at: t, done: true); return .stop
        case .locked(let since):
            // Kurz nach dem Lock gehoert der Tap noch zur selben Geste (Halten, dann Doppel-Tap).
            state = .held(since: t, chained: t - since < Self.gap); return .unlock
        case .held: return nil
        }
    }

    mutating func up(_ t: Double) -> Action? {
        if case .released(_, true) = state { state = .released(at: t, done: true) }
        guard case .held(let since, let chained) = state else { return nil }
        if chained && t - since < Self.tap || single && t - since < Self.slowTap { state = .locked(since: t); return .lock }
        state = .released(at: t, done: false)
        return nil
    }

    mutating func tick(_ t: Double) -> Action? {
        guard case .released(let at, let done) = state, t - at >= Self.gap - 0.005 else { return nil }
        state = .idle
        return done ? nil : .stop
    }

    /// Bei gehaltenem Fn kam eine andere Taste (Fn+Entf, Fn+Pfeil): Das war kein Tap, die Aufnahme soll nicht weiterlaufen.
    mutating func typed() {
        if case .held = state { state = .held(since: -.infinity, chained: false) }
    }

    /// Enter im Lock: sofort fertig. Sonst nil, dann gehoert Enter der App darunter.
    mutating func enter() -> Action? {
        guard case .locked = state else { return nil }
        state = .idle
        return .stop
    }

    mutating func reset() { state = .idle }
}
