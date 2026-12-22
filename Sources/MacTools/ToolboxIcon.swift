import AppKit

/// The menu bar icon: a toolbox, with a phone beside it while the headphones
/// are in call mode. A template image, so it follows the menu bar's colour.
func menuBarIcon(callMode: Bool, description: String) -> NSImage {
    let phone = callMode ? NSImage(systemSymbolName: "phone.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold)) : nil
    let width = 19 + (phone.map { $0.size.width + 3 } ?? 0)
    let image = NSImage(size: NSSize(width: width, height: 18), flipped: false) { _ in
        NSColor.black.set()
        let handle = NSBezierPath(roundedRect: NSRect(x: 6, y: 11, width: 7, height: 4.5), xRadius: 2, yRadius: 2)
        handle.lineWidth = 1.6
        handle.stroke()
        // The lid, then the body, with the gap between them as the seam.
        NSBezierPath(roundedRect: NSRect(x: 1, y: 8.5, width: 17, height: 4.5), xRadius: 1.8, yRadius: 1.8).fill()
        NSBezierPath(roundedRect: NSRect(x: 2, y: 2, width: 15, height: 5.5), xRadius: 1.5, yRadius: 1.5).fill()
        // The latch, joining the two.
        NSBezierPath(roundedRect: NSRect(x: 7.5, y: 5.5, width: 4, height: 4.5), xRadius: 1, yRadius: 1).fill()
        NSGraphicsContext.current?.compositingOperation = .clear
        NSBezierPath(rect: NSRect(x: 8.75, y: 6.75, width: 1.5, height: 2)).fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        phone?.draw(in: NSRect(x: 22, y: (18 - (phone?.size.height ?? 0)) / 2,
                               width: phone?.size.width ?? 0, height: phone?.size.height ?? 0))
        return true
    }
    image.isTemplate = true
    image.accessibilityDescription = description
    return image
}
