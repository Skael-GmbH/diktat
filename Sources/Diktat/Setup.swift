import AppKit
import AVFoundation
import DiktatCore
import NotchKit
import SwiftUI

/// Einrichten beim ersten Start: Zugang, Mikrofon, Fn-Taste, erster Satz. Zeigt immer nur den naechsten Handgriff
/// und springt weiter, sobald er getan ist, egal auf welchem Weg.
@MainActor final class Setup: NSObject, ObservableObject, NSWindowDelegate {
    enum Step: Int, CaseIterable {
        case access, microphone, fn, say
        var name: String { ["Zugang", "Mikrofon", "Fn-Taste", "Probieren"][rawValue] }
    }

    @Published fileprivate(set) var step = Step.access
    @Published fileprivate(set) var denied = false        // Mikrofon abgelehnt: das geht nur noch in den Einstellungen
    @Published fileprivate(set) var problem: String?      // am Zugang
    @Published fileprivate(set) var stuck = false         // Freigabe steht, die Taste kommt trotzdem nicht an
    @Published var rival: NSRunningApplication?           // schreibt womoeglich mit
    @Published var speaking = false
    @Published var working = false                        // losgelassen, Text unterwegs
    @Published var text = ""

    var check: () async -> [Hindrance] = { [] }
    var onFinish: () -> Void = {}
    /// Verbindet die Fn-Taste und sagt, ob sie da ist.
    var connect: () -> Bool = { true }
    private var window: NSWindow?
    private var timer: Timer?
    private var misses = 0
    var isOpen: Bool { window != nil }

    nonisolated static let again = "--nach-freigabe"
    static var done: Bool {
        get { UserDefaults.standard.bool(forKey: "eingerichtet") }
        set { UserDefaults.standard.set(newValue, forKey: "eingerichtet") }
    }

    nonisolated static func next(access: Bool, microphone: Bool, trusted: Bool) -> Step {
        !access ? .access : !microphone ? .microphone : !trusted ? .fn : .say
    }
    static var missing: Step {
        next(access: Transcriber.access != "keiner", microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, trusted: Permissions.trusted)
    }

    func show() {
        if let window { NSApp.activate(ignoringOtherApps: true); return window.makeKeyAndOrderFront(nil) }
        step = Self.missing; text = ""
        Log.write("Einrichten: beginnt bei \(step)")
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: SetupView.size.width, height: SetupView.size.height),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Diktat einrichten"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true; w.isReleasedWhenClosed = false
        w.backgroundColor = .black; w.appearance = NSAppearance(named: .darkAqua)
        w.contentView = NSHostingView(rootView: SetupView(setup: self))
        w.delegate = self; w.center()
        window = w
        if step == .say { Permissions.ownFn() }
        // Laeuft nur, solange das Fenster offen ist: Mikrofon und Bedienungshilfen melden sich nicht verlaesslich von selbst.
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func look() {
        denied = [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio))
        var now = problem == nil ? Self.missing : .access
        if now == .say {
            if !connect() { now = .fn; misses += 1 } else { misses = 0; stuck = false }
            // Manche Freigabe gilt erst nach einem Neustart. Einmal versuchen, dann sagen, woran es liegt.
            if misses == 5 {
                guard CommandLine.arguments.contains(Self.again) else { Autostart.reopen(Bundle.main.bundlePath, Self.again) }
                stuck = true
            }
            let other = Rivals.dictating()
            if other != rival { rival = other }
        }
        guard now != step else { return }
        if now == .say { Permissions.ownFn() }                       // auch wenn die Freigabe von frueher da ist
        withAnimation(.easeOut(duration: 0.25)) { step = now }
        Log.write("Einrichten: weiter zu \(now)")
        show()                                                       // zurueck nach vorn, die Einstellungen liegen noch darueber
    }

    /// Code oder Schluessel uebernehmen und gleich nachfragen, ob er gilt.
    func take(_ typed: String) {
        guard !typed.isEmpty else { return }
        guard Transcriber.saveKey(typed) else {
            problem = "Das ist kein Einladungscode (dk_…) und kein OpenRouter-Schlüssel (sk-or-…)."
            return
        }
        problem = nil; look()
        Task {
            if await check().contains(.keyRejected) { problem = "Dieser Zugang gilt nicht mehr. Frag nach einem neuen."; look() }
        }
    }

    func act() {
        switch step {
        case .access: NSWorkspace.shared.open(URL(string: "https://diktat.skael.de/#anmelden")!)    // die Seite kennt den Code noch und ruft diktat://einladung/… auf
        case .microphone:
            if denied { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Microphone")!) }
            else { AVCaptureDevice.requestAccess(for: .audio) { _ in } }
        case .fn:
            if let fix = Permissions.accessPage { Permissions.run(fix) }
        case .say: window?.close()
        }
    }

    /// Fuer `--bild`: das Fenster in einem bestimmten Zustand, ohne dass etwas fehlen oder erlaubt sein muss.
    static func picture(_ step: Step, denied: Bool, problem: String?, speaking: Bool, text: String, rival: NSRunningApplication? = nil) -> NSView {
        let s = Setup(); s.step = step; s.denied = denied; s.problem = problem; s.speaking = speaking; s.text = text; s.rival = rival
        return NSHostingView(rootView: SetupView(setup: s))
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate(); timer = nil; window = nil
        guard Self.missing == .say else { return }                   // halb fertig: beim naechsten Start weiter
        Self.done = true
        Log.write("Einrichten: fertig")
        onFinish()
    }
}

struct SetupView: View {
    static let size = CGSize(width: 500, height: 520)
    @ObservedObject var setup: Setup
    @State private var typed = ""
    @FocusState private var focused: Bool
    private var said: Bool { setup.step == .say && !setup.text.isEmpty && !setup.speaking }

    var body: some View {
        VStack(spacing: 0) {
            if let picture { Image(nsImage: picture).resizable().scaledToFit().frame(height: setup.step == .fn ? 262 : 214).padding(.top, 34).accessibilityHidden(true) }
            else { Keys(down: setup.speaking, lit: setup.step == .say || setup.step == .fn).padding(.top, 58) }
            VStack(spacing: 8) {
                Text(title).font(.system(size: 25, weight: .semibold)).foregroundStyle(.white)
                Text(detail).font(.system(size: 14)).foregroundStyle(.white.opacity(0.72)).lineSpacing(2)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .padding(.top, picture == nil ? 34 : 12).padding(.horizontal, 44)
            control.padding(.top, 22).padding(.horizontal, 60)
            Spacer(minLength: 0)
            progress.padding(.bottom, 24)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(.black)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onAppear { focused = true }
        .onChange(of: setup.step) { focused = true }
    }

    /// Was macOS gleich zeigt, und wo man klickt. Aufgenommen auf einem frischen Mac, siehe bilder/.
    private var picture: NSImage? {
        switch setup.step {
        case .microphone where !setup.denied: Self.microphone
        case .fn where !AccessGuide.viaPicker && !setup.stuck: Self.list
        default: nil
        }
    }
    private static let microphone = Bundle.main.image(forResource: "mikrofon"), list = Bundle.main.image(forResource: "liste")

    private var title: String {
        switch setup.step {
        case .access: "Melde dich an"
        case .microphone: setup.denied ? "Das Mikrofon ist gesperrt" : "Darf Diktat dich hören?"
        case .fn: "Gib Diktat die Fn-Taste"
        case .say: said ? "Das war’s schon" : setup.speaking ? "Ich höre dich" : setup.working ? "Kommt sofort" : "Halt Fn und sag etwas"
        }
    }

    private var detail: String {
        switch setup.step {
        case .access: "Dein Browser kennt deine Einladung noch und gibt sie an Diktat weiter."
        case .microphone: setup.denied ? "Schalte Diktat in den Einstellungen unter „Mikrofon“ ein." : "Nur solange du die Fn-Taste hältst."
        case .fn:
            if setup.stuck { "Die Taste kommt noch nicht an. Gib Diktat in der Liste für alle Apps frei, nicht nur für einzelne." }
            else if AccessGuide.viaPicker { "Apple zeigt dabei fünf Warnungen, wie bei jeder App, die Text einsetzt. Diktat nutzt es nur für die Taste und deinen Text." }
            else { "Gleich öffnet sich eine Liste. Zieh das Symbol aus dem gestrichelten Rahmen hinein und bestätige mit Touch ID." }
        case .say: said ? "Das geht jetzt überall, mit zweimal Fn auch ohne Halten.\nDiktat startet ab jetzt mit deinem Mac.\nEmojis öffnest du mit ⌃ ⌘ Leertaste." : "Lass los, wenn du fertig bist."
        }
    }

    @ViewBuilder private var control: some View {
        switch setup.step {
        case .access:
            VStack(spacing: 14) {
                Button("Im Browser anmelden", action: setup.act).buttonStyle(SetupButton()).keyboardShortcut(.defaultAction)
                SecureField("", text: $typed)
                    .modifier(Field(hint: typed.isEmpty ? "Code oder OpenRouter-Schlüssel" : "")).focused($focused)
                    .onChange(of: typed) { if typed.count > 40 { setup.take(typed) } }
                    .onSubmit { setup.take(typed) }
                if let problem = setup.problem {
                    Text(problem).font(.system(size: 12)).foregroundStyle(NotchTone.warn.color).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .microphone:
            Button(setup.denied ? "Einstellungen öffnen" : "Mikrofon erlauben", action: setup.act).buttonStyle(SetupButton()).keyboardShortcut(.defaultAction)
        case .fn:
            Button("Fn-Taste freigeben", action: setup.act).buttonStyle(SetupButton()).keyboardShortcut(.defaultAction)
        case .say:
            VStack(spacing: 14) {
                TextField("", text: $setup.text, axis: .vertical)
                    .lineLimit(2...3).modifier(Field(hint: setup.text.isEmpty ? "Hier landet dein Text" : "")).focused($focused)
                if said { Button("Fertig", action: setup.act).buttonStyle(SetupButton()).transition(.opacity) }
                if let rival = setup.rival, let name = rival.localizedName {
                    VStack(spacing: 6) {
                        Text("\(name) läuft auch. Hört es auf Fn, schreiben beide mit.").font(.system(size: 12)).foregroundStyle(NotchTone.warn.color)
                        Button("\(name) beenden") { rival.terminate() }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).underline()
                    }
                }
            }
            .animation(.easeOut(duration: 0.2), value: said)
        }
    }

    private var progress: some View {
        HStack(spacing: 20) {
            ForEach(Setup.Step.allCases, id: \.self) { step in
                let past = step.rawValue < setup.step.rawValue || (step == .say && said)
                HStack(spacing: 5) {
                    if past { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(NotchTone.good.color) }
                    Text(step.name).font(.system(size: 12, weight: step == setup.step ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(step == setup.step ? 1 : 0.6))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Schritt \(setup.step.rawValue + 1) von \(Setup.Step.allCases.count): \(setup.step.name)")
    }

    private struct Field: ViewModifier {
        let hint: String      // selbst gezeichnet: der Platzhalter von macOS ist auf Schwarz kaum zu lesen
        func body(content: Content) -> some View {
            content.textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(.white).tint(NotchTone.live.color)
                .background(alignment: .topLeading) { Text(hint).font(.system(size: 14)).foregroundStyle(.white.opacity(0.62)).accessibilityHidden(true) }
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.white.opacity(0.18)))
        }
    }
}

private struct SetupButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
            .padding(.horizontal, 22).frame(height: 38)
            .background(.white.opacity(configuration.isPressed ? 0.75 : 0.96), in: Capsule())
            .contentShape(Capsule())
    }
}

/// Die linke untere Ecke der Tastatur: niemand soll die Taste suchen muessen.
private struct Keys: View {
    let down: Bool, lit: Bool
    private let others = [("control", "control"), ("option", "option"), ("command", "command")]

    var body: some View {
        HStack(spacing: 9) {
            cap(symbol: "globe", word: "fn", width: 78, on: true)
                .offset(y: down ? 3 : 0)
                .animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.7), value: down)
            ForEach(others, id: \.0) { cap(symbol: $0.0, word: $0.1, width: $0.0 == "command" ? 88 : 72, on: false) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Die Fn-Taste liegt unten links auf der Tastatur")
    }

    private func cap(symbol: String, word: String, width: CGFloat, on: Bool) -> some View {
        let live = on && (lit || down)
        return ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(live ? NotchTone.live.color : Color(white: on ? 0.24 : 0.11))
            VStack(alignment: .trailing) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(maxWidth: .infinity, alignment: .trailing)
                Spacer(minLength: 0)
                Text(word).font(.system(size: on ? 17 : 12, weight: on ? .semibold : .regular)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(live ? .black : .white.opacity(on ? 1 : 0.45))
            .padding(.horizontal, 10).padding(.vertical, 9)
        }
        .frame(width: width, height: 72)
        .animation(.easeOut(duration: 0.2), value: live)
    }
}
