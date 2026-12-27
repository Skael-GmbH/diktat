import Foundation

/// Fn-Gesten als reine Zustandsmaschine (Zeit kommt von aussen, darum testbar).
///
/// Halten = aufnehmen, Loslassen = fertig. Doppel-Tap = Lock. Jedes Ende passiert beim LOSLASSEN und
/// wartet noch `gap` Sekunden: kommt in der Zeit ein neuer Druck, laeuft dieselbe Aufnahme weiter.
struct FnGesture {
    enum State: Equatable {
        case idle
        case held(since: Double, chained: Bool)   // chained: Druck kam direkt nach einem Loslassen
        case released(at: Double)                 // endet nach `gap`, wenn nichts mehr kommt
        case locked(since: Double)
    }
    enum Action: Equatable { case start, stop, lock, unlock }

    static let tap = 0.30   // kuerzer gedrueckt = Tap
    static let gap = 0.35   // so schnell muss der zweite Tap kommen

    private(set) var state: State = .idle

    mutating func down(_ t: Double) -> Action? {
        switch state {
        case .idle: state = .held(since: t, chained: false); return .start
        case .released: state = .held(since: t, chained: true); return nil
        case .locked(let since):
            // Kurz nach dem Lock gehoert der Tap noch zur selben Geste (Halten, dann Doppel-Tap).
            state = .held(since: t, chained: t - since < Self.gap); return .unlock
        case .held: return nil
        }
    }

    mutating func up(_ t: Double) -> Action? {
        guard case .held(let since, let chained) = state else { return nil }
        if chained && t - since < Self.tap { state = .locked(since: t); return .lock }
        state = .released(at: t)
        return nil
    }

    mutating func tick(_ t: Double) -> Action? {
        guard case .released(let at) = state, t - at >= Self.gap - 0.005 else { return nil }
        state = .idle
        return .stop
    }

    /// Enter im Lock: sofort fertig. Sonst nil, dann gehoert Enter der App darunter.
    mutating func enter() -> Action? {
        guard case .locked = state else { return nil }
        state = .idle
        return .stop
    }

    mutating func reset() { state = .idle }
}
