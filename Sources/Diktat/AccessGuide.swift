import AppKit
import DiktatCore
import NotchKit
import SwiftUI

/// Die Freigabe fuer die Fn-Taste, ohne den Dialog von macOS: die richtige Liste oeffnen und das Symbol zum Hineinziehen
/// gleich danebenlegen. Hineingezogen und mit Touch ID bestaetigt ist der Schalter schon an. Selbst umlegen darf ihn keine App.
@MainActor final class AccessGuide: ObservableObject {
    static let shared = AccessGuide()
    private static let settings = "com.apple.systempreferences"
    private var panel: NSPanel?
    private var ghost: Ghost?
    private var timer: Timer?
    private var missing = 0
    var beforeReset: (() -> Void)?
    @Published fileprivate var dragging = false
    @Published fileprivate var missed = false      // losgelassen, aber nicht ueber der Liste
    private(set) var resetting = false     // die Meldung „Liste geaendert“ stammt dann von uns selbst

    /// So heisst die Liste. Apple hat sie zweimal umbenannt; der Link dorthin blieb gleich.
    nonisolated static var listName: String {
        if #available(macOS 27.3, *) { "Umgehen von Schutzfunktionen für System und Apps" }
        else if #available(macOS 27, *) { "Gerätesteuerung und Datenzugriff" }
        else { "Bedienungshilfen" }
    }
    /// Ab 27.3 nimmt die Liste nichts Hineingezogenes mehr an: dort geht es ueber „+“ und fuenf Warnungen.
    nonisolated static var viaPicker: Bool { if #available(macOS 27.3, *) { true } else { false } }

    func open(_ page: URL) {
        if Permissions.trusted { NSWorkspace.shared.open(page); return }    // erlaubt, aber es hakt: nur hinfuehren
        // Ein alter Eintrag (abgeschaltet oder von einer frueheren Signatur) steht in der Liste und gilt trotzdem nicht.
        beforeReset?()
        resetting = true; Permissions.listChanged = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { Self.shared.resetting = false } }
        let reset = try? Process.run(URL(fileURLWithPath: "/usr/bin/tccutil"), arguments: ["reset", "Accessibility", Bundle.main.bundleIdentifier ?? Autostart.label])
        reset?.waitUntilExit()
        NSWorkspace.shared.open(page)
        guard timer == nil else { return }
        missing = 0
        // Laeuft nur, solange die Karte gebraucht wird: folgt dem Fenster und verschwindet mit der Freigabe.
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in MainActor.assumeIsolated { Self.shared.tick() } }
    }

    private func close() {
        timer?.invalidate(); timer = nil
        hide(); panel = nil; ghost = nil; dragging = false; missed = false
    }

    private func hide() { panel?.orderOut(nil); ghost?.orderOut(nil) }

    private func tick() {
        if Permissions.trusted {
            NSRunningApplication.runningApplications(withBundleIdentifier: Self.settings).first?.hide()
            return close()
        }
        guard let window = settingsWindow() else {
            missing += 1
            hide()
            if missing > 40 { close() }     // 12 s: Einstellungen zu oder nie aufgegangen
            return
        }
        missing = 0
        // Beim Ziehen bleibt die Karte stehen, auch wenn dabei kurz eine andere App vorn ist.
        guard dragging || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.settings else { return hide() }
        let panel = self.panel ?? make()
        self.panel = panel
        let screen = NSScreen.screens.first { $0.frame.intersects(window) } ?? NSScreen.screens[0]
        let spot = Self.place(panel.frame.size, at: window, in: screen.visibleFrame)
        if !dragging, panel.frame.origin != spot { panel.setFrameOrigin(spot) }
        if !panel.isVisible { panel.orderFrontRegardless() }
        guard !Self.viaPicker, !dragging, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { ghost?.orderOut(nil); return }
        let ghost = self.ghost ?? Ghost()
        self.ghost = ghost
        ghost.fly(from: NSPoint(x: panel.frame.minX + AccessCard.icon.midX, y: panel.frame.midY), to: Self.list(in: window), on: screen)
    }

    /// Unter das Fenster, sonst daneben, sonst ueber dessen unteren Rand.
    nonisolated static func place(_ size: NSSize, at window: NSRect, in screen: NSRect) -> NSPoint {
        let x = min(max(window.midX - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        if window.minY - size.height - 10 >= screen.minY { return NSPoint(x: x, y: window.minY - size.height - 10) }
        let y = min(max(window.midY - size.height / 2, screen.minY + 8), screen.maxY - size.height - 8)
        if window.maxX + size.width + 10 <= screen.maxX { return NSPoint(x: window.maxX + 10, y: y) }
        if window.minX - size.width - 10 >= screen.minX { return NSPoint(x: window.minX - size.width - 10, y: y) }
        return NSPoint(x: x, y: screen.minY + 8)
    }

    /// Mitte der ersten Zeilen der Liste: rechts der Seitenleiste, unter der Beschreibung. Nur ein Wink, abgelegt wird, wo man will.
    nonisolated static func list(in window: NSRect) -> NSPoint {
        NSPoint(x: window.minX + 232 + (window.width - 232) / 2, y: window.maxY - min(175, window.height / 2))
    }

    /// Lage des Fensters: die gibt macOS ohne Bildschirmfreigabe heraus, nur Titel und Inhalt nicht.
    private func settingsWindow() -> NSRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: Self.settings).first?.processIdentifier,
              let top = NSScreen.screens.first?.frame.maxY,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let boxes: [CGRect] = list.compactMap { info in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid, info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        guard let box = boxes.max(by: { $0.width * $0.height < $1.width * $1.height }), box.height > 200 else { return nil }
        return NSRect(x: box.minX, y: top - box.maxY, width: box.width, height: box.height)
    }

    private func make() -> NSPanel {
        let host = NSHostingView(rootView: AccessCard(viaPicker: Self.viaPicker) { [weak self] in self?.close() })
        host.frame.size = host.fittingSize
        let p = NSPanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.contentView = host
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.level = .floating; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return p
    }
}

/// Der gestrichelte Rahmen sagt, was in die Liste gehoert. Anfassen kann man trotzdem die ganze Karte: Wer daneben greift, zieht dasselbe.
struct AccessCard: View {
    static let icon = CGRect(x: 26, y: 0, width: 68, height: 68)
    private static let frame: CGFloat = 92
    let viaPicker: Bool
    let dismiss: () -> Void
    @ObservedObject private var guide = AccessGuide.shared
    @State private var phase: CGFloat = 0
    private let steps = ["Klick unter der Liste auf + und wähl Diktat aus.", "Gib es für alle Apps frei, nicht nur für einzelne.", "Bestätige die fünf Warnungen, dann Touch ID."]

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 18) {
                if viaPicker { icon } else { icon.frame(width: Self.frame, height: Self.frame).background { slot } }
                VStack(alignment: .leading, spacing: 5) {
                    Text(viaPicker ? "Drei Handgriffe, einmalig" : guide.missed ? "Fast! Lass erst über der Liste los" : "Zieh dieses Symbol in die Liste")
                        .font(.system(size: 17, weight: .semibold)).foregroundStyle(guide.missed ? NotchTone.live.color : .white)
                    if viaPicker {
                        ForEach(steps.indices, id: \.self) { i in
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Text("\(i + 1)").font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(NotchTone.live.color)
                                Text(steps[i]).font(.system(size: 13)).foregroundStyle(.white.opacity(0.78))
                            }
                        }
                    } else {
                        Text("Dann mit Touch ID oder Passwort bestätigen, fertig.").font(.system(size: 13)).foregroundStyle(.white.opacity(0.78))
                        Text("Ziehen klappt nicht? Nimm das + unter der Liste.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.62))
                    }
                }
                .fixedSize()
            }
            .overlay { if !viaPicker { DragSource() } }
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                    .frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Schließen").accessibilityLabel("Schließen").padding(.leading, 14).frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.leading, viaPicker ? 16 : 14).padding(.trailing, 10).padding(.vertical, 14)
        .background(Color(white: 0.09), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.16)))
        .fixedSize()
    }

    private var icon: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)).renderingMode(.original).resizable().interpolation(.high).frame(width: Self.icon.width, height: Self.icon.height)
            .opacity(guide.dragging ? 0 : 1).accessibilityHidden(true)
    }

    private var slot: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(NotchTone.live.color.opacity(0.13))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous).inset(by: 1)
                    .stroke(NotchTone.live.color, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 6], dashPhase: phase))
            }
            .onAppear {
                guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { phase = -13 }     // laeuft im Kreis: „nimm mich“
            }
    }
}

/// Macht es vor: das Symbol hebt ab, fliegt im Bogen in die Liste und kommt von vorn. Laesst Klicks durch.
private final class Ghost: NSPanel {
    private let icon = CALayer()
    private var path: (NSPoint, NSPoint)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false; ignoresMouseEvents = true; isReleasedWhenClosed = false
        level = .floating + 1; hidesOnDeactivate = false; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSView(); view.wantsLayer = true; contentView = view
        icon.contents = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        icon.bounds = CGRect(origin: .zero, size: AccessCard.icon.size); icon.opacity = 0
        let hand = CALayer(), cursor = NSCursor.closedHand.image      // die Hand dazu: es geht ums Ziehen, nicht ums Klicken
        hand.contents = cursor; hand.frame = CGRect(x: icon.bounds.midX - 4, y: icon.bounds.midY - cursor.size.height * 1.5, width: cursor.size.width * 1.7, height: cursor.size.height * 1.7)
        icon.addSublayer(hand)
        view.layer?.addSublayer(icon)
    }

    func fly(from: NSPoint, to: NSPoint, on screen: NSScreen) {
        if let path, path == (from, to), isVisible { return }
        path = (from, to)
        setFrame(screen.frame, display: false)
        let o = screen.frame.origin, a = CGPoint(x: from.x - o.x, y: from.y - o.y), b = CGPoint(x: to.x - o.x, y: to.y - o.y)
        let arc = CGMutablePath()
        arc.move(to: a); arc.addQuadCurve(to: b, control: CGPoint(x: (a.x + b.x) / 2 + (b.x > a.x ? -60 : 60), y: max(a.y, b.y) + 40))
        // 1,1 s Flug, dann 1,5 s Ruhe: zeigt den Weg, ohne zu draengeln.
        let move = CAKeyframeAnimation(keyPath: "position"); move.path = arc; move.duration = 1.1; move.fillMode = .both
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.2, 1)
        let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0, 0.9, 0.9, 0, 0]; fade.keyTimes = [0, 0.06, 0.4, 0.5, 1]; fade.duration = 2.6
        let size = CAKeyframeAnimation(keyPath: "transform.scale"); size.values = [1, 1.08, 0.5, 0.5]; size.keyTimes = [0, 0.08, 0.45, 1]; size.duration = 2.6
        let all = CAAnimationGroup(); all.animations = [move, fade, size]; all.duration = 2.6; all.repeatCount = .infinity
        icon.removeAllAnimations(); icon.add(all, forKey: "flug")
        orderFrontRegardless()
    }

    override func orderOut(_ sender: Any?) { super.orderOut(sender); path = nil; icon.removeAllAnimations() }
}

/// Die App als ziehbare Datei, wie aus dem Finder. Liegt unsichtbar ueber der Karte.
private struct DragSource: NSViewRepresentable {
    func makeNSView(context: Context) -> Area {
        let v = Area()
        v.toolTip = "In die Liste ziehen"
        v.setAccessibilityElement(true); v.setAccessibilityRole(.image); v.setAccessibilityLabel("Diktat, in die Liste ziehen")
        return v
    }
    func updateNSView(_ v: Area, context: Context) {}

    final class Area: NSView, NSDraggingSource {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {}
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDragged(with event: NSEvent) {
            let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL), at = convert(event.locationInWindow, from: nil), size = AccessCard.icon.size
            // Das Symbol springt unter den Zeiger, egal wo jemand die Karte gefasst hat.
            item.setDraggingFrame(NSRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height),
                                  contents: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
            beginDraggingSession(with: [item], event: event, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { [.copy, .link, .generic] }
        func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) { AccessGuide.shared.dragging = true }
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            AccessGuide.shared.dragging = false; AccessGuide.shared.missed = operation.isEmpty
            if !operation.isEmpty { Permissions.listChanged = true }    // ab jetzt steht Diktat in der Liste, Nachfragen ist still
            Log.write("Freigabe: Symbol \(operation.isEmpty ? "daneben" : "in die Liste") gezogen")
        }
    }
}
