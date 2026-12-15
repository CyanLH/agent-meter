// Regenerate the macOS app icon with: swift Scripts/Icon.swift
import AppKit

let catalog = URL(fileURLWithPath: "Resources/Assets.xcassets", isDirectory: true)
let set = catalog.appendingPathComponent("AppIcon.appiconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func render(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let ns = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = ns
    let g = ns.cgContext
    let scale = CGFloat(pixels) / 1024
    g.scaleBy(x: scale, y: scale)
    let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
    let tile = NSBezierPath(roundedRect: rect, xRadius: 192, yRadius: 192)
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 26 * scale, color: color(0, 0, 0.2, 0.26).cgColor)
    NSColor.white.setFill()
    tile.fill()
    g.restoreGState()
    NSGradient(colors: [color(0.23, 0.85, 1), color(0.01, 0.48, 1), color(0.08, 0.17, 0.67)])!
        .draw(in: tile, angle: -65)
    g.saveGState()
    tile.addClip()
    NSGradient(starting: color(0.1, 0.98, 1, 0.52), ending: color(0, 0.94, 1, 0))!
        .draw(in: NSRect(x: -100, y: 135, width: 1110, height: 1000), relativeCenterPosition: NSPoint(x: -0.5, y: 0.8))
    color(1, 1, 1, 0.36).setStroke()
    tile.lineWidth = 16
    tile.stroke()
    g.restoreGState()
    let center = CGPoint(x: 512, y: 448)
    func point(_ theta: CGFloat, _ radius: CGFloat) -> CGPoint {
        CGPoint(x: center.x + cos(theta * .pi / 180) * radius, y: center.y + sin(theta * .pi / 180) * radius)
    }
    func stroke(_ path: NSBezierPath, _ thickness: CGFloat, _ ink: NSColor) {
        path.lineWidth = thickness
        path.lineCapStyle = .round
        ink.setStroke()
        path.stroke()
    }
    g.setShadow(offset: .init(width: 0, height: -13 * scale), blur: 15 * scale, color: color(0.01, 0.06, 0.3, 0.30).cgColor)
    for (start, end, ink) in [(CGFloat(48), CGFloat(201), color(1,1,1,0.98)), (-21, 21, color(1,0.68,0.23))] {
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: 263, startAngle: start, endAngle: end)
        stroke(arc, 73, ink)
    }
    if pixels >= 64 {
        for angle in stride(from: 0, through: 180, by: 30) {
            let mark = NSBezierPath()
            mark.move(to: point(CGFloat(angle), 173))
            mark.line(to: point(CGFloat(angle), 191))
            stroke(mark, 13, color(1,1,1,0.83))
        }
    }
    let needle = NSBezierPath()
    needle.move(to: point(214, 50))
    needle.line(to: point(34, 186))
    stroke(needle, 43, .white)
    let pivot = NSBezierPath(ovalIn: NSRect(x: 443, y: 379, width: 138, height: 138))
    NSColor.white.setFill()
    pivot.fill()
    g.setShadow(offset: .zero, blur: 0, color: nil)
    color(0.03, 0.35, 0.93).setFill()
    NSBezierPath(ovalIn: NSRect(x: 486, y: 422, width: 52, height: 52)).fill()
    return bitmap.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "meter-\(size)-\(scale).png"
        // Drop EXIF and text metadata from the generated images before adding them to the catalog.
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: temp) }
        try render(size * scale).write(to: temp)
        let pack = Process()
        pack.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        pack.arguments = ["pngcrush", "-q", "-force", "-rem", "eXIf", "-rem", "text", "-m", "7",
                          temp.path, set.appendingPathComponent(name).path]
        try pack.run()
        pack.waitUntilExit()
        precondition(pack.terminationStatus == 0)
        images.append(["idiom": "mac", "size":"\(size)x\(size)", "scale": "\(scale)x", "filename": name])
    }
}
let info: [String: Any] = ["version": 1, "author": "xcode"]
let format: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys]
try JSONSerialization.data(withJSONObject: ["info":info], options:format).write(to:catalog.appendingPathComponent("Contents.json"))
try JSONSerialization.data(withJSONObject: ["info":info,"images":images], options:format)
    .write(to:set.appendingPathComponent("Contents.json"))
