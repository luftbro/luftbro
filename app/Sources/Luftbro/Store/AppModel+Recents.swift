import Foundation

/// Recent: which rows the library shows, and removing files from it.
extension AppModel {
    /// Rows shown until Show All.
    static let recentsCollapsed = 10
    /// As many as the backend keeps (history.py, MAX_ENTRIES).
    static let recentsKept = 50

    /// The listed files, what plays included (in its place). The suggestion
    /// stays in its row too if it is listed; it only gets a row below when it
    /// isn't, so starting something never moves a file out of the list. What
    /// plays keeps a row past the first ten as well: it is the way back to
    /// the player.
    var libraryRecents: [HistoryEntry] {
        guard !showsAllRecents, recents.count > Self.recentsCollapsed else { return recents }
        let playing = nowPlayingPath
        return recents.prefix(Self.recentsCollapsed) + recents.dropFirst(Self.recentsCollapsed).filter { $0.path == playing }
    }

    /// Show All / Show Fewer has something to do.
    var canToggleAllRecents: Bool {
        showsAllRecents ? recents.count > Self.recentsCollapsed : libraryRecents.count < recents.count
    }

    /// The files of the library's rows, top to bottom: Recent (what plays on
    /// top until it is listed), then Suggested.
    var libraryRows: [String] {
        var rows = libraryRecents.map(\.path)
        if let playing = nowPlayingPath, !rows.contains(playing) { rows.insert(playing, at: 0) }
        if let next = librarySuggestion { rows.append(next.path) }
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
        guard let path = libraryCursor ?? (showsPlayer ? nowPlayingPath : probe?.path),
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
        // ↑ / ↓ just moved here and the file is still being read, which lists
        // it: removed after that.
        let opening = libraryCursor == path && !libraryBrowsesOnly ? libraryOpenTask : nil
        removingRecents.insert(path)
        removedRecents.insert(path)
        recents.remove(at: index)
        if let row {
            if libraryBrowsesOnly {
                // The highlight goes to the row that takes its place.
                if libraryCursor == path {
                    let rows = libraryRows
                    let next = rows.isEmpty ? nil : rows[min(row, rows.count - 1)]
                    libraryCursor = next == nowPlayingPath ? nil : next
                }
            } else {
                libraryGap = (path, row)
            }
        }
        Task {
            await opening?.value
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
