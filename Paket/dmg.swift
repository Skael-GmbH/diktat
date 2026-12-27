// Hintergrund fuer das Fenster des DMG: swift Paket/dmg.swift Paket/dmg.png
// Hell, weil der Finder den Namen unter dem Symbol auf einem Bild immer schwarz schreibt. Die Lage der Symbole steht in Paket/dmg.DS_Store.
import AppKit
let size = NSSize(width: 560, height: 400)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1120, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = size
NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor(white: 0.965, alpha: 1).setFill(); NSRect(origin: .zero, size: size).fill()
func line(_ text: String, _ font: NSFont, _ color: NSColor, top: CGFloat) {
    let s = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]), b = s.size()
    s.draw(at: NSPoint(x: (size.width - b.width) / 2, y: size.height - top - b.height))
}
line("Doppelklick auf Diktat", .systemFont(ofSize: 27, weight: .semibold), .black, top: 38)
let amber = NSColor(red: 0.93, green: 0.45, blue: 0.10, alpha: 1); amber.setStroke()
let arrow = NSBezierPath(); arrow.lineWidth = 4.5; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
arrow.move(to: NSPoint(x: 280, y: 312)); arrow.line(to: NSPoint(x: 280, y: 272))
arrow.move(to: NSPoint(x: 267, y: 285)); arrow.line(to: NSPoint(x: 280, y: 272)); arrow.line(to: NSPoint(x: 293, y: 285)); arrow.stroke()
line("Dein Mac will Diktat nicht öffnen? Auf diktat.skael.de siehst du, wo du klickst.", .systemFont(ofSize: 12.5), NSColor(white: 0.36, alpha: 1), top: 354)
NSGraphicsContext.restoreGraphicsState()
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
