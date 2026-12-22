// Draws the app icon and writes it as an iconset. To remake Resources/AppIcon.icns:
//   swiftc tools/make-icon.swift -o /tmp/make-icon && /tmp/make-icon /tmp/AppIcon.iconset
//   iconutil -c icns /tmp/AppIcon.iconset -o Resources/AppIcon.icns
import AppKit

func rgb(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: 1)
}

func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}

func fill(_ path: NSBezierPath, _ top: Int, _ bottom: Int) {
    NSGradient(starting: rgb(bottom), ending: rgb(top))!.draw(in: path, angle: 90)
}

/// Drawn on a 1024 point canvas.
func draw() {
    fill(box(100, 100, 824, 824, 185), 0x3d5170, 0x1b2433)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
    shadow.shadowBlurRadius = 36
    shadow.shadowOffset = NSSize(width: 0, height: -20)
    shadow.set()
    rgb(0xc8352b).setFill()
    box(212, 270, 600, 320, 46).fill()
    NSGraphicsContext.restoreGraphicsState()

    // Handle
    let handle = box(377, 610, 270, 150, 62)
    handle.lineWidth = 46
    rgb(0xd5dbe3).setStroke()
    handle.stroke()

    fill(box(212, 270, 600, 240, 40), 0xe04a3a, 0xb72a24)   // body
    fill(box(188, 500, 648, 150, 44), 0xff6b55, 0xe0473a)   // lid
    rgb(0x8d1f1c).setFill()
    NSRect(x: 212, y: 494, width: 600, height: 10).fill()   // seam

    for x in [300.0, 664.0] {                                // latches
        fill(box(x, 438, 60, 116, 16), 0xf2f4f7, 0xaab4c2)
        rgb(0x6f7a89).setFill()
        box(x + 16, 456, 28, 30, 7).fill()
    }
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let t = NSAffineTransform()
        t.scale(by: CGFloat(pixels) / 1024)
        t.concat()
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    }
}
