import AppKit

/// About Luftbro: the standard panel, with links and what Luftbro is built on.
@MainActor
enum About {
    static let website = URL(string: "https://luftbro.github.io/luftbro/")!
    static let source = URL(string: "https://github.com/luftbro/luftbro")!
    static let issues = URL(string: "https://github.com/luftbro/luftbro/issues")!

    /// The notices inside the app, else (a development build) the ones online.
    static var notices: URL {
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("licenses/THIRD_PARTY_NOTICES.md")
        if let bundled, FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        return source.appendingPathComponent("blob/main/THIRD_PARTY_NOTICES.md")
    }

    static func show() {
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        centred.paragraphSpacing = 6
        let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .paragraphStyle: centred,
                                                   .foregroundColor: NSColor.labelColor]
        let text = NSMutableAttributedString(string: "Plays the videos on your Mac on your TV.\n", attributes: base)
        func link(_ title: String, _ url: URL) {
            text.append(NSAttributedString(string: title, attributes: base.merging([.link: url]) { $1 }))
        }
        func plain(_ s: String) { text.append(NSAttributedString(string: s, attributes: base)) }
        link("Website", website); plain("  ·  "); link("Source Code", source); plain("  ·  "); link("Report a Problem", issues)
        plain("\nBuilt with FFmpeg (LGPL 2.1), pyatv, PyChromecast and Python.\n")
        link("Acknowledgements and Licences", notices)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: text,
            NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): "© 2026 Jan Andersson. MIT License.",
        ])
    }
}
