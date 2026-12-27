import Foundation

/// Recent: which rows the library shows, and removing files from it.
extension AppModel {
    /// Rows shown until Show All.
    static let recentsCollapsed = 10
    /// As many as the backend keeps (history.py, MAX_ENTRIES).
    static let recentsKept = 50

    /// Recent without the film at the top of the window and the Next row:
    /// each file shows in one place.
    private var listedRecents: [HistoryEntry] {
        let top = topPath, next = libraryNext?.path
        return recents.filter { $0.path != top && $0.path != next }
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

    /// Not what plays or is about to: its next save would list it again.
    func canRemoveFromRecents(_ path: String) -> Bool {
        guard path != nowPlayingPath, path != cursorPlayPath,
              !(startingPlayback && probe?.path == path),
              !(goingToNext && nextPath == path) else { return false }
        return recents.contains { $0.path == path }
    }

    /// The highlighted row's file, if it can be removed. Only one with a row
    /// on screen: Show Fewer can hide the loaded file's.
    var removableLibrarySelection: String? {
        guard let path = libraryCursor,
              libraryRows.contains(path), canRemoveFromRecents(path) else { return nil }
        return path
    }

    /// Takes the file out of Recent, and with it its resume point; the video
    /// stays on the disk. A file loaded on the ready screen stays loaded, to
    /// be played from the start.
    func removeFromRecents(_ path: String) {
        guard canRemoveFromRecents(path), let index = recents.firstIndex(where: { $0.path == path }) else { return }
        let entry = recents[index]
        let row = libraryRows.firstIndex(of: path)
        removingRecents.insert(path)
        removedRecents.insert(path)
        recents.remove(at: index)
        // The highlight goes to the row that takes its place.
        if let row, libraryCursor == path {
            let rows = libraryRows
            libraryCursor = rows.isEmpty ? nil : rows[min(row, rows.count - 1)]
        }
        Task {
            do {
                let r = try await backend.removeRecent(path: path)
                if r.ok == false { throw BackendError.transport(r.error ?? "Unknown error") }
            } catch {
                removingRecents.remove(path)
                removedRecents.remove(path)
                if !recents.contains(where: { $0.path == path }) { recents.insert(entry, at: min(index, recents.count)) }
                alert = AlertInfo(title: "Couldn’t Remove from Recent", message: error.localizedDescription)
                return
            }
            recentsRemovals += 1
            removingRecents.remove(path)
            if resumeEntry?.path == path { resumeEntry = nil }
            await forgetLastFile(path)
            await loadRecents()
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
