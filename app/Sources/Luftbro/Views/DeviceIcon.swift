import AppKit
import SwiftUI

extension DeviceKind {
    /// How a device is played, as its icon: AirPlay's or Cast's mark, or a Mac.
    @MainActor var icon: Image {
        switch self {
        case .airplay, .simulated: Image(systemName: "airplayvideo")
        case .cast: Image(nsImage: Self.castMark)
        case .local: Image(systemName: "laptopcomputer")
        }
    }

    /// The Cast mark: a screen with waves in its lower left corner. SF Symbols
    /// has none; drawn as a template, so it takes the text's colour like they do.
    @MainActor private static let castMark: NSImage = {
        let image = NSImage(size: NSSize(width: 16, height: 12.5), flipped: false) { rect in
            // Drawn on an 18 × 14 grid.
            NSAffineTransform(transform: AffineTransform(scale: rect.width / 18)).concat()
            NSColor.black.set()
            let line: CGFloat = 1.4
            let corner = NSPoint(x: 1, y: 0.8)
            let screen = NSBezierPath()
            screen.lineWidth = line
            screen.lineCapStyle = .round
            screen.move(to: NSPoint(x: 1.7, y: 10.2))
            screen.line(to: NSPoint(x: 1.7, y: 11.6))
            screen.appendArc(withCenter: NSPoint(x: 3.2, y: 11.6), radius: 1.5, startAngle: 180, endAngle: 90, clockwise: true)
            screen.appendArc(withCenter: NSPoint(x: 14.8, y: 11.6), radius: 1.5, startAngle: 90, endAngle: 0, clockwise: true)
            screen.appendArc(withCenter: NSPoint(x: 14.8, y: 3), radius: 1.5, startAngle: 0, endAngle: -90, clockwise: true)
            screen.line(to: NSPoint(x: 11.2, y: 1.5))
            screen.stroke()
            for radius in [4.2, 7.2] as [CGFloat] {
                let wave = NSBezierPath()
                wave.lineWidth = line
                wave.lineCapStyle = .round
                wave.appendArc(withCenter: corner, radius: radius, startAngle: 4, endAngle: 86)
                wave.stroke()
            }
            let dot = NSBezierPath()
            dot.move(to: corner)
            dot.appendArc(withCenter: corner, radius: 1.9, startAngle: 0, endAngle: 90)
            dot.close()
            dot.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Google Cast"
        return image
    }()
}

extension Device {
    /// A menu row's text: the name, and what is worth knowing before picking
    /// it. The icon beside it says AirPlay or Cast.
    var menuTitle: String {
        var parts: [String] = []
        switch reachability {
        case .online: break
        case .notResponding: parts.append("not responding")
        case .offline: parts.append("offline")
        }
        if needsPairing { parts.append("needs pairing") }
        if !showsSubtitles { parts.append("no subtitles") }
        return parts.isEmpty ? displayName : displayName + " — " + parts.joined(separator: " · ")
    }
}
