import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// The picture's mood for the remote: a soft wash of the poster frame behind
/// it. Made once per image on a tiny copy
/// (a millisecond or two) and drawn as a plain image — no live blur, which
/// would redraw the whole window every frame (see docs/DESIGN.md).
@MainActor
enum Ambience {
    struct Look {
        let backdrop: NSImage
    }

    private final class Box { let look: Look?; init(_ look: Look?) { self.look = look } }
    // Each cache is keyed by the picture itself, which the cache then keeps
    // alive: without limits every thumbnail ever looked at would stay in memory.
    // Sized to what is on screen: a look per file, a scene per five minutes of
    // the film, one score list per palette (the file on screen and a few
    // recent ones).
    private static let cache = limited(NSCache<NSImage, Box>(), 32)
    private static let scenes = limited(NSCache<NSImage, NSImage>(), 32)
    private final class Scores { let values: [Double]; init(_ v: [Double]) { values = v } }
    private static let scores = limited(NSCache<NSImage, Scores>(), 8)

    private static func limited<K, V>(_ cache: NSCache<K, V>, _ count: Int) -> NSCache<K, V> {
        cache.countLimit = count
        return cache
    }
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let width: CGFloat = 48

    static func look(for image: NSImage?) -> Look? {
        guard let image else { return nil }
        if let hit = cache.object(forKey: image) { return hit.look }
        let look = make(image)
        cache.setObject(Box(look), forKey: image)
        return look
    }

    /// A frame softened into light and colour, no shapes: sharper, it reads as
    /// a smudge behind the title rather than as a picture.
    static func scene(for image: NSImage?) -> NSImage? {
        guard let image else { return nil }
        if let hit = scenes.object(forKey: image) { return hit }
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let input = standardShape(CIImage(cgImage: cg))
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = input.clampedToExtent()
        blur.radius = Float(input.extent.width / 30)
        guard let out = blur.outputImage?.cropped(to: input.extent),
              let soft = context.createCGImage(out, from: input.extent) else { return nil }
        let scene = NSImage(cgImage: soft, size: NSSize(width: input.extent.width, height: input.extent.height))
        scenes.setObject(scene, forKey: image)
        return scene
    }

    /// The middle 16:9 of a frame. Films are 2.39:1, 1.85:1 or 16:9; each
    /// filled into the same backdrop at its own scale, changing title (or
    /// scene) would zoom the background in and out; this way it only fades.
    private static func standardShape(_ image: CIImage) -> CIImage {
        let e = image.extent, target: CGFloat = 16.0 / 9.0
        var r = e
        if e.width / e.height > target {
            r.size.width = (e.height * target).rounded()
            r.origin.x = (e.midX - r.width / 2).rounded()
        } else {
            r.size.height = (e.width / target).rounded()
            r.origin.y = (e.midY - r.height / 2).rounded()
        }
        return image.cropped(to: r).transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
    }

    /// How well each thumbnail would read as a backdrop, from the palette (one
    /// pixel per thumbnail): lit and colourful beats black titles and night sky.
    static func frameScores(_ palette: NSImage?) -> [Double] {
        guard let palette else { return [] }
        if let hit = scores.object(forKey: palette) { return hit.values }
        guard let cg = palette.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        let w = cg.width
        var px = [UInt8](repeating: 0, count: w * 4)
        guard let ctx = CGContext(data: &px, width: w, height: 1, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: 1))
        let values = (0..<w).map { i -> Double in
            let r = Double(px[i * 4]) / 255, g = Double(px[i * 4 + 1]) / 255, b = Double(px[i * 4 + 2]) / 255
            let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let chroma = max(r, g, b) - min(r, g, b)
            return chroma - 2 * abs(luma - 0.45)
        }
        scores.setObject(Scores(values), forKey: palette)
        return values
    }

    private static func make(_ image: NSImage) -> Look? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let raw = CIImage(cgImage: cg)
        guard raw.extent.width > 0, raw.extent.height > 0 else { return nil }
        let input = raw.extent.height < 8 ? raw : standardShape(raw)     // a palette strip stays as it is
        // A 1-pixel-high palette strip is stretched into a band first.
        let sx = width / input.extent.width
        let sy = max(sx, 24 / input.extent.height)
        let small = input.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        let extent = small.extent.integral

        let blur = CIFilter.gaussianBlur()
        blur.inputImage = small.clampedToExtent()
        blur.radius = 5
        let color = CIFilter.colorControls()
        color.inputImage = blur.outputImage
        color.saturation = 1.3
        guard let out = color.outputImage?.cropped(to: extent),
              let backdrop = context.createCGImage(out, from: extent) else { return nil }
        return Look(backdrop: NSImage(cgImage: backdrop, size: NSSize(width: extent.width, height: extent.height)))
    }

}

extension AppModel {
    /// Where the now card's poster frame is taken: the session's start (a
    /// resume point) or the ready file's resume point, else 10 % in.
    var heroPosterAt: Double? {
        if showsPlayer {
            let duration = max(1, live?.session?.file?.durationS ?? live?.playback?.duration ?? 1)
            let start = live?.session?.startPosition ?? 0
            return start > 0 ? start : duration * 0.1
        }
        guard let probe, thumbs.path == probe.path else { return nil }
        return resumeEntry?.resumePosition ?? max(1, probe.durationS ?? 1) * 0.1
    }

    /// The now card's picture: what the backend chose for the file on screen
    /// (cover art, the title card, its best-looking frame), else the frame at
    /// `heroPosterAt` until that choice arrives. `thumbs` follows the file on
    /// screen, so its poster is always this file's.
    var heroPoster: NSImage? {
        guard showsPlayer || (probe != nil && thumbs.path == probe?.path) else { return nil }
        return thumbs.poster ?? heroPosterAt.flatMap { thumbs.image(at: $0) }
    }

    /// The scene behind the remote: not the poster's frame (an echo of the
    /// tile) but the best-lit, most colourful frame of the five minutes where
    /// the film was first shown (of the first tenth near the start, where
    /// titles and black openings are). Chosen once per file and kept, so the
    /// window's colours stay put while it plays, from Resume on.
    var backdropSceneAt: Double? {
        let duration: Double, position: Double
        if showsPlayer {
            duration = max(1, live?.session?.file?.durationS ?? live?.playback?.duration ?? 1)
            position = displayPosition ?? live?.session?.startPosition ?? 0
        } else {
            guard let probe, thumbs.path == probe.path else { return nil }
            duration = max(1, probe.durationS ?? 1)
            position = resumeEntry?.resumePosition ?? duration * 0.05
        }
        let at: Double
        if let path = currentPath, let anchor = backdropAnchor, anchor.path == path {
            at = anchor.at
        } else {
            at = position
            if let path = currentPath { backdropAnchor = (path, position) }
        }
        let step = 300.0
        var from = (at / step).rounded(.down) * step, to = from + step
        if at < 600 { from = 0; to = max(to, duration * 0.12) }
        let scores = Ambience.frameScores(thumbs.palette)
        if let interval = thumbs.info?.intervalS, interval > 0, !scores.isEmpty {
            let first = min(scores.count - 1, Int(from / interval))
            let last = min(scores.count - 1, Int(to / interval))
            if let best = (first...last).max(by: { scores[$0] < scores[$1] }) {
                return (Double(best) + 0.5) * interval
            }
        }
        return min(max(30, from), max(30, duration - 60))
    }

    private var backdropFrame: NSImage? {
        guard showsPlayer || probe != nil else { return launch?.frame }
        return backdropSceneAt.flatMap { thumbs.image(at: $0) } ?? launch?.frame
    }

    /// The film's palette, for the wash without a frame: this file's, or last run's while it loads.
    var washPalette: NSImage? { thumbs.palette ?? launch?.palette }

    /// The file on screen: playing, else loaded.
    private var currentPath: String? {
        showsPlayer ? live?.session?.file?.path : probe?.path
    }

    /// Last run's pictures, while they can still be this file's: before
    /// anything is loaded, or for the same file.
    private var launch: SavedLook.Pictures? {
        guard let l = launchLook else { return nil }
        if let path = currentPath, path != l.path { return nil }
        return l
    }

    /// On quit: what the next launch opens with (or nothing, with no file).
    func saveLook() {
        UserDefaults.standard.set(remoteTop, forKey: "lastRemoteTop")
        if let path = currentPath {
            SavedLook.save(SavedLook.Pictures(path: path, frame: backdropFrame, poster: heroPoster ?? launch?.poster,
                                              palette: washPalette))
        } else {
            SavedLook.clear()
        }
    }

    var backdropScene: NSImage? { Ambience.scene(for: backdropFrame) }

    /// The remote's mood: the wash from the backdrop's frame.
    var ambience: Ambience.Look? {
        // Nothing on screen: Luftbro's own dark room (Brand).
        guard showsPlayer || probe != nil || launch != nil else { return Brand.look }
        let poster = heroPoster ?? launch?.poster
        return Ambience.look(for: backdropFrame ?? poster ?? washPalette)
    }
}

/// The window's colours from the last run: the pictures behind them, saved on
/// quit and shown from the first frame of the next launch until the restored
/// file's own load (the backend and thumbnails take a second or two, and the
/// window would otherwise open grey with the colours fading in after it).
enum SavedLook {
    struct Pictures {
        let path: String
        let frame: NSImage?
        let poster: NSImage?
        let palette: NSImage?
    }

    private static var dir: URL {
        let cache = ProcessInfo.processInfo.environment["LUFTBRO_CACHE_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/luftbro")
        return cache.appendingPathComponent("look", isDirectory: true)
    }

    static func load() -> Pictures? {
        guard let path = try? String(contentsOf: dir.appendingPathComponent("path.txt"), encoding: .utf8),
              !path.isEmpty else { return nil }
        func image(_ name: String) -> NSImage? { NSImage(contentsOf: dir.appendingPathComponent(name)) }
        let p = Pictures(path: path, frame: image("frame.png"), poster: image("poster.png"), palette: image("palette.png"))
        return (p.frame ?? p.poster ?? p.palette) == nil ? nil : p
    }

    static func save(_ p: Pictures) {
        clear()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, image) in [("frame.png", p.frame), ("poster.png", p.poster), ("palette.png", p.palette)] {
            guard let image, let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: dir.appendingPathComponent(name))
        }
        try? p.path.write(to: dir.appendingPathComponent("path.txt"), atomically: true, encoding: .utf8)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: dir)
    }
}

/// The ambience image behind the remote, veiled more towards the bottom so
/// it fades into the window and never fights the text on it.
struct AmbientBackdrop: View {
    let image: NSImage?
    /// A softened frame over the top of the wash, fading out by the timeline.
    var scene: NSImage? = nil

    var body: some View {
        ZStack {
            FadingImage(image: image, gravity: .resizeAspectFill)
                .opacity(0.75)
            // Keeps text on it readable; stronger towards the bottom.
            Rectangle().fill(.background)
                .mask(LinearGradient(stops: [.init(color: .black.opacity(0.5), location: 0),
                                             .init(color: .black.opacity(0.65), location: 0.45),
                                             .init(color: .black.opacity(0.85), location: 0.75)],
                                     startPoint: .top, endPoint: .bottom))
            GeometryReader { geo in
                FadingImage(image: scene, gravity: .resizeAspectFill, duration: 1.5)
                    .frame(width: geo.size.width, height: geo.size.width * 0.62)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                                 .init(color: .black, location: 0.45),
                                                 .init(color: .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .opacity(0.2)
            }
        }
        // Fades to nothing at the bottom, so whatever the window draws below
        // (its colour differs between systems and is translucent on macOS 26)
        // continues without a seam.
        .mask(LinearGradient(stops: [.init(color: .black, location: 0.6),
                                     .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A picture filling its frame that fades to the next one in Core Animation (a
/// layer's contents with a fade transition). With SwiftUI's insert/remove
/// transitions the incoming picture briefly lays out at another size, so the
/// background would zoom in and out when browsing between titles; here a change
/// of picture can't touch any geometry.
struct FadingImage: NSViewRepresentable {
    let image: NSImage?
    var gravity: CALayerContentsGravity = .resizeAspectFill
    var duration: Double = 0.8

    final class View: NSView {
        var shown: NSImage?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }     // only a picture
    }

    func makeNSView(context: Context) -> View {
        let v = View()
        v.wantsLayer = true
        v.layer?.contentsGravity = gravity
        v.layer?.masksToBounds = true
        v.layer?.minificationFilter = .trilinear
        v.layer?.magnificationFilter = .linear
        v.shown = image
        v.layer?.contents = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        return v
    }

    func updateNSView(_ v: View, context: Context) {
        v.layer?.contentsGravity = gravity
        guard v.shown !== image, let layer = v.layer else { return }
        v.shown = image
        let fade = CATransition()
        fade.type = .fade
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(fade, forKey: "fade")
        layer.contents = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}
