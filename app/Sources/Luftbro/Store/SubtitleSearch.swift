import SwiftUI

/// Find Subtitles Online: the search window's state. Everything it sends goes
/// through the backend (opensubs.py), and only on a click: opening the window
/// signed out sends nothing, and signed in it searches in the usual language.
@MainActor @Observable
final class SubtitleSearch: Identifiable {
    enum Step { case checking, signIn, results }

    let path: String
    let title: String
    /// For the film that plays: a pick restarts the stream where it is.
    let inPlayer: Bool
    var step = Step.checking
    var busy = false
    var error: String?
    var account: OnlineSubtitleAccount?
    var results: [OnlineSubtitle]?
    var language: String
    /// The result being downloaded.
    var downloading: Int?

    var username = UserDefaults.standard.string(forKey: SubtitleSearch.usernameKey) ?? ""
    var password = ""

    @ObservationIgnored private unowned let model: AppModel
    @ObservationIgnored private var searchSeq = 0

    static let usernameKey = "openSubtitlesUsername"
    private static let languageKey = "openSubtitlesLanguage"

    init(model: AppModel, probe: ProbeResult, inPlayer: Bool) {
        self.model = model
        path = probe.path
        title = Fmt.name(probe.displayName, probe.nameInfo).title
        self.inPlayer = inPlayer
        language = Self.startLanguage()
    }

    // MARK: Languages

    /// OpenSubtitles' codes, by their names on this Mac.
    static let languages: [(code: String, name: String)] = [
        "ar", "bg", "bn", "bs", "ca", "cs", "da", "de", "el", "en", "es", "et", "eu", "fa", "fi", "fr", "gl", "he",
        "hi", "hr", "hu", "id", "is", "it", "ja", "ka", "ko", "lt", "lv", "mk", "ml", "ms", "no", "nl", "pl", "pt-br",
        "pt-pt", "ro", "ru", "sk", "sl", "sq", "sr", "sv", "ta", "te", "th", "tr", "uk", "ur", "vi", "zh-cn", "zh-tw",
    ].map { ($0, name($0)) }.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }

    static func name(_ code: String) -> String {
        let id = ["zh-cn": "zh-Hans", "zh-tw": "zh-Hant", "pt-br": "pt-BR", "pt-pt": "pt-PT"][code] ?? code
        let name = Locale.current.localizedString(forIdentifier: id) ?? code
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// Picked here last, else the language of the subtitles picked last, else the Mac's.
    private static func startLanguage() -> String {
        if let saved = UserDefaults.standard.string(forKey: languageKey), known(saved) != nil { return saved }
        return known(SubtitleMemory.language(SubtitleMemory.saved.track?.lang))
            ?? known(Locale.preferredLanguages.first?.lowercased())
            ?? known(SubtitleMemory.language(Locale.preferredLanguages.first)) ?? "en"
    }

    private static func known(_ code: String?) -> String? {
        guard let code else { return nil }
        let theirs = ["nb": "no", "nn": "no", "pt": "pt-pt", "zh": "zh-cn", "zh-hans": "zh-cn", "zh-hant": "zh-tw"][code] ?? code
        return languages.contains { $0.code == theirs } ? theirs : nil
    }

    // MARK: Steps

    /// When the window opens: on with the saved sign-in, if there is one.
    func begin() async {
        account = try? await model.backend.onlineSubtitleAccount()
        if account?.signedIn == true { await search(); return }
        if !model.isMock, !username.isEmpty, let saved = Keychain.password(for: username) {
            await signIn(password: saved, remember: false)
        } else {
            step = .signIn
        }
    }

    func signIn() async {
        await signIn(password: password, remember: true)
    }

    private func signIn(password: String, remember: Bool) async {
        let name = username.trimmingCharacters(in: .whitespaces)
        guard !busy, !name.isEmpty, !password.isEmpty else { return }
        busy = true
        error = nil
        do {
            let r = try await model.backend.onlineSubtitleSignIn(username: name, password: password)
            busy = false
            guard r.ok == true, r.signedIn == true else {
                // A saved password that stopped working isn't tried again.
                if !remember, r.reason == "sign_in" { Keychain.remove(name) }
                error = r.error ?? "Couldn’t sign in."
                step = .signIn
                return
            }
            account = r
            if !model.isMock { UserDefaults.standard.set(name, forKey: Self.usernameKey) }
            if remember, !model.isMock { Keychain.save(password, for: name) }
            self.password = ""
            await search()
        } catch {
            busy = false
            self.error = error.localizedDescription
            step = .signIn
        }
    }

    func signOut() async {
        if !model.isMock { Keychain.remove(username) }
        searchSeq += 1
        results = nil
        error = nil
        step = .signIn
        account = try? await model.backend.onlineSubtitleSignOut()
    }

    func pickLanguage(_ code: String) {
        guard code != language else { return }
        language = code
        UserDefaults.standard.set(code, forKey: Self.languageKey)
        Task { await search() }
    }

    func search() async {
        step = .results
        error = nil
        results = nil
        searchSeq += 1
        let seq = searchSeq
        do {
            let r = try await model.backend.onlineSubtitleSearch(path: path, languages: [language])
            guard seq == searchSeq else { return }
            if r.ok == true { results = r.results ?? [] } else { failed(r.error, reason: r.reason) }
        } catch {
            if seq == searchSeq { failed(error.localizedDescription, reason: nil) }
        }
    }

    func download(_ s: OnlineSubtitle) async {
        guard downloading == nil else { return }
        downloading = s.fileId
        error = nil
        defer { downloading = nil }
        do {
            let r = try await model.backend.onlineSubtitleDownload(path: path, s)
            guard r.ok == true, let id = r.subtitle else {
                if let left = r.remaining { account?.remaining = left }
                failed(r.error, reason: r.reason)
                return
            }
            await model.useDownloadedSubtitle(id, path: path, inPlayer: inPlayer)
            model.subtitleSearch = nil
        } catch {
            failed(error.localizedDescription, reason: nil)
        }
    }

    private func failed(_ message: String?, reason: String?) {
        error = message ?? "Something went wrong."
        if reason == "sign_in" { step = .signIn }
    }
}

extension AppModel {
    /// The film Find Subtitles Online is for: what the player shows, else the loaded file.
    private var subtitleSearchTarget: ProbeResult? { showsPlayer ? sessionTracks : probe }

    var canSearchSubtitles: Bool {
        subtitleSearchOffered && subtitleSearch == nil && subtitleSearchTarget != nil && pairingDeviceID == nil
            && (!showsPlayer || canControl)
    }

    func findSubtitlesOnline() {
        guard canSearchSubtitles, let p = subtitleSearchTarget else { return }
        subtitleSearch = SubtitleSearch(model: self, probe: p, inPlayer: showsPlayer)
    }

    /// Once, when the backend is up: whether this build can search at all.
    func checkSubtitleSearch() async {
        subtitleSearchOffered = (try? await backend.onlineSubtitleAccount())?.available == true
    }

    /// A downloaded file joined the film's tracks: read them again and switch to it.
    func useDownloadedSubtitle(_ id: Int, path: String, inPlayer: Bool) async {
        guard let p = try? await backend.peek(path: path), let t = p.subtitleTracks.first(where: { $0.id == id }) else { return }
        if probe?.path == path { probe = p }
        if sessionProbe?.path == path { sessionProbe = p }
        let playing = inPlayer && live?.session?.file?.path == path && canControl
        guard playing || probe?.path == path else { return }
        // Its timing is its own: a delay set for other subtitles doesn't fit it.
        SubtitleMemory.saved.pick(t)
        if playing {
            switchTracks(subtitle: id, subtitleDelay: 0, subtitleScale: 1)
        } else {
            subtitleID = id
            subtitleDelay = 0
            subtitleScale = 1
        }
        Self.rememberSubtitleTiming(delay: 0, scale: 1, for: path)
        showSubtitleSyncNote("Subtitles added. Early or late? Click Fix timing",
                             symbol: "captions.bubble", inPlayer: playing, seconds: 8)
    }
}
