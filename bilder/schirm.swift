import AppKit
let d = CGVirtualDisplayDescriptor(); d.queue = .main; d.name = "Bilder"; d.maxPixelsWide = 2880; d.maxPixelsHigh = 1800; d.sizeInMillimeters = CGSize(width: 330, height: 206); d.productID = 1; d.vendorID = 1; d.serialNum = 1
let v = CGVirtualDisplay(descriptor: d)!, s = CGVirtualDisplaySettings()
s.hiDPI = 1; s.modes = [CGVirtualDisplayMode(width: 1440, height: 900, refreshRate: 60)!]
print("angelegt", v.apply(s), v.displayID)
DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
    let old = CGMainDisplayID(); var c: CGDisplayConfigRef?
    CGBeginDisplayConfiguration(&c); CGConfigureDisplayOrigin(c, v.displayID, 0, 0); CGConfigureDisplayOrigin(c, old, 1440, 0)
    print("Hauptschirm", CGCompleteDisplayConfiguration(c, .forSession).rawValue, CGMainDisplayID() == v.displayID, CGDisplayCopyDisplayMode(v.displayID).map { "\($0.width) pt, \($0.pixelWidth) px" } ?? "?"); fflush(stdout)
}
RunLoop.main.run()
