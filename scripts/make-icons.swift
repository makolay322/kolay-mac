// Draws the Kolay family icons: flat pastel tile, bold geometric glyph, plum accent.
// Usage: swift scripts/make-icons.swift <output directory>
import AppKit

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

let plum = color(0x3F1D40)

/// Coordinates below are on a 512 canvas with the origin at the top left.
func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ fill: NSColor) {
    fill.setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill()
}

let icons: [(name: String, tile: Int, ink: Int, draw: (NSColor, NSColor) -> Void)] = [
    ("display", 0xF2C879, 0x6B3E0C, { ink, tile in
        box(96, 112, 320, 224, 36, ink)
        box(130, 146, 252, 156, 14, tile)
        box(232, 336, 48, 40, 0, ink)
        box(168, 372, 176, 36, 18, ink)
        plum.setFill()
        let sun = NSBezierPath(ovalIn: NSRect(x: 206, y: 174, width: 100, height: 100))
        sun.fill()
    }),
    ("mouse", 0xA8D8A0, 0x1F5A2A, { ink, tile in
        box(144, 80, 224, 352, 112, ink)
        box(178, 114, 156, 284, 78, tile)
        box(232, 144, 48, 104, 24, plum)
    }),
    ("snap", 0xA9C4F5, 0x1C3D7A, { ink, tile in
        box(80, 112, 164, 288, 34, ink)
        box(268, 112, 164, 288, 34, plum)
        box(114, 146, 96, 220, 12, tile)
    }),
    ("eq", 0xF3B0A0, 0x7A2A1C, { ink, _ in
        for x: CGFloat in [132, 236, 340] { box(x, 96, 40, 320, 20, ink) }
        box(104, 160, 96, 56, 28, ink)
        box(208, 292, 96, 56, 28, plum)
        box(312, 208, 96, 56, 28, ink)
    }),
]

// The app itself: an arch and a bowl hooked into each other, each with its dot.
let app: (name: String, tile: Int, ink: Int, draw: (NSColor, NSColor) -> Void) = ("mac", 0xF6E3D3, 0x3F1D40, { ink, _ in
    let accent = color(0xA8481F)
    for (x, start, fill) in [(CGFloat(204), CGFloat(180), ink), (308, 0, accent)] {
        let half = NSBezierPath()
        half.appendArc(withCenter: NSPoint(x: x, y: 256), radius: 104, startAngle: start, endAngle: start + 180)
        half.lineWidth = 72
        fill.setStroke()
        half.stroke()
    }
    box(168, 334, 72, 72, 36, accent)
    box(272, 106, 72, 72, 36, ink)
})

let output = URL(fileURLWithPath: CommandLine.arguments[1])

func render(_ icon: (name: String, tile: Int, ink: Int, draw: (NSColor, NSColor) -> Void), _ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = context
    let cg = context.cgContext
    let scale = CGFloat(pixels) / 512
    cg.translateBy(x: 0, y: CGFloat(pixels))
    cg.scaleBy(x: scale, y: -scale)
    // macOS icons keep a margin around the tile.
    cg.translateBy(x: 50, y: 50)
    cg.scaleBy(x: 412.0 / 512, y: 412.0 / 512)
    box(0, 0, 512, 512, 114, color(icon.tile))
    icon.draw(color(icon.ink), color(icon.tile))
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

for icon in icons + [app] {
    let set = output.appendingPathComponent("\(icon.name).iconset")
    try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    for size in [16, 32, 128, 256, 512] {
        try render(icon, size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
        try render(icon, size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
    }
    try render(icon, 256).write(to: output.appendingPathComponent("\(icon.name).png"))
}
