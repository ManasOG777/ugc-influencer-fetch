import AppKit

// Renders the app icon into an .iconset folder (argument 1).
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let r = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let bg = NSBezierPath(roundedRect: r, xRadius: r.width * 0.225, yRadius: r.width * 0.225)
    NSGradient(colors: [NSColor(calibratedRed: 0.36, green: 0.32, blue: 0.96, alpha: 1),
                        NSColor(calibratedRed: 0.96, green: 0.38, blue: 0.62, alpha: 1)])!.draw(in: bg, angle: -60)

    let pill = NSRect(x: s * 0.2, y: s * 0.52, width: s * 0.6, height: s * 0.17)
    NSColor.black.setFill()
    NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()

    let a = pill.height * 0.6
    let art = NSRect(x: pill.minX + pill.height * 0.22, y: pill.midY - a / 2, width: a, height: a)
    NSColor(calibratedRed: 1, green: 0.62, blue: 0.22, alpha: 1).setFill()
    NSBezierPath(roundedRect: art, xRadius: a * 0.25, yRadius: a * 0.25).fill()

    NSColor(calibratedRed: 0.3, green: 0.92, blue: 0.5, alpha: 1).setFill()
    let heights: [CGFloat] = [0.35, 0.65, 0.45, 0.55]
    let bw = pill.height * 0.1
    for i in 0..<4 {
        let bh = pill.height * heights[i]
        let x = pill.maxX - pill.height * 0.32 - CGFloat(3 - i) * bw * 1.8 - bw
        NSBezierPath(roundedRect: NSRect(x: x, y: pill.midY - bh / 2, width: bw, height: bh),
                     xRadius: bw / 2, yRadius: bw / 2).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, px) in sizes {
    try render(px).write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
