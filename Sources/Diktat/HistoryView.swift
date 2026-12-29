import AppKit
import ClipKit
import DiktatCore
import NotchKit
import SwiftUI

final class AppStatus: ObservableObject {
    @Published var runsLocal = false    // kein Netz, aber der Mac kann es selbst
    @Published var hurdles: [Hurdle] = []
    @Published var regenerating: Set<String> = []
}

/// Diktate und Kopiertes, neueste oben. Liegt in der aufgeklappten Notch, also auf reinem Schwarz.
struct HistoryView: View {
    enum Filter: String, CaseIterable { case all = "Alles", recs = "Diktate", clips = "Kopiert" }

    @ObservedObject var store: Store
    @ObservedObject var clips: ClipStore
    @ObservedObject var status: AppStatus
    var copy: (Entry) -> Void
    var regenerate: (Recording) -> Void
    var reveal: (Recording) -> Void
    var fix: (Hurdle.Fix) -> Void
    let more: () -> Void
    var close: () -> Void

    @State private var query = ""
    @State private var filter = Filter.all
    @State private var flipped: Set<String> = []     // abweichend vom Normalfall: Heute offen, der Rest zu
    @State private var allOpen = false
    @FocusState private var searching: Bool

    var body: some View {
        let words = query.split(separator: " ").map(String.init)
        let entries = self.entries.filter { e in words.allSatisfy { e.text.localizedStandardContains($0) } }
        let chapters = Chapter.make(entries)
        VStack(spacing: 0) {
            bar(chapters)
            ForEach(status.hurdles, id: \.title) { HurdleCard(hurdle: $0, run: fix) }
            if store.items.isEmpty && clips.items.isEmpty {
                Guide()
            } else if entries.isEmpty {
                Text(words.isEmpty ? "Noch nichts hier" : "Nichts gefunden")
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).frame(maxWidth: .infinity).padding(.vertical, 28)
            } else {
                // Kurz: alle Zeilen auf einmal, denn die Notch braucht ihre genaue Hoehe. Der faule Stapel schaetzt sie nur, und mit Bildern
                // dazwischen endete die Liste 20 bis 30 Punkte zu frueh. Lang: fauler Stapel, die Hoehe ist dann ohnehin die groesste.
                let long = chapters.reduce(0) { $0 + (!words.isEmpty || isOpen($1, chapters) ? $1.count : 0) } > 12
                ScrollView {
                    Group {
                        if long { LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) { list(chapters, all: !words.isEmpty) } }
                        else { VStack(spacing: 0) { list(chapters, all: !words.isEmpty) } }
                    }
                    .padding(.horizontal, 10).padding(.bottom, 18)
                }
                .scrollIndicators(.never)    // mit Maus zeigt macOS sonst einen festen grauen Balken und nimmt den Zeilen seine Breite
                .mask(VStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 22) })
                .frame(idealHeight: long ? 2000 : nil)
            }
        }
    }

    private func list(_ chapters: [Chapter], all: Bool) -> some View {
        ForEach(chapters) { chapter in
            let open = all || isOpen(chapter, chapters)
            Section {
                if open {
                    ForEach(chapter.days.indices, id: \.self) { i in
                        if let title = chapter.days[i].title {
                            Text(title).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.45))
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10).padding(.top, 10).padding(.bottom, 3)
                        }
                        ForEach(chapter.days[i].entries) { row($0) }
                    }
                }
            } header: {
                ChapterHeader(title: chapter.title, count: chapter.count, open: open) { toggle(chapter) }.disabled(all)
            }
        }
    }

    private var entries: [Entry] {
        (filter == .clips ? [] : store.items.map(Entry.rec)) + (filter == .recs ? [] : clips.items.map(Entry.clip))
    }

    /// Offen ist der neueste Abschnitt, auch wenn heute noch nichts war.
    private func isOpen(_ c: Chapter, _ all: [Chapter]) -> Bool { (allOpen || c.id == all.first?.id) != flipped.contains(c.id) }
    private func toggle(_ c: Chapter) { withAnimation(.easeOut(duration: 0.2)) { if flipped.remove(c.id) == nil { flipped.insert(c.id) } } }

    private func bar(_ chapters: [Chapter]) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                TextField("", text: $query, prompt: Text("Suchen").foregroundStyle(.white.opacity(0.75)))
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(.white).focused($searching)
                    .onExitCommand { if query.isEmpty { close() } else { query = "" } }
                    .accessibilityLabel("Verlauf durchsuchen")
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("Suche leeren")
                }
            }
            .padding(.horizontal, 10).frame(height: 28)
            .background(.white.opacity(searching ? 0.17 : 0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            if status.runsLocal {
                Image(systemName: "wifi.slash").font(.system(size: 12, weight: .semibold)).foregroundStyle(NotchTone.warn.color)
                    .help("Kein Netz. Texte entstehen auf diesem Mac.").accessibilityLabel("Offline, läuft lokal")
            }
            HStack(spacing: 2) {
                ForEach(Filter.allCases, id: \.self) { f in
                    Button { filter = f } label: {
                        Text(f.rawValue).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(filter == f ? 1 : 0.6)).fixedSize()
                            .padding(.horizontal, 9).frame(height: 24)
                            .background(.white.opacity(filter == f ? 0.2 : 0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(filter == f ? .isSelected : [])
                }
            }
            .padding(2).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            IconButton(symbol: allOpen ? "rectangle.compress.vertical" : "rectangle.expand.vertical", label: allOpen ? "Alles einklappen" : "Alles ausklappen") {
                withAnimation(.easeOut(duration: 0.2)) { allOpen.toggle(); flipped = [] }
            }
            .disabled(!query.isEmpty || chapters.count < 2)
            IconButton(symbol: "ellipsis", label: "Zugang und Hilfe") { more() }
        }
        .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 6)
    }

    @ViewBuilder private func row(_ entry: Entry) -> some View {
        switch entry {
        case .rec(let rec):
            RecordingRow(rec: rec, busy: status.regenerating.contains(rec.id), copy: { copy(entry) }, regenerate: { regenerate(rec) }, reveal: { reveal(rec) })
        case .clip(let clip):
            ClipRow(clip: clip, image: clips.preview(clip), full: { clips.fullText(clip) }, copy: { copy(entry) }, remove: { clips.remove(clip) })
        }
    }
}

private struct ChapterHeader: View {
    let title: String, count: Int, open: Bool
    let toggle: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 7) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(hovered ? 0.95 : open ? 0.55 : 0.75))
                Spacer()
                if !open { Text("\(count)").font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.white.opacity(0.45)) }
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(hovered ? 0.9 : 0.35))
                    .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 9)
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(.black)    // angeheftet: Zeilen laufen darunter durch
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .accessibilityLabel("\(title), \(count) Einträge").accessibilityValue(open ? "offen" : "zugeklappt")
    }
}

private struct HurdleCard: View {
    let hurdle: Hurdle
    let run: (Hurdle.Fix) -> Void
    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            Image(systemName: hurdle.blocking ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(hurdle.blocking ? NotchTone.bad.color : NotchTone.warn.color)
                .accessibilityLabel(hurdle.blocking ? "Problem" : "Warnung")
            VStack(alignment: .leading, spacing: 2) {
                Text(hurdle.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text(hurdle.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.68))
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let fix = hurdle.fix {
                Button(fix.label) { run(fix) }.buttonStyle(NotchButton())
            }
        }
        .padding(12)
        .background((hurdle.blocking ? NotchTone.bad.color : NotchTone.warn.color).opacity(0.16),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 10).padding(.bottom, 8)
    }
}

/// Noch keine Aufnahme: zeigt die Bedienung statt einer leeren Flaeche.
private struct Guide: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            line(["fn"], "halten", "Sprechen, solange du drückst")
            line(["fn", "fn"], "zweimal", "Freihändig weitersprechen")
            line(["fn"], "einmal", "Fertig, der Text landet im Feld")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 22)
    }

    private func line(_ keys: [String], _ how: String, _ what: String) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 3) { ForEach(keys.indices, id: \.self) { NotchKeyCap(keys[$0]) } }
                .frame(width: 72, alignment: .leading)
            Text(how).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).frame(width: 58, alignment: .leading)
            Text(what).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct RowAction: Identifiable {
    let symbol: String, label: String
    var enabled = true
    let run: () -> Void
    var id: String { symbol }
}

/// Gemeinsame Zeile. In Ruhe nur Herkunft, Text und Uhrzeit. Unter der Maus wird das Symbol zum Kopieren-Zeichen und die Uhrzeit
/// macht Platz fuer den Rest; was ein Knopf tut, steht daneben statt in einem Systemhinweis.
private struct Row<Icon: View, Content: View>: View {
    let at: Date
    var detail = ""              // Laenge, Bildmasse: erst unter der Maus
    var copyable = true
    var overflow = false
    var picture = false          // aufgeklappt gibt es nichts zu markieren, Klicken kopiert weiter
    var actions: [RowAction] = []
    let copy: () -> Void
    @ViewBuilder let icon: () -> Icon
    @ViewBuilder let content: (_ expanded: Bool) -> Content
    @State private var hovered = false
    @State private var pointed: String?
    @State private var expanded = false
    @State private var copied = 0
    @Environment(\.accessibilityReduceMotion) private var still

    private static var lit: Color { Color(white: 0.105) }

    var body: some View {
        let done = copied > 0, offer = hovered && copyable && !done && (!expanded || picture)
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                icon().opacity(done || offer ? 0 : 1).scaleEffect(done || offer ? 0.6 : 1)
                Image(systemName: "doc.on.doc").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                    .opacity(offer ? 1 : 0).scaleEffect(offer ? 1 : 0.6)
                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(NotchTone.good.color)
                    .opacity(done ? 1 : 0).scaleEffect(done ? 1 : 0.3)
            }
            .frame(width: 18, height: 18)
            .animation(still ? nil : .spring(response: 0.26, dampingFraction: 0.68), value: offer).animation(still ? nil : .spring(response: 0.3, dampingFraction: 0.55), value: done)
            content(expanded).frame(maxWidth: .infinity, alignment: .leading)
            Text(clock.string(from: at)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.white.opacity(0.42))
                .padding(.top, 1.5).opacity(hovered ? 0 : 1)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(hovered ? Self.lit : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .topTrailing) { if hovered { tools } }
        .contentShape(Rectangle())
        .onHover { hovered = $0; if !$0 { pointed = nil } }
        .onTapGesture { if copyable && (!expanded || picture) { tap() } }    // aufgeklappt laesst sich der Text markieren
        .contextMenu {
            if copyable { Button("Kopieren", action: tap) }
            ForEach(all) { a in Button(a.label, action: a.run).disabled(!a.enabled) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction { if copyable { tap() } }
        .accessibilityHint(copyable ? "Kopiert den Text" : "")
        .accessibilityActions { ForEach(all) { a in Button(a.label, action: a.run) } }
        .task(id: copied) {
            guard copied > 0 else { return }
            try? await Task.sleep(for: .seconds(1.3))
            if !Task.isCancelled { copied = 0 }
        }
    }

    private func tap() { copy(); copied += 1 }

    private var all: [RowAction] {
        actions + (overflow ? [RowAction(symbol: expanded ? "chevron.up" : "chevron.down", label: expanded ? "Kleiner" : picture ? "Größer" : "Ganzer Text") {
            withAnimation(.easeOut(duration: 0.2)) { expanded.toggle() }
        }] : [])
    }

    private var tools: some View {
        HStack(spacing: 0) {
            let label = copied > 0 ? "Kopiert" : all.first { $0.symbol == pointed }?.label ?? detail
            Text(label).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(copied > 0 ? NotchTone.good.color : .white.opacity(pointed == nil ? 0.5 : 0.85)).padding(.trailing, all.isEmpty ? 6 : 4)
            ForEach(all) { a in
                IconButton(symbol: a.symbol, label: a.label, action: a.run) { pointed = $0 ? a.symbol : pointed == a.symbol ? nil : pointed }.disabled(!a.enabled)
            }
        }
        .fixedSize().frame(height: 22).padding(.leading, 8).background(Self.lit)
        .padding(.leading, 26)    // darunter laeuft der Text weich aus
        .background(alignment: .leading) { LinearGradient(colors: [Self.lit.opacity(0), Self.lit], startPoint: .leading, endPoint: .trailing).frame(width: 26) }
        .padding(.top, 6).padding(.trailing, 5)
        .accessibilityHidden(true)    // dasselbe steht als Aktionen an der Zeile
    }
}

/// Zwei Zeilen Vorschau, aufgeklappt der ganze Text zum Markieren.
private struct Preview: View {
    let text: String, expanded: Bool
    var body: some View {
        let t = Text(text).font(.system(size: 13)).lineSpacing(1.5).foregroundStyle(.white.opacity(0.92))
        if expanded { t.fixedSize(horizontal: false, vertical: true).textSelection(.enabled) } else { t.lineLimit(2).multilineTextAlignment(.leading) }
    }
    /// Mehr als zwei Zeilen? Nur dann gibt es etwas aufzuklappen. Der Anfang genuegt, auch bei einer Stunde Text.
    static func overflows(_ text: String) -> Bool {
        let font = NSFont.systemFont(ofSize: 13)
        let box = (String(text.prefix(300)) as NSString).boundingRect(with: NSSize(width: 330, height: CGFloat.greatestFiniteMagnitude),
                                                  options: .usesLineFragmentOrigin, attributes: [.font: font])
        return box.height > 2.5 * (font.ascender - font.descender + font.leading)
    }
}

private let clock: DateFormatter = { let d = DateFormatter(); d.locale = Locale(identifier: "de_DE"); d.dateFormat = "HH:mm"; return d }()

private struct ClipRow: View {
    let clip: Clip
    let image: URL?
    let full: () -> String
    let copy: () -> Void, remove: () -> Void

    var body: some View {
        let paths = clip.kind == .files ? clip.text.split(separator: "\n").map { ($0 as NSString).lastPathComponent } : []
        // Einrueckung und Leerzeilen am Anfang wuerden die Vorschau leer aussehen lassen.
        let short = clip.kind == .files ? paths.joined(separator: ", ") : String(clip.text.prefix(400)).trimmingCharacters(in: .whitespacesAndNewlines)
        Row(at: clip.at, detail: clip.kind == .image ? clip.text : paths.count > 1 ? "\(paths.count) Dateien" : "",
            overflow: image != nil || Preview.overflows(short), picture: image != nil,
            actions: [RowAction(symbol: "trash", label: "Löschen", run: remove)], copy: copy) {
            if clip.kind == .files, image != nil { Image(systemName: "photo").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.5)) }
            else if let icon = AppIcons.icon(clip) { Image(nsImage: icon).resizable() }
            else { Image(systemName: "doc.on.clipboard").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.5)) }
        } content: { expanded in
            if let image { Thumb(url: image, big: expanded) } else { Preview(text: !expanded ? short : clip.kind == .files ? clip.text : full(), expanded: expanded) }
        }
    }
}

/// Verkleinert laden: ein Bildschirmfoto braeuchte sonst je Zeile 30 MB Speicher.
private struct Thumb: View {
    let url: URL, big: Bool
    @State private var image: CGImage?
    var body: some View {
        Group {
            if let image { Image(decorative: image, scale: 2).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.16)) } }    // dunkle Bilder verschwaenden sonst im Schwarz
            else { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(0.06)) }
        }
        .frame(maxWidth: big ? 330 : 180, maxHeight: big ? 260 : 60, alignment: .leading)
        .task(id: big) {
            let url = url, pixels = big ? 800 : 400
            image = await Task.detached {
                CGImageSourceCreateWithURL(url as CFURL, nil).flatMap {
                    CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
                                                                kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
                }
            }.value
        }
        .accessibilityLabel("Bild")
    }
}

@MainActor private enum AppIcons {
    private static var cache: [String: NSImage] = [:]
    /// Woher es kam; bei Dateien sagt deren eigenes Symbol mehr als das des Finders.
    static func icon(_ clip: Clip) -> NSImage? {
        if clip.kind == .files, let path = clip.text.split(separator: "\n").first.map(String.init), FileManager.default.fileExists(atPath: path) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        guard let id = clip.app else { return nil }
        if let hit = cache[id] { return hit }
        if id == ClipStore.remote {
            let phone = NSImage(systemSymbolName: "iphone", accessibilityDescription: "iPhone")?.withSymbolConfiguration(.init(paletteColors: [.white]))
            cache[id] = phone
            return phone
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[id] = icon
        return icon
    }
}

private struct RecordingRow: View {
    let rec: Recording
    let busy: Bool
    let copy: () -> Void, regenerate: () -> Void, reveal: () -> Void

    private var running: Bool { rec.status == .recording || rec.status == .transcribing }

    var body: some View {
        let long = Preview.overflows(rec.text)
        let redo = RowAction(symbol: "arrow.clockwise", label: busy ? "Wird neu erzeugt" : "Neu erzeugen", enabled: !busy, run: regenerate)
        Row(at: rec.startedAt, detail: running ? "" : NotchTime.text(rec.duration) + (rec.usedLocal ? ", lokal" : ""), copyable: !rec.text.isEmpty, overflow: long,
            actions: [RowAction(symbol: "folder", label: "Audio zeigen", run: reveal)] + (running || rec.status == .failed ? [] : [redo]), copy: copy) {
            switch rec.status {
            case .recording: Circle().fill(NotchTone.live.color).frame(width: 8, height: 8)
            case .transcribing: NotchSpinner(tone: .neutral).frame(width: 12, height: 12)
            case .failed: Image(systemName: "exclamationmark.circle.fill").font(.system(size: 14)).foregroundStyle(NotchTone.bad.color)
            default:
                if busy { NotchSpinner(tone: .neutral).frame(width: 12, height: 12) }
                else { Image(systemName: "waveform").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.5)) }    // Orange heisst: laeuft gerade
            }
        } content: { expanded in
            VStack(alignment: .leading, spacing: 3) {
                if rec.status == .recording {
                    TimelineView(.periodic(from: rec.startedAt, by: 1)) { Text("Aufnahme läuft, " + NotchTime.text($0.date.timeIntervalSince(rec.startedAt))) }
                        .font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(NotchTone.live.color)
                }
                if let head { Text(head).font(.system(size: 13, weight: .medium)).foregroundStyle(rec.status == .failed ? NotchTone.bad.color : .white.opacity(0.7)) }
                if !rec.text.isEmpty {
                    // Beim laufenden Diktat zaehlt das zuletzt Gesagte, sonst der Anfang.
                    Preview(text: running && long && !expanded ? "… " + rec.text.suffix(80).drop { $0 != " " }.dropFirst() : rec.text, expanded: expanded)
                }
                if !note.isEmpty { Text(note).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true) }
                if rec.status == .failed {
                    Button("Nochmal versuchen", action: regenerate).buttonStyle(NotchButton(quiet: true))
                        .disabled(busy).opacity(busy ? 0.5 : 1).padding(.vertical, 2)
                }
            }
        }
    }

    private var head: String? {
        switch rec.status {
        case .recording: nil
        case .transcribing: rec.text.isEmpty ? "Wird transkribiert" : nil
        case .failed: "Fehlgeschlagen"
        case .empty: "Nichts gehört"
        case .done: nil
        }
    }
    private var note: String { [rec.gap.map { "\(Int($0)) s ohne Ton" }, rec.note].compactMap { $0 }.joined(separator: ". ") }
}

private struct IconButton: View {
    let symbol: String, label: String
    let action: () -> Void
    var hover: (Bool) -> Void = { _ in }
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(!enabled ? 0.25 : hovered ? 1 : 0.65))
                .frame(width: 26, height: 22)
                .background(.white.opacity(hovered && enabled ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0; hover($0) }
        .accessibilityLabel(label)
    }
}

/// Symbol und Text enger beieinander, Symbol etwas kleiner.
private struct Tight: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon.imageScale(.small); configuration.title }
    }
}
