import AppKit
import NotchKit
import SwiftUI

/// Kleine Karte direkt unter den Systemeinstellungen: welcher Schalter gemeint ist, und das Symbol zum Hineinziehen,
/// falls Diktat in der Liste fehlt. Den Schalter selbst darf nur der Mensch umlegen, das laesst macOS keine App tun.
@MainActor final class AccessGuide {
    static let shared = AccessGuide()
    private static let settings = "com.apple.systempreferences"
    private var panel: NSPanel?
    private var timer: Timer?
    private var dismissed = false       // weggeklickt: erst der Knopf in der Notch holt sie zurueck
    private var missing = 0

    /// Auch wer ueber den Dialog von macOS in die Einstellungen kommt, bekommt die Karte.
    func watch() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                if id == Self.settings, !AXIsProcessTrusted(), !Self.shared.dismissed { Self.shared.show() }
            }
        }
    }

    func open(_ page: URL) {
        dismissed = false
        NSWorkspace.shared.open(page)
        show()
    }

    private func show() {
        guard timer == nil else { return }
        missing = 0
        // Laeuft nur, solange die Karte gebraucht wird: folgt dem Fenster und verschwindet mit der Freigabe.
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in MainActor.assumeIsolated { Self.shared.tick() } }
    }

    private func close() {
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil); panel = nil
    }

    private func tick() {
        if AXIsProcessTrusted() { return close() }
        guard let window = settingsWindow() else {
            missing += 1
            panel?.orderOut(nil)
            if missing > 40 { close() }     // 12 s: Einstellungen zu oder nie aufgegangen
            return
        }
        missing = 0
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.settings else { panel?.orderOut(nil); return }
        let panel = self.panel ?? make()
        self.panel = panel
        let spot = Self.place(panel.frame.size, at: window, in: (NSScreen.screens.first { $0.frame.intersects(window) } ?? NSScreen.screens[0]).visibleFrame)
        if panel.frame.origin != spot { panel.setFrameOrigin(spot) }
        if !panel.isVisible { panel.orderFrontRegardless() }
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
        let host = NSHostingView(rootView: AccessCard { [weak self] in self?.dismissed = true; self?.close() })
        host.frame.size = host.fittingSize
        let p = NSPanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.contentView = host
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.level = .floating; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return p
    }
}

struct AccessCard: View {
    let dismiss: () -> Void
    var body: some View {
        HStack(spacing: 14) {
            AppIcon().frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text("Schalte in der Liste „Diktat“ ein").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Text("Nicht dabei? Zieh dieses Symbol in die Liste.").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
            }
            .fixedSize()
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                    .frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Schließen").accessibilityLabel("Schließen")
        }
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 12)
        .background(.black, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.14)))
    }
}

/// Die App als ziehbare Datei, wie aus dem Finder.
private struct AppIcon: NSViewRepresentable {
    func makeNSView(context: Context) -> Icon {
        let v = Icon()
        v.image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        v.imageScaling = .scaleProportionallyUpOrDown
        v.toolTip = "In die Liste ziehen"
        v.setAccessibilityLabel("Diktat, in die Liste ziehen")
        return v
    }
    func updateNSView(_ v: Icon, context: Context) {}

    final class Icon: NSImageView, NSDraggingSource {
        override var intrinsicContentSize: NSSize { NSSize(width: 52, height: 52) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {}
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDragged(with event: NSEvent) {
            let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
            item.setDraggingFrame(bounds, contents: image)
            beginDraggingSession(with: [item], event: event, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { [.copy, .link, .generic] }
    }
}
