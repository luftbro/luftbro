import AppKit
import SwiftUI

/// Luftbro's own look, from the icon: a dark room at night lit only by a
/// screen's warm glow (amber to rose). The backdrop shows where there is no film
/// (nothing loaded yet, starting) and in the disk image; a loaded film's own
/// backdrop takes its place (Ambience). The accent is the same for every film.
@MainActor
enum Brand {
    /// The icon's screen, top and bottom.
    static let amber = NSColor(srgbRed: 0.91, green: 0.59, blue: 0.29, alpha: 1)
    static let rose = NSColor(srgbRed: 0.76, green: 0.44, blue: 0.54, alpha: 1)
    /// The room.
    static let night = NSColor(srgbRed: 0.06, green: 0.10, blue: 0.22, alpha: 1)

    /// The accent, as on the website: teal, which no status uses (green, orange
    /// and red say how playback is doing).
    static let accent = NSColor(srgbRed: 0.56, green: 0.83, blue: 0.82, alpha: 1)
    static let tint = Color(nsColor: accent)
    /// Text and symbols on the accent: white would be too faint on it.
    static let ink = Color(nsColor: NSColor(srgbRed: 0.04, green: 0.10, blue: 0.12, alpha: 1))
    /// The Touch Bar's: its button titles are always white.
    static let deepAccent = NSColor(srgbRed: 0.16, green: 0.42, blue: 0.43, alpha: 1)

    /// The window's look with no film: the room, lit from the top.
    static let look = Ambience.Look(backdrop: backdrop)

    /// Small on purpose, like Ambience's washes: drawn scaled up, it is all
    /// soft gradients anyway.
    private static let backdrop: NSImage = {
        let size = NSSize(width: 48, height: 64)
        return NSImage(size: size, flipped: false) { rect in
            night.setFill()
            rect.fill()
            // The screen's light from above, warm in the middle. Strong: the
            // window veils its backdrop for the text on it (AmbientBackdrop).
            let glow = NSGradient(colors: [amber, rose.withAlphaComponent(0.8), night.withAlphaComponent(0)],
                                  atLocations: [0, 0.4, 1], colorSpace: .sRGB)!
            glow.draw(fromCenter: NSPoint(x: rect.midX, y: rect.maxY + 4), radius: 0,
                      toCenter: NSPoint(x: rect.midX, y: rect.maxY + 4), radius: rect.height * 0.95, options: [])
            return true
        }
    }()
}
