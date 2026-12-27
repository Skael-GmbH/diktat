// Zeichnet Paket/Diktat.icns: swift Paket/icon.swift (nur noetig, wenn sich das Icon aendert)
import AppKit
let set = URL(fileURLWithPath: "Paket/Diktat.iconset")
try? FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for (points, scale) in [16, 32, 128, 256, 512].flatMap({ p in [(p, 1), (p, 2)] }) {
    let px = CGFloat(points * scale)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(px), pixelsHigh: Int(px), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let box = NSRect(x: px * 0.1, y: px * 0.1, width: px * 0.8, height: px * 0.8)
    NSColor(white: 0.04, alpha: 1).setFill()
    NSBezierPath(roundedRect: box, xRadius: px * 0.18, yRadius: px * 0.18).fill()
    let heights: [CGFloat] = [0.14, 0.30, 0.46, 0.24, 0.12], width = px * 0.06, gap = px * 0.045
    var x = px / 2 - (5 * width + 4 * gap) / 2
    for (i, h) in heights.enumerated() {
        (i == 2 ? NSColor(red: 1, green: 0.58, blue: 0.26, alpha: 1) : .white).setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: px / 2 - px * h / 2, width: width, height: px * h), xRadius: width / 2, yRadius: width / 2).fill()
        x += width + gap
    }
    try rep.representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
}
