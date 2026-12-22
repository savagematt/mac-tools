import AppKit
import SwiftUI

enum Theme {
    static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
                           blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        })
    }

    static let accent = adaptive(0x257de0, 0x338ced)
    static let grew = adaptive(0xc4292b, 0xeb6263)
    static let shrank = adaptive(0x006c10, 0x53c556)
}
