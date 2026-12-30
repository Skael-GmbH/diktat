import AppKit
import AudioToolbox
import SwiftUI

public enum NotchTone {
    case neutral, live, good, warn, bad

    public var color: Color { Color(nsColor: nsColor) }
    var nsColor: NSColor {
        switch self {
        case .neutral: NSColor(white: 0.92, alpha: 1)
        case .live: NSColor(srgbRed: 1.00, green: 0.58, blue: 0.24, alpha: 1)
        case .good: NSColor(srgbRed: 0.36, green: 0.86, blue: 0.52, alpha: 1)
        case .warn: NSColor(srgbRed: 1.00, green: 0.83, blue: 0.25, alpha: 1)
        case .bad: NSColor(srgbRed: 1.00, green: 0.36, blue: 0.33, alpha: 1)
        }
    }
}

/// Laufender Zustand, kompakt links/rechts neben der Notch.
public struct NotchActivity {
    public enum Lead: Equatable { case bars, spinner, check, symbol(String) }   // bars: Pegel ueber NotchController.level
    public var tone: NotchTone
    public var lead: Lead
    public var since: Date?      // laeuft rechts als m:ss
    public var badge: String?    // SF-Symbol, z. B. "lock.fill"
    public var label: String?    // kurzer Text statt Zeit

    public init(tone: NotchTone, lead: Lead, since: Date? = nil, badge: String? = nil, label: String? = nil) {
        self.tone = tone; self.lead = lead; self.since = since; self.badge = badge; self.label = label
    }
}

/// Eine Meldung unter der Notch.
public struct NotchNotice {
    public var tone: NotchTone
    public var symbol: String
    public var title: String
    public var detail: String?
    public var keys: [String]    // Tastenkappen, z. B. ["⌘", "V"]
    public var sticky: Bool      // bleibt, bis gesehen (Maus drueber) oder ersetzt
    public var action: (title: String, run: () -> Void)?

    public init(tone: NotchTone, symbol: String, title: String, detail: String? = nil, keys: [String] = [],
                sticky: Bool = false, action: (title: String, run: () -> Void)? = nil) {
        self.tone = tone; self.symbol = symbol; self.title = title; self.detail = detail
        self.keys = keys; self.sticky = sticky; self.action = action
    }
}

/// Die Notch als Flaeche. Im Leerlauf gibt es nur ein leeres Fenster in Notch-Groesse, das auf die Maus wartet:
/// kein Timer, keine Animation. Alles andere sind Einmal-Auftraege, die ein Ereignis ausloest.
@MainActor public final class NotchController {
    let model = NotchModel()
    let panel = NotchPanel()
    private let hoverView = HoverView()
    private let host: NSHostingView<NotchView>
    var sensor = NSRect.zero                   // Fenster im Leerlauf
    var top = NSPoint.zero                     // Mitte der Oberkante
    private var reach = NSRect.zero            // alles, was die laufende Bewegung ueberstreicht
    private var hoverTask: DispatchSourceTimer?, noticeTask: DispatchSourceTimer?, fitTask: DispatchSourceTimer?, later: DispatchSourceTimer?
    private var openedAt = Date.distantPast, noticeAt = Date.distantPast
    private var parked: NotchNotice?           // ungesehener Fehler, den eine kurze Meldung gerade verdeckt
    private var noticeDue = false              // Zeit ist um, aber die Maus ist noch da

    private static let canvas = CGSize(width: 520, height: 640)
    /// Ueberstand nach oben: Die ganz an den Rand geschobene Maus trifft ein buendiges Fenster nicht mehr.
    private static let over: CGFloat = 1

    public var onOpenChange: ((Bool) -> Void)?
    /// 0...1, darf 50x/s gesetzt werden. Kostet nichts, solange keine Pegelbalken zu sehen sind.
    public var level: Float = 0 { didSet { model.bars?.push(level) } }

    public init() {
        host = FirstMouseHostingView(rootView: NotchView(model: model))
        host.sizingOptions = []                // Fenstergroesse bestimmt fit(), nicht der Inhalt
        host.frame.size = Self.canvas
        hoverView.addSubview(host)
        hoverView.onHover = { [weak self] in self?.hover($0) }
        hoverView.onMove = { [weak self] in self?.moved() }
        hoverView.onResize = { [weak host] in host?.frame.origin = NSPoint(x: ($0.width - Self.canvas.width) / 2, y: Self.over) }
        panel.contentView = hoverView
        model.changed = { [weak self] in self?.fit() }
        model.dismiss = { [weak self] in self?.clearNotice() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            // macOS meldet sich, bevor es die Fenster selbst verschoben hat: gleich und noch einmal danach.
            MainActor.assumeIsolated { self?.findScreen(); self?.later = self?.after(1.5) { self?.settleAgain() } }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.later = self?.after(0.5) { self?.settleAgain() } }
            }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { guard let self, self.model.open, !self.mouseInside else { return }; self.hover(false) }
        }
        findScreen()
        panel.orderFrontRegardless()
    }

    /// Zurueck an die Notch: Nach Bildschirmwechsel, Ruhezustand oder Benutzerwechsel liegt das Fenster sonst mal daneben oder hinter anderen.
    public func settleAgain() {
        later = nil
        if model.idle { findScreen() } else { fit() }
        panel.orderFrontRegardless()
    }

    public func setActivity(_ activity: NotchActivity?) {
        withAnimation(NotchModel.spring) { model.activity = activity }
        fit()
    }

    public func notify(_ notice: NotchNotice) {
        noticeTask = nil
        if notice.sticky { parked = nil } else if let now = model.notice, now.sticky, now.tone == .bad { parked = now }
        noticeDue = false; noticeAt = Date()
        withAnimation(NotchModel.spring) { model.notice = notice; model.noticeID += 1 }
        fit()
        if notice.tone == .bad { alarm() }
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: [notice.title, notice.detail].compactMap { $0 }.joined(separator: ". "),
            .priority: NSAccessibilityPriorityLevel.high.rawValue])
        guard !notice.sticky else { return }
        let seconds = switch notice.tone { case .good: 1.2; case .neutral, .live: 3.0; case .warn: 6.0; case .bad: 8.0 }
        noticeTask = after(notice.action == nil ? seconds : max(seconds, 8)) { [weak self] in
            guard let self else { return }
            if self.model.open { self.noticeDue = true } else { self.clearNotice() }
        }
    }

    /// Mit Titel: nur diese Meldung zuruecknehmen, weil sie nicht mehr stimmt.
    public func clearNotice(_ title: String? = nil) {
        if let title {
            if parked?.title == title { parked = nil }
            guard model.notice?.title == title else { return }
        }
        noticeTask = nil
        guard model.notice != nil else { return }
        let next = parked
        parked = nil; noticeAt = Date()
        withAnimation(NotchModel.calm) {
            model.notice = next
            if next == nil { model.noticeSize = .zero } else { model.noticeID += 1 }
        }
        fit()
    }

    public var isOpen: Bool { model.open }
    public var isFree: Bool { !model.open && model.notice == nil }
    public func setContent<V: View>(_ content: V) { model.content = AnyView(content) }

    // MARK: Maus

    func hover(_ inside: Bool) {
        // Aendert sich das Fenster unter der Maus, meldet macOS manchmal ein Gehen, das keins ist. Dann blieb die Notch zu.
        if !inside, !model.open, hoverTask != nil, mouseInside { return }
        hoverTask = nil
        guard inside != model.open else { return }
        hoverTask = after(inside ? 0.12 : 0.25) { [weak self] in
            guard let self else { return }
            self.hoverTask = nil
            if inside { return self.setOpen(true) }
            if self.panel.isKeyWindow { return }    // jemand tippt in der Suche: erst Esc oder ein Klick daneben schliesst
            // Text wird gerade markiert oder ein Kontextmenue ist offen: noch nicht zuklappen.
            let busy = NSEvent.pressedMouseButtons != 0 || RunLoop.main.currentMode == .eventTracking
            if busy { self.hover(false) } else if !self.mouseInside { self.setOpen(false) }
        }
    }

    /// Das Kommen der Maus kann verloren gehen, etwa bei einem Screenshot oder einem zweiten Bildschirm; erst Fn haette das Fenster
    /// wieder geweckt. Darum zaehlt auch jede Bewegung darin.
    func moved() { if !model.open, hoverTask == nil { hover(true) } }

    /// Schliesst die aufgeklappte Flaeche, z. B. bei Esc.
    public func close() { hoverTask = nil; setOpen(false) }

    private var mouseInside: Bool { panel.frame.insetBy(dx: 0, dy: -1).contains(mouse()) }    // `contains` zaehlt die Oberkante nicht mit
    var mouse: () -> NSPoint = { NSEvent.mouseLocation }   // im Test ersetzbar, damit niemand die echte Maus bewegt

    func setOpen(_ open: Bool) {
        guard open != model.open else { return }
        parked = nil    // der Inhalt zeigt, was offen ist
        // "Gesehen" heisst: wirklich hingeschaut, nicht nur beim Vorbeifahren gestreift.
        let seen = model.notice?.sticky == true && Date().timeIntervalSince(max(openedAt, noticeAt)) > 0.6
        // Beides in einem Zug, sonst laufen Rand und Inhalt beim Zuklappen auseinander.
        withAnimation(open ? NotchModel.spring : NotchModel.calm) {
            model.open = open
            if !open && (noticeDue || seen) { model.notice = nil; model.noticeSize = .zero }
        }
        // Tastatur zurueck an das Fenster, in dem man vorher war: das macht macOS nur, wenn das Panel kurz verschwindet.
        if !open, panel.isKeyWindow { panel.orderOut(nil); panel.orderFrontRegardless() }
        if open {
            openedAt = Date()
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        fit()
        onOpenChange?(open)
    }

    // MARK: Alarm

    private static let basso: SystemSoundID = {
        var id: SystemSoundID = 0
        AudioServicesCreateSystemSoundID(URL(fileURLWithPath: "/System/Library/Sounds/Basso.aiff") as CFURL, &id)
        // Auch hoerbar, wenn die Toneffekte der Oberflaeche in den Systemeinstellungen aus sind
        var effect: UInt32 = 0
        AudioServicesSetProperty(kAudioServicesPropertyIsUISound, 4, &id, 4, &effect)
        return id
    }()

    private func alarm() {
        // Als Systemton, nicht als NSSound: Der oeffnet den Lautsprecher in dieser App, und mit offenem Mikrofon
        // haelt Krisp das fuer einen Anruf und schneidet mit.
        AudioServicesPlayAlertSound(Self.basso)
        for i in 0..<4 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.11) {
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
        }
        model.flash = 1
        DispatchQueue.main.async { [model] in   // erst zeichnen, dann abklingen: im selben Takt fiele der Blitz weg
            withAnimation(.easeOut(duration: 0.9).delay(0.25)) { model.flash = 0 }
        }
        if !NotchModel.reduceMotion { withAnimation(.linear(duration: 0.55)) { model.shakes += 1 } }
    }

    // MARK: Fenster

    private func findScreen() {
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? screens.first else { return }
        let f = screen.frame
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.hasNotch = true
            model.notch = CGSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
            sensor = NSRect(x: left.maxX, y: f.maxY - model.notch.height, width: model.notch.width, height: model.notch.height + Self.over)
        } else {
            model.hasNotch = false
            model.notch = CGSize(width: 150, height: min(max(f.maxY - screen.visibleFrame.maxY, 24), 32))
            // Nur die obersten zwei Punkte: darunter liegt die Menueleiste, und die soll klickbar bleiben.
            sensor = NSRect(x: f.midX - 75, y: f.maxY - 2, width: 150, height: 2 + Self.over)
        }
        top = NSPoint(x: sensor.midX, y: f.maxY)
        settle()
    }

    private var target: NSRect {
        if model.idle { return sensor }
        let size = model.size, width = size.width + 2 * model.ear
        return NSRect(x: top.x - width / 2, y: top.y - size.height, width: width, height: size.height + Self.over)
    }

    /// Das Fenster ist nur so gross wie die sichtbare Flaeche. Waehrend einer Bewegung bekommt es Luft
    /// (Federweg, Wackeln), danach wird es wieder eng.
    private func fit() {
        if !model.idle { host.isHidden = false; hoverView.touchable = false }   // misst dabei sofort und ruft fit() noch einmal von innen
        reach = reach.union(target)
        panel.setFrame(NSRect(x: reach.minX - 14, y: reach.minY - 14, width: reach.width + 28, height: reach.height + 14), display: false)
        fitTask = after(0.7) { [weak self] in self?.settle() }
    }

    func settle() {
        fitTask = nil
        reach = target
        panel.setFrame(reach, display: false)
        host.isHidden = model.idle; hoverView.touchable = model.idle
        // Schrumpft die Flaeche unter der ruhenden Maus weg, meldet sich niemand: einmal nachsehen.
        if model.open, !mouseInside { hover(false) }
    }

    /// Einmal-Auftrag; wer den Rueckgabewert loslaesst, sagt ihn ab. Streng statt sparsam getaktet, sonst streckt
    /// macOS so kurze Fristen einer App im Hintergrund auf das Doppelte.
    private func after(_ seconds: Double, _ run: @escaping () -> Void) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(deadline: .now() + seconds)
        timer.setEventHandler(handler: run)
        timer.resume()
        return timer
    }
}

final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        isReleasedWhenClosed = false; hidesOnDeactivate = false; isMovable = false
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        allowsToolTipsWhenApplicationIsInactive = true
        // ignoresMouseEvents nie anfassen, auch nicht auf false: Nur im Urzustand laesst macOS Klicks durch leere
        // Bildpunkte (Ecken, Rand) an das Fenster darunter durch.
    }
    private var typing = false
    override var canBecomeKey: Bool { typing }
    /// Die Tastatur bekommt die Notch nur nach einem Klick in ein Textfeld. Jeder andere Klick laesst sie im Feld der App darunter.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            let hit = contentView?.hitTest(event.locationInWindow)
            typing = (hit as? NSTextField)?.isEditable == true || (hit as? NSTextView)?.isEditable == true
            if typing { makeKey() }
        }
        super.sendEvent(event)
    }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
}

/// Gekippt: Der Inhalt haengt an der Oberkante, egal wie hoch das Fenster gerade ist.
final class HoverView: NSView {
    var onHover: ((Bool) -> Void)?
    var onMove: (() -> Void)?
    var onResize: ((NSSize) -> Void)?
    /// Ganz leere Bildpunkte bekommen keine Maus. Ein Hauch Schwarz (1 %) macht das Fenster im Leerlauf greifbar.
    var touchable = false { didSet { layer?.backgroundColor = touchable ? CGColor(gray: 0, alpha: 0.01) : nil } }
    override init(frame: NSRect) {
        super.init(frame: frame); wantsLayer = true
        // Der Ueberstand ueber den Bildschirmrand bleibt immer greifbar, sonst oeffnet die ganz oben anliegende Maus nicht, solange eine Meldung steht.
        let edge = NSView(frame: NSRect(x: 0, y: 0, width: frame.width, height: 1)); edge.autoresizingMask = .width
        edge.wantsLayer = true; edge.layer?.backgroundColor = CGColor(gray: 0, alpha: 0.01); addSubview(edge)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); onResize?(size) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard trackingAreas.isEmpty else { return }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func mouseMoved(with event: NSEvent) { onMove?() }
}

final class FirstMouseHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }   // sonst rueckt macOS alles unter die Notch
}

extension NotchController {
    /// Fuer `--notch`: Oeffnet sie auch, wenn macOS das Kommen der Maus verschluckt oder ein falsches Gehen meldet? Zeigt die Notch kurz, darum nicht in `--test`.
    public static func hoverTest() -> [String] {
        let notch = NotchController(); var inside = true, wrong: [String] = []
        notch.setContent(Text("Probe").frame(height: 200))
        notch.mouse = { inside ? NSPoint(x: notch.panel.frame.midX, y: notch.panel.frame.midY) : .zero }
        func check(_ open: Bool, _ what: String) { RunLoop.main.run(until: Date().addingTimeInterval(1.2)); if notch.isOpen != open { wrong.append(what) } }
        func reset() { inside = false; notch.hover(false); check(false, "geht nicht zu") }
        notch.hover(true); check(true, "geht nicht auf"); reset()
        inside = true; notch.hover(true); notch.hover(false); check(true, "falsches Gehen haelt sie zu"); reset()
        inside = true; notch.moved(); notch.moved(); check(true, "Bewegung ohne Kommen oeffnet nicht"); reset()
        notch.hover(true); notch.hover(false); check(false, "nur gestreift und trotzdem offen")
        return wrong
    }
}
