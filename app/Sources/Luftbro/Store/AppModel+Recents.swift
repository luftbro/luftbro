import Foundation

/// Recent: which rows the library shows, and removing files from it.
extension AppModel {
    /// Rows shown until Show All.
    static let recentsCollapsed = 10
    /// As many as the backend keeps (history.py, MAX_ENTRIES).
    static let recentsKept = 50

    /// Watched files stay listed this long.
    private static let watchedStays = 14.0 * 86400

    /// "night train" for every episode of Night Train; nil for a film.
    static func showKey(_ info: NameInfo?) -> String? {
        guard info?.kind == "episode",
              let show = info?.show?.trimmingCharacters(in: .whitespaces).lowercased(), !show.isEmpty else { return nil }
        return show
    }

    /// Recent as the library lists it. Every file and show has one place in
    /// the window: a show has one row, where watching goes on, and none while
    /// the film at the top belongs to it. What was watched to the end drops
    /// out after two weeks.
    private var listedRecents: [HistoryEntry] {
        let top = topPath, next = libraryNext?.path, playing = nowPlayingPath
        let topShow = Self.showKey(topNameInfo)
        let shows = Dictionary(grouping: recents.filter { Self.showKey($0.nameInfo) != nil }) { Self.showKey($0.nameInfo)! }
        var seen: Set<String> = []
        var out: [HistoryEntry] = []
        for e in recents {
            var row = e
            if let show = Self.showKey(e.nameInfo) {
                guard seen.insert(show).inserted, let episodes = shows[show] else { continue }
                if let now = episodes.first(where: { $0.path == playing }) {
                    row = now           // the way back to the player
                } else {
                    guard show != topShow else { continue }
                    row = Self.whereShowGoesOn(episodes, except: removedRecents)
                }
            }
            guard row.path != top, row.path != next else { continue }
            if row.watched == true, row.path != playing,
               Date().timeIntervalSince1970 - (row.updatedAt ?? 0) > Self.watchedStays { continue }
            out.append(row)
        }
        return out
    }

    /// The episode played last, or the one after it when that was watched to
    /// the end. Episodes only opened count when none was played.
    private static func whereShowGoesOn(_ episodes: [HistoryEntry], except removed: Set<String>) -> HistoryEntry {
        let played = episodes.filter { $0.audio != nil || $0.watched == true }
        let last = (played.isEmpty ? episodes : played).max { ($0.updatedAt ?? 0) < ($1.updatedAt ?? 0) }!
        guard last.watched == true, let next = last.next, !removed.contains(next.path) else { return last }
        if let known = episodes.first(where: { $0.path == next.path }) { return known.watched == true ? last : known }
        return HistoryEntry(path: next.path, name: next.name, updatedAt: last.updatedAt, nameInfo: next.nameInfo ?? last.nameInfo)
    }

    /// The name of the film at the top of the window.
    private var topNameInfo: NameInfo? {
        guard let top = topPath else { return nil }
        if let file = live?.session?.file, file.path == top, let info = file.nameInfo { return info }
        return (probe?.path == top ? probe?.nameInfo : nil) ?? recents.first { $0.path == top }?.nameInfo
    }

    /// The listed files. What plays (while another file is at the top) keeps a
    /// row past the first ten as well: it is the way back to the player.
    var libraryRecents: [HistoryEntry] {
        let listed = listedRecents
        guard !showsAllRecents, listed.count > Self.recentsCollapsed else { return listed }
        let playing = nowPlayingPath
        return listed.prefix(Self.recentsCollapsed) + listed.dropFirst(Self.recentsCollapsed).filter { $0.path == playing }
    }

    var listedRecentsCount: Int { listedRecents.count }

    /// Show All / Show Fewer has something to do.
    var canToggleAllRecents: Bool {
        showsAllRecents ? listedRecents.count > Self.recentsCollapsed : libraryRecents.count < listedRecents.count
    }

    /// The files of the library's rows, top to bottom: Next, then Recent
    /// (what plays on top until it is listed).
    var libraryRows: [String] {
        var rows = libraryRecents.map(\.path)
        if let playing = nowPlayingPath, playing != topPath, playing != libraryNext?.path, !rows.contains(playing) {
            rows.insert(playing, at: 0)
        }
        if let next = libraryNext { rows.insert(next.path, at: 0) }
        return rows
    }

    // MARK: - Removing

    /// What a row stands for: the file, or every episode of its show in the
    /// history. Removing only the latest would bring up the one before it.
    private func entries(for path: String) -> [HistoryEntry] {
        guard let e = recents.first(where: { $0.path == path }) ?? recents.first(where: { $0.next?.path == path })
        else { return [] }
        guard let show = Self.showKey(e.nameInfo) else { return [e] }
        return recents.filter { Self.showKey($0.nameInfo) == show }
    }

    /// Not what plays or is about to: its next save would list it again.
    func canRemoveFromRecents(_ path: String) -> Bool {
        let entries = entries(for: path)
        return !entries.isEmpty && ([path] + entries.map(\.path)).allSatisfy {
            $0 != nowPlayingPath && $0 != cursorPlayPath
                && !(startingPlayback && probe?.path == $0)
                && !(goingToNext && nextPath == $0)
        }
    }

    /// The highlighted row's file, if it can be removed. Only one with a row
    /// on screen: Show Fewer can hide the loaded file's.
    var removableLibrarySelection: String? {
        guard let path = libraryCursor,
              libraryRows.contains(path), canRemoveFromRecents(path) else { return nil }
        return path
    }

    /// Takes the row out of Recent, and with it the resume points; the videos
    /// stay on the disk. A file loaded on the ready screen stays loaded, to
    /// be played from the start. ⌘Z brings the row back.
    func removeFromRecents(_ path: String) {
        guard canRemoveFromRecents(path) else { return }
        let gone = entries(for: path), before = recents
        let paths = gone.map(\.path)
        let row = libraryRows.firstIndex(of: path)
        removingRecents.formUnion(paths)
        removedRecents.formUnion(paths + [path])
        recents.removeAll { paths.contains($0.path) }
        // The highlight goes to the row that takes its place.
        if let row, libraryCursor == path {
            let rows = libraryRows
            libraryCursor = rows.isEmpty ? nil : rows[min(row, rows.count - 1)]
        }
        let removal = Removal(paths: paths + [path], before: before, resume: resumeEntry.flatMap { paths.contains($0.path) ? $0 : nil })
        lastRemoval = removal
        offerUndo()
        recentsTask = Task { [previous = recentsTask] in
            await previous?.value
            do {
                for p in paths {
                    let r = try await backend.removeRecent(path: p)
                    if r.ok == false { throw BackendError.transport(r.error ?? "Unknown error") }
                }
            } catch {
                for p in paths { _ = try? await backend.restoreRecent(path: p) }
                putBack(removal)
                if lastRemoval?.id == removal.id { lastRemoval = nil; undoOffered = false }
                alert = AlertInfo(title: "Couldn’t Remove from Recent", message: error.localizedDescription)
                return
            }
            recentsRemovals += 1
            removingRecents.subtract(paths)
            if let r = resumeEntry, paths.contains(r.path) { resumeEntry = nil }
            for p in paths { await forgetLastFile(p) }
            await loadRecents()
        }
    }

    /// The last removal, for ⌘Z.
    struct Removal {
        let id = UUID()
        let paths: [String]
        /// The list before it, for the places of the rows.
        let before: [HistoryEntry]
        let resume: HistoryEntry?
    }

    /// Beside the Recent heading for a while; ⌘Z works until the next removal.
    private func offerUndo() {
        undoOffered = true
        undoTask?.cancel()
        undoTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { self?.undoOffered = false }
        }
    }

    func undoRemoveFromRecents() {
        guard let removal = lastRemoval else { return }
        lastRemoval = nil
        undoOffered = false
        recentsTask = Task { [previous = recentsTask] in
            await previous?.value
            for p in removal.paths { _ = try? await backend.restoreRecent(path: p) }
            putBack(removal)
            await loadRecents()
            if let r = removal.resume, probe?.path == r.path, resumeEntry == nil { resumeEntry = r }
        }
    }

    /// The rows return to where they were, around what was opened meanwhile.
    private func putBack(_ removal: Removal) {
        removingRecents.subtract(removal.paths)
        removedRecents.subtract(removal.paths)
        for (i, e) in removal.before.enumerated()
        where removal.paths.contains(e.path) && !recents.contains(where: { $0.path == e.path }) {
            recents.insert(e, at: min(i, recents.count))
        }
    }

    /// With Recent empty, the launch restore opens "lastFilePath": not a file
    /// that was removed. It is stored as the file was opened, so perhaps
    /// through a link; links are resolved off the main thread (a sleeping NAS).
    private func forgetLastFile(_ path: String) async {
        let key = "lastFilePath"
        guard let last = UserDefaults.standard.string(forKey: key) else { return }
        let same = last == path ? true : await Task.detached {
            URL(fileURLWithPath: last).resolvingSymlinksInPath() == URL(fileURLWithPath: path).resolvingSymlinksInPath()
        }.value
        if same, UserDefaults.standard.string(forKey: key) == last { UserDefaults.standard.removeObject(forKey: key) }
    }
}
