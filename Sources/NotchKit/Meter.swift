import AppKit
import SwiftUI

/// Pegelbalken als nackte Ebenen: Sie bewegen sich nur, wenn ein neuer Pegel kommt, und SwiftUI rechnet nicht mit.
/// Die Mitte zeigt den Pegel jetzt, nach aussen laeuft er mit etwas Verzoegerung weiter.
final class LevelBars: NSView {
    private let bars = (0..<5).map { _ in CALayer() }
    private var past = [CGFloat](repeating: 0, count: 5)
    private var last = 0.0
    static let bar: CGFloat = 3, step: CGFloat = 5

    init(_ color: NSColor) {
        super.init(frame: .zero)
        wantsLayer = true
        for b in bars { b.backgroundColor = color.cgColor; b.cornerRadius = Self.bar / 2; layer?.addSublayer(b) }
    }
    required init?(coder: NSCoder) { nil }

    var color: NSColor = .white { didSet { if color != oldValue { bars.forEach { $0.backgroundColor = color.cgColor } } } }

    func push(_ level: Float) {
        let now = CACurrentMediaTime()
        guard now - last > 0.03 else { return }          // 30 Bilder je Sekunde reichen
        last = now
        let v = CGFloat(min(max(level, 0), 1))
        past.removeLast()
        past.insert(max(v, past[0] * 0.65), at: 0)       // schnell hoch, weich runter
        layout()
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, b) in bars.enumerated() {
            let away = abs(i - 2)
            let h = Self.bar + (bounds.height - Self.bar) * past[away * 2] * [1, 0.78, 0.5][away]
            b.frame = CGRect(x: bounds.midX + CGFloat(i - 2) * Self.step - Self.bar / 2, y: bounds.midY - h / 2, width: Self.bar, height: h)
        }
        CATransaction.commit()
    }
}

struct Bars: NSViewRepresentable {
    let model: NotchModel
    let color: NSColor
    func makeNSView(context: Context) -> LevelBars { let v = LevelBars(color); model.bars = v; return v }
    func updateNSView(_ v: LevelBars, context: Context) { v.color = color }
}

/// Dreht sich im Fensterserver, nicht in der App: kostet hier nichts.
public struct NotchSpinner: NSViewRepresentable {
    let tone: NotchTone
    public init(tone: NotchTone) { self.tone = tone }
    public func makeNSView(context: Context) -> NSView { Arc(tone.nsColor) }
    public func updateNSView(_ view: NSView, context: Context) { (view as? Arc)?.arc.strokeColor = tone.nsColor.cgColor }

    final class Arc: NSView {
        let arc = CAShapeLayer()
        init(_ color: NSColor) {
            super.init(frame: .zero)
            wantsLayer = true
            arc.fillColor = nil; arc.strokeColor = color.cgColor; arc.lineWidth = 2; arc.lineCap = .round
            layer?.addSublayer(arc)
        }
        required init?(coder: NSCoder) { nil }
        override func layout() {
            super.layout()
            arc.frame = bounds
            let r = min(bounds.width, bounds.height) / 2 - 1
            let p = CGMutablePath()
            p.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: r, startAngle: 0, endAngle: 1.5 * .pi, clockwise: false)
            arc.path = p
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0; spin.toValue = -2 * Double.pi; spin.duration = 0.9; spin.repeatCount = .infinity
            spin.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 40)
            arc.add(spin, forKey: "spin")
        }
    }
}
