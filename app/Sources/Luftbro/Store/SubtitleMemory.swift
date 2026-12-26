import Foundation

/// The subtitles last picked in a menu, for whatever is opened next: a file
/// without choices of its own (its history, its series) starts with a track in
/// the same language. Only a pick counts, not a track a file starts with.
struct SubtitleMemory: Codable, Equatable {
    var track: SubtitleTrack?
    var off = false             // Off was picked last; the track stays known

    /// The track picked in a file, or Off (nil).
    mutating func pick(_ t: SubtitleTrack?) {
        if let t { track = t }
        off = t == nil
    }

    /// The track to start with; nil: leave the file's own default.
    func suggestion(in tracks: [SubtitleTrack]) -> SubtitleTrack? {
        off ? nil : match(in: tracks)
    }

    /// The track closest to the remembered one, in the same language. A forced
    /// track shows only the foreign lines, so it never stands in for full
    /// subtitles, nor the other way round. A file's only full track also
    /// matches when nothing says its language ("Film.srt").
    func match(in tracks: [SubtitleTrack]) -> SubtitleTrack? {
        guard let old = track else { return nil }
        let forced = Fmt.isForced(old), language = Self.language(old.lang)
        let same = tracks.filter { Fmt.isForced($0) == forced }
        if !forced, same.count == 1, Self.language(same[0].lang) == nil { return same[0] }
        func score(_ t: SubtitleTrack) -> Int {
            (t.burnsIn ? 0 : 8)         // burning in re-encodes the video
                + (Fmt.isSDH(t.title) == Fmt.isSDH(old.title) ? 4 : 0)
                + ((t.title ?? "").lowercased() == (old.title ?? "").lowercased() ? 2 : 0)
                + (t.codec == old.codec ? 1 : 0)
        }
        // Highest score wins; the earlier track on a tie.
        return same.filter { Self.language($0.lang) == language }
            .enumerated().max { (score($0.element), -$0.offset) < (score($1.element), -$1.offset) }?.element
    }

    /// One code per language: a container says "eng", a file name "en"; nil if unknown.
    static func language(_ code: String?) -> String? {
        guard let code = code?.trimmingCharacters(in: .whitespaces).lowercased(), !code.isEmpty, code != "und"
        else { return nil }
        let base = String(code.prefix { $0 != "-" && $0 != "_" })
        return bibliographic[base] ?? Locale.LanguageCode(base).identifier(.alpha2) ?? base
    }

    /// ISO 639-2/B codes, which Matroska uses and Foundation may not map.
    private static let bibliographic = [
        "alb": "sq", "arm": "hy", "baq": "eu", "bur": "my", "chi": "zh", "cze": "cs", "dut": "nl", "fre": "fr",
        "geo": "ka", "ger": "de", "gre": "el", "ice": "is", "mac": "mk", "may": "ms", "per": "fa", "rum": "ro",
        "slo": "sk", "tib": "bo", "wel": "cy",
    ]

    private static let key = "subtitleMemory"

    static var saved: SubtitleMemory {
        get {
            UserDefaults.standard.data(forKey: key)
                .flatMap { try? JSONDecoder().decode(SubtitleMemory.self, from: $0) } ?? SubtitleMemory()
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }
}

extension AppModel {
    /// A pick in the subtitle menu (0: Off), before or while playing.
    func pickSubtitle(_ id: Int, in p: ProbeResult, playing: Bool) {
        SubtitleMemory.saved.pick(p.subtitleTracks.first { $0.id == id })
        if playing { switchTracks(subtitle: id) } else { subtitleID = id }
    }

    /// Whether a file had subtitles to start with, so that Off there is a choice.
    static func offersSubtitles(_ p: ProbeResult) -> Bool {
        (p.defaultSubtitle ?? 0) != 0 || SubtitleMemory.saved.match(in: p.subtitleTracks) != nil
    }

    /// When a file is opened without choices of its own. After Off, a file's
    /// default (a forced track, for the foreign lines) still shows.
    func applySubtitleMemory(to p: ProbeResult) {
        if let t = SubtitleMemory.saved.suggestion(in: p.subtitleTracks) { subtitleID = t.id }
    }
}
