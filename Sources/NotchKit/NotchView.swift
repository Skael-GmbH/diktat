import SwiftUI

@MainActor final class NotchModel: ObservableObject {
    @Published var notch = CGSize(width: 185, height: 32)
    @Published var hasNotch = true
    @Published var activity: NotchActivity?
    @Published var notice: NotchNotice?
    @Published var noticeID = 0
    @Published var content: AnyView?
    @Published var open = false
    @Published var flash = 0.0
    @Published var shakes = 0.0
    // Gemessen, nicht geschaetzt: so weiss das Fenster das Ziel, bevor die Feder dort ist.
    @Published var left: CGFloat = 0
    @Published var right: CGFloat = 0
    @Published var noticeSize = CGSize.zero
    @Published var contentHeight: CGFloat = 0

    weak var bars: LevelBars?
    var changed: (() -> Void)?, dismiss: (() -> Void)?

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var spring: Animation { reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.4, dampingFraction: 0.76) }
    static var calm: Animation { reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 1) }
    static let width: CGFloat = 440, maxHeight: CGFloat = 540

    var showsContent: Bool { open && content != nil }
    var expanded: Bool { showsContent || notice != nil }
    var idle: Bool { activity == nil && notice == nil && !showsContent }
    private var empty: CGSize { hasNotch ? notch : CGSize(width: 90, height: 0) }
    /// Hoehe des Streifens neben der Notch. Ohne Notch und ohne Aktivitaet bleibt nur ein Rand.
    var strip: CGFloat { hasNotch || activity != nil ? notch.height : 6 }
    /// Beide Seiten bekommen die Breite der breiteren, damit die Flaeche mittig zur Notch bleibt.
    var wing: CGFloat { max(left, right) }
    var gap: CGFloat { hasNotch ? notch.width : 10 }
    var ear: CGFloat { expanded ? 10 : activity != nil ? 6 : 0 }
    var radius: CGFloat { expanded ? 24 : activity != nil ? 13 : 9 }

    /// Die schwarze Flaeche ohne die Gegenrundungen.
    var size: CGSize {
        var s = empty
        if activity != nil { s = CGSize(width: gap + 2 * wing, height: strip) }
        if notice != nil {
            s.width = max(s.width, noticeSize.width, empty.width + 40)
            s.height = strip + noticeSize.height
        }
        if showsContent {
            s.width = Self.width
            s.height = strip + noticeSize.height + contentHeight
        }
        return s
    }

    func measured<V: Equatable>(_ key: ReferenceWritableKeyPath<NotchModel, V>, _ value: V) {
        guard self[keyPath: key] != value else { return }
        withAnimation(Self.spring) { self[keyPath: key] = value }
        changed?()
    }
}

struct NotchView: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let size = model.size, ear = model.ear
        let shape = NotchShape(ear: ear, radius: min(model.radius, size.height / 2))
        VStack(spacing: 0) {
            Strip(model: model).frame(width: size.width, height: model.strip)
            if let notice = model.notice {
                NoticeView(notice: notice, wide: model.showsContent || notice.action != nil, onRed: model.flash > 0.5) {
                    model.dismiss?()
                    notice.action?.run()
                }
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { model.measured(\.noticeSize, $0) }
                .frame(width: NotchModel.width)
                .id(model.noticeID)
                .transition(.opacity)
            }
            if model.showsContent, let content = model.content {
                content
                    .frame(width: NotchModel.width)
                    .frame(maxHeight: NotchModel.maxHeight - model.strip - model.noticeSize.height)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.measured(\.contentHeight, $0) }
                    .transition(.opacity.combined(with: .offset(y: -10)))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .padding(.horizontal, ear)
        .background { shape.fill(.black); shape.fill(alarm).opacity(model.flash) }
        .clipShape(shape)
        .overlay { shape.stroke(edge, lineWidth: model.notice?.tone == .bad ? 4 : 1.5).clipShape(shape) }   // halb davon liegt innen
        .modifier(Shake(count: model.shakes))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    /// Tiefer als das Fehler-Rot der Symbole: weisse Schrift muss darauf lesbar bleiben.
    private let alarm = Color(.sRGB, red: 0.80, green: 0.08, blue: 0.11)

    private var edge: Color {
        if model.notice?.tone == .bad { return NotchTone.bad.color }
        return .white.opacity(model.expanded ? 0.14 : 0)   // haelt die Flaeche ueber dunklen Fenstern zusammen
    }
}

/// Fertig: Die Scheibe federt auf, der Haken zeichnet sich hinein.
struct NotchCheck: View {
    let color: Color
    @State private var shown = false
    var body: some View {
        ZStack {
            Circle().fill(color).scaleEffect(shown ? 1 : 0.3).opacity(shown ? 1 : 0)
                .animation(NotchModel.reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.62), value: shown)
            Path { p in p.move(to: CGPoint(x: 4.9, y: 8.9)); p.addLine(to: CGPoint(x: 7.5, y: 11.5)); p.addLine(to: CGPoint(x: 12.2, y: 6)) }
                .trim(from: 0, to: shown ? 1 : 0)
                .stroke(.black, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .animation(NotchModel.reduceMotion ? nil : .easeOut(duration: 0.26).delay(0.14), value: shown)
        }
        .onAppear { shown = true }
        .accessibilityElement().accessibilityLabel("Eingefügt")
    }
}

/// Links und rechts neben der Notch.
private struct Strip: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        HStack(spacing: 0) {
            if let a = model.activity {
                HStack(spacing: 6) {
                    switch a.lead {
                    case .bars: Bars(model: model, color: a.tone.nsColor).frame(width: 23, height: 18)
                    case .spinner: NotchSpinner(tone: a.tone).frame(width: 14, height: 14)
                    case .check: NotchCheck(color: a.tone.color).frame(width: 17, height: 17)
                    case .symbol(let name): Image(systemName: name).font(.system(size: 13, weight: .semibold)).foregroundStyle(a.tone.color)
                    }
                    if let badge = a.badge {
                        Image(systemName: badge).font(.system(size: 10, weight: .bold)).foregroundStyle(a.tone.color)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .wing(model, \.left)
                Spacer(minLength: 0)
                Group {
                    if let label = a.label {
                        Text(label).foregroundStyle(.white.opacity(0.86)).lineLimit(1)
                    } else if let since = a.since {
                        TimelineView(.periodic(from: since, by: 1)) { Text(NotchTime.text($0.date.timeIntervalSince(since))) }
                            .foregroundStyle(a.tone.color)
                    }
                }
                .font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
                .wing(model, \.right)
            }
        }
        .padding(.horizontal, model.showsContent ? 10 : 0)
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    func wing(_ model: NotchModel, _ side: ReferenceWritableKeyPath<NotchModel, CGFloat>) -> some View {
        fixedSize().padding(.horizontal, 11)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { model.measured(side, $0) }
    }
}

struct NoticeView: View {
    let notice: NotchNotice
    let wide: Bool, onRed: Bool
    let act: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            Image(systemName: notice.symbol)
                .font(.system(size: notice.tone == .good ? 13 : 17, weight: .semibold))
                .foregroundStyle(onRed ? .white : notice.tone.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                if let detail = notice.detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(onRed ? 0.95 : 0.68))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if wide { Spacer(minLength: 0) }
            if !notice.keys.isEmpty {
                HStack(spacing: 3) { ForEach(notice.keys.indices, id: \.self) { NotchKeyCap(notice.keys[$0]) } }
                    .accessibilityElement(children: .combine)
            }
            if let action = notice.action {
                Button(action.title, action: act).buttonStyle(NotchButton())
            }
        }
        .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, notice.tone == .good ? 11 : 14)
    }
}

public struct NotchKeyCap: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
            .frame(minWidth: 22, minHeight: 22).padding(.horizontal, text.count > 1 ? 6 : 0)
            .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Kapsel. Eigener Stil, weil Systemknoepfe in einem Fenster ohne Fokus ausgegraut aussehen.
public struct NotchButton: ButtonStyle {
    let quiet: Bool
    public init(quiet: Bool = false) { self.quiet = quiet }
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold)).foregroundStyle(quiet ? .white : .black).lineLimit(1).fixedSize()
            .padding(.horizontal, 12).frame(height: 26)
            .background(.white.opacity((quiet ? 0.17 : 0.94) * (configuration.isPressed ? 0.7 : 1)), in: Capsule())
            .contentShape(Capsule())
    }
}

public enum NotchTime {
    /// 0:07, 12:34, 1:02:03
    public static func text(_ seconds: Double) -> String {
        let s = max(0, Int(seconds + 0.05))   // der Sekundentakt kommt manchmal einen Hauch zu frueh
        return s < 3600 ? String(format: "%d:%02d", s / 60, s % 60) : String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}

/// Oben buendig mit dem Bildschirmrand, kleine Gegenrundungen aussen, unten weiche Ecken wie am Geraet.
/// Offener Pfad: die Oberkante bekommt beim Nachziehen keine Linie.
struct NotchShape: Shape {
    var ear: CGFloat, radius: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(ear, radius) }
        set { ear = newValue.first; radius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let ear = max(0, min(ear, r.height / 2)), k = max(0, min(radius * 1.28, r.height - ear))
        let l = r.minX + ear, x = r.maxX - ear
        // Bezier-Ecke mit laengerem Anlauf als ein Kreisbogen: die Kruemmung setzt weich ein.
        func corner(_ p: inout Path, _ from: CGPoint, _ at: CGPoint, _ to: CGPoint) {
            p.addLine(to: from)
            let t = 0.72
            p.addCurve(to: to, control1: CGPoint(x: from.x + (at.x - from.x) * t, y: from.y + (at.y - from.y) * t),
                       control2: CGPoint(x: to.x + (at.x - to.x) * t, y: to.y + (at.y - to.y) * t))
        }
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        corner(&p, CGPoint(x: r.minX, y: r.minY), CGPoint(x: l, y: r.minY), CGPoint(x: l, y: r.minY + ear))
        corner(&p, CGPoint(x: l, y: r.maxY - k), CGPoint(x: l, y: r.maxY), CGPoint(x: l + k, y: r.maxY))
        corner(&p, CGPoint(x: x - k, y: r.maxY), CGPoint(x: x, y: r.maxY), CGPoint(x: x, y: r.maxY - k))
        corner(&p, CGPoint(x: x, y: r.minY + ear), CGPoint(x: x, y: r.minY), CGPoint(x: r.maxX, y: r.minY))
        return p
    }
}

/// Drei Ausschlaege, die auslaufen. Bei ganzer Zahl steht die Flaeche still.
struct Shake: ViewModifier, Animatable {
    var count: Double
    var animatableData: Double { get { count } set { count = newValue } }
    func body(content: Content) -> some View {
        let t = count - count.rounded(.down)
        content.offset(x: 9 * (1 - t) * sin(t * 6 * .pi))
    }
}
