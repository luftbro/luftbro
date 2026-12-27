import AppKit
import SwiftUI

/// The library: the next episode, and the last files opened or played. The
/// film at the top of the window isn't repeated here. Click loads a file (ready to play, never starts it); double-click
/// starts it right away — resumed, on the TV picked in the toolbar. Under the
/// remote, in the same column.
struct LibraryPanel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(AppModel.self) private var model
    let title: String
    @State private var hovering = false
    private static let fade: CGFloat = 28
    private static let top = "top"
    @State private var firstClick: (id: RowID, at: Date)?

    var body: some View {
        // Files keep their order. What plays has a row here only while another
        // file is at the top. ↑ / ↓ only move the highlight.
        let next = model.libraryNext
        let now = nowPlayingPath.flatMap { $0 == model.topPath || $0 == next?.path ? nil : $0 }
        let recents = model.libraryRecents
        let nowListed = now.map { p in recents.contains { $0.path == p } } ?? false
        let rows = (nowListed ? [] : now.map { [ListRow(id: .now($0))] } ?? [])     // not in Recent yet: on top
            + recents.map { ListRow(id: $0.path == now ? .now($0.path) : .recent($0.path), entry: $0) }
        // A plain scrolling stack, not a List: NSTableView keeps its scroll
        // anchored to existing rows, so a section inserted above them (Now
        // Playing appearing) would end up hidden under the title bar.
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                UpdateLine()
                if let next {
                    header("Next")
                    nextRow(next)
                }
                recentList(rows)
                .opacity(dimmed ? 0.7 : 1)
                .animation(.easeOut(duration: 0.25), value: dimmed)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .id(Self.top)
            // The remote's column: same width, centred, so titles and row
            // highlights line up with the remote's 20 pt edges.
            .frame(maxWidth: RemoteLayout.columnWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        // A margin the size of the fade: the last row, and a row ↑ / ↓ moves
        // to, stop above it instead of sitting half faded at the window's edge.
        .safeAreaPadding(.bottom, Self.fade)
        .onHover { hovering = $0 }
        .bottomFade(Self.fade)
        // ↑ / ↓ keep the selected row in view.
        .onChange(of: model.libraryCursor) { _, id in
            // Back at the start of the list, its heading shows too.
            guard let id, id != model.libraryRows.first else {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(Self.top, anchor: .top) }
                return
            }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(id) }
        }
        }
    }

    /// While a film is on, what to watch another time steps back; it is all
    /// there again under the pointer or with ↑ / ↓.
    private var dimmed: Bool {
        model.showsPlayer && model.phase.isActive && !model.isPaused && !model.undoOffered && !hovering && model.libraryCursor == nil && contrast != .increased
    }

    /// The next episode: one click on its play button starts it.
    private func nextRow(_ next: NextEpisode) -> some View {
        row(.next(next.path)) {
            LibraryRow(path: next.path, name: next.name, nameInfo: next.nameInfo, kind: .upNext(next), entry: entry(next.path))
                .padding(.trailing, 40)
        }
        .overlay(alignment: .trailing) {
            Button { start(.next(next.path)) } label: {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 26))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tint)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Play the next episode")
            .disabled(model.startingPlayback || model.goingToNext)
            .accessibilityHidden(true)      // the row has a Play action
            .padding(.trailing, 10)
        }
        .id(next.path)
    }

    /// What plays, in its place in the list: the way back to the player.
    private func nowRow(_ path: String) -> some View {
        row(.now(path)) {
            LibraryRow(path: path, name: model.live?.session?.file?.name,
                       nameInfo: model.live?.session?.file?.nameInfo, kind: .nowPlaying)
        }
    }

    private func recentList(_ rows: [ListRow]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                header(title)
                Spacer()
                if model.undoOffered {
                    Text("Removed").foregroundStyle(.washSecondary)
                    Button("Undo") { model.undoRemoveFromRecents() }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                        .help("Put it back (⌘Z)")
                }
            }
            .font(.callout)
            if rows.isEmpty {
                Text(model.topPath == nil ? "Files you open or play show up here."
                     : "Other files you open or play show up here.")
                    .font(.callout)
                    .foregroundStyle(.washSecondary)
            }
            // Lazy: each row asks for its poster, and all fifty at once
            // would hold up the backend. The row's id is the ForEach's,
            // which scrollTo also finds for rows not made yet.
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(rows, id: \.id.id) { item in
                    if let entry = item.entry, case .recent = item.id {
                        row(item.id) {
                            LibraryRow(path: entry.path, name: entry.name, nameInfo: entry.nameInfo, kind: .recent, entry: entry)
                        }
                    } else {
                        nowRow(item.id.path)
                    }
                }
            }
            if model.canToggleAllRecents { showAllRow }
        }
    }

    private var showAllRow: some View {
        Button {
            model.keyFocus = .library
            model.showsAllRecents.toggle()
        } label: {
            SidebarRow(selected: false) {
                Text(model.showsAllRecents ? "Show Fewer" : "Show All (\(model.listedRecentsCount))")
                    .font(.callout)
                    .foregroundStyle(.washSecondary)
            }
        }
        .buttonStyle(.plain)
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.title3.weight(.bold))
            .padding(.top, 14)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }

    /// Click loads the file (never plays it); double-click starts it. One
    /// gesture reading the click count, and the second click starts the row the
    /// first one hit: a loaded file leaves the list for the top of the window, so by the
    /// second click another row could be under the pointer (and a count-2 tap
    /// gesture would not fire).
    private func row(_ id: RowID, @ViewBuilder content: () -> some View) -> some View {
        SidebarRow(selected: model.libraryCursor == id.path) { content() }
            .onTapGesture {
                model.keyFocus = .library
                let now = Date()
                if (NSApp.currentEvent?.clickCount ?? 1) >= 2, let first = firstClick,
                   now.timeIntervalSince(first.at) <= NSEvent.doubleClickInterval + 0.1 {
                    firstClick = nil
                    start(first.id)
                } else {
                    firstClick = (id, now)
                    open(id)
                }
            }
            .contextMenu { menu(for: id) }
            // One element per row for VoiceOver: a button, selected or not, with
            // a Play action beside the default one (load).
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(model.libraryCursor == id.path ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { open(id) }
            .accessibilityAction(named: "Play") { start(id) }
            .accessibilityActions {
                if model.canRemoveFromRecents(id.path) {
                    Button("Remove from Recent") { model.removeFromRecents(id.path) }
                }
            }
    }

    // MARK: - Data

    private var nowPlayingPath: String? { model.nowPlayingPath }

    private func entry(_ path: String) -> HistoryEntry? { model.recents.first { $0.path == path } }

    // MARK: - Actions

    private func open(_ id: RowID) {
        model.libraryCursor = nil
        switch id {
        case .now:
            model.playerVisible = true
        case .next(let path), .recent(let path):
            if !model.showsPlayer, model.probe?.path == path { return }   // already loaded
            model.playerVisible = false
            let history = entry(path)
            Task { await model.openFile(path: path, history: history) }
        }
    }

    /// Double-click / Play.
    private func start(_ id: RowID) {
        switch id {
        case .now:
            model.playerVisible = true
        case .next(let path):
            if model.showsPlayer, model.canControl, model.upNext?.path == path { model.playNext(); return }
            if let e = entry(path) { model.playNow(e); return }
            Task {
                await model.openFile(path: path)
                if model.probe?.path == path { model.play(startPosition: model.resumeEntry?.resumePosition) }
            }
        case .recent(let path):
            if let e = entry(path) { model.playNow(e); return }
            // A show's next episode, not opened yet.
            Task {
                await model.openFile(path: path)
                if model.probe?.path == path { model.play(startPosition: model.resumeEntry?.resumePosition) }
            }
        }
    }

    private func startOver(_ path: String) {
        Task {
            await model.openFile(path: path, history: entry(path), offerResume: false)
            if model.probe?.path == path { model.play() }
        }
    }

    @ViewBuilder private func menu(for id: RowID) -> some View {
        switch id {
        case .now:
            Button("Show Player") { model.playerVisible = true }
            Button("Show in Finder") { reveal(id.path) }
        case .next(let path), .recent(let path):
            if let pos = entry(path)?.resumePosition {
                Button("Resume at \(Fmt.clock(pos))") { start(id) }
                Button("Start Over") { startOver(path) }
            } else {
                Button("Play") { start(id) }
            }
            Button("Open Without Playing") { open(id) }
            Divider()
            Button("Show in Finder") { reveal(path) }
            if model.canRemoveFromRecents(path) {
                Button("Remove from Recent") { model.removeFromRecents(path) }
            }
        }
    }

    private func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}

/// A row of Recent; no entry for what plays before it is listed.
private struct ListRow {
    let id: RowID
    var entry: HistoryEntry? = nil
}

/// What a row is. A file has one row at most, so its path identifies it.
private enum RowID {
    case now(String), next(String), recent(String)

    var id: String { path }

    var path: String {
        switch self {
        case .now(let p), .next(let p), .recent(let p): return p
        }
    }
}

// MARK: - Row

/// Sidebar-style row chrome: a tinted rounded highlight when selected, a faint
/// one on hover.
private struct SidebarRow<Content: View>: View {
    let selected: Bool
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                if selected {
                    // Clearly more than hover, also over the film's colours.
                    shape.fill(.tint.opacity(0.24))
                        .overlay(shape.strokeBorder(.tint.opacity(0.5), lineWidth: 1))
                } else if hovering {
                    shape.fill(Color.primary.opacity(0.06))
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

private struct LibraryRow: View {
    enum Kind {
        case nowPlaying, upNext(NextEpisode), recent
    }

    @Environment(AppModel.self) private var model
    let path: String
    let name: String?
    let nameInfo: NameInfo?
    let kind: Kind
    var entry: HistoryEntry? = nil
    @State private var poster: NSImage?

    private var fileName: String { name ?? (path as NSString).lastPathComponent }

    var body: some View {
        let display = Fmt.name(fileName, nameInfo ?? entry?.nameInfo)
        HStack(spacing: 12) {
            PosterTile(image: poster, fileName: fileName, nameInfo: nameInfo ?? entry?.nameInfo,
                       width: 72, height: 40, radius: 6)
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                .overlay(alignment: .bottomTrailing) {
                    if isNowPlaying && model.phase == .playing {
                        Image(systemName: "play.fill")      // static: a looping effect redraws the list constantly
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Brand.ink)
                            .padding(3)
                            .background(.tint, in: RoundedRectangle(cornerRadius: 3))
                            .padding(2)
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(display.headline)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if let episode = display.episode {
                    // What tells the episodes of a show apart: the number
                    // stands out, the title follows as far as it fits.
                    (Text(episode).fontWeight(.semibold).foregroundStyle(.primary)
                        + Text(display.episodeTitle.map { "  " + $0 } ?? "").foregroundStyle(Color.white.opacity(0.85)))
                        .font(.subheadline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.vertical, -0.5)       // the height of a caption line, like the status under it
                }
                status
            }
            Spacer(minLength: 0)
            if model.libraryCursor == path {
                Text(returnHint)
                    .font(.callout)
                    .foregroundStyle(.washSecondary)
                    .monospacedDigit()
                    .fixedSize()
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 3)
        .help(path)
        .task(id: posterKey) {
            guard let at = posterAt else { poster = nil; return }
            poster = await Thumbnails.poster(path: path, at: at, backend: model.backend)
        }
    }

    private var isNowPlaying: Bool {
        if case .nowPlaying = kind { return true }
        return false
    }

    /// What Return does with the highlighted row.
    private var returnHint: String {
        if isNowPlaying { return "↩ Player" }
        if model.nowPlayingPath != nil { return "↩ Play instead" }
        return entry?.resumePosition.map { "↩ Resume \(Fmt.clock($0))" } ?? "↩ Play"
    }

    /// Retry the poster once this file's thumbnails have been made.
    private var posterKey: String {
        let ready = model.thumbs.path == path && model.thumbs.info?.done == true
        return "\(path)|\(ready)|\(posterAt != nil)"
    }

    /// Resume point, else 10 % in; nil (a neutral tile) before the length is known.
    private var posterAt: Double? {
        let start: Double? = isNowPlaying ? model.live?.session?.startPosition : entry?.resumePosition
        let duration = entry?.duration ?? model.live?.session?.file?.durationS ?? 0
        let preferred = (start ?? 0) > 0 ? start! : duration * 0.1
        return preferred > 0 ? preferred : nil
    }

    @ViewBuilder private var status: some View {
        switch kind {
        case .nowPlaying:
            let duration = model.live?.session?.file?.durationS ?? model.live?.playback?.duration
            let pos = model.displayPosition ?? 0
            ProgressRow(fraction: duration.map { $0 > 0 ? pos / $0 : 0 },
                        text: duration.map { "\(Fmt.clock(max(0, $0 - pos))) left" } ?? model.phase.title)
        case .upNext, .recent:
            if entry?.watched == true {
                Label("Watched", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.caption)
                    .foregroundStyle(.washSecondary)
            } else if let e = entry, let pos = e.resumePosition, let d = e.duration, d > 0 {
                ProgressRow(fraction: pos / d, text: "\(Fmt.clock(max(0, d - pos))) left")
            } else {
                Text("Not started")
                    .font(.caption)
                    .foregroundStyle(.washSecondary)
            }
        }
    }
}

private struct ProgressRow: View {
    let fraction: Double?
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            if let fraction {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.25))
                        Capsule().fill(.tint)
                            .frame(width: g.size.width * min(1, max(0, fraction)))
                    }
                }
                .frame(width: 44, height: 3)
            }
            Text(text)
                .font(.caption)
                .foregroundStyle(.washSecondary)
                .monospacedDigit()
                .lineLimit(1)
        }
    }
}

/// One quiet line over the library while an update is available, being
/// downloaded, or failed to install (Updater); a failed check stays quiet.
private struct UpdateLine: View {
    private var updater: Updater { .shared }
    @State private var showNotes = false
    @State private var showDetails = false

    var body: some View {
        switch updater.state {
        case .available(let r):
            // After a download that didn't arrive: what went wrong, and Install again.
            line(updater.installError == nil ? "arrow.down.circle.fill" : "exclamationmark.triangle.fill",
                 updater.installError?.message ?? (r.version == Updater.currentVersion
                 ? "A newer build of Luftbro \(r.version) is available" : "Luftbro \(r.version) is available")) {
                detailsButton(updater.installError?.details)
                if let notes = r.notes {
                    Button("What’s New") { showNotes.toggle() }
                        .popover(isPresented: $showNotes, arrowEdge: .bottom) { ReleaseNotes(markdown: notes) }
                }
                Button(Updater.canInstallInPlace ? "Install" : "Download") { updater.install() }
                    .help(Updater.canInstallInPlace ? "Download it, quit and open the new Luftbro" : "Open the release page")
            }
        case .downloading:
            line(nil, "Downloading the update…") { EmptyView() }
        case .installFailed(let p):
            line("exclamationmark.triangle.fill", p.message) {
                detailsButton(p.details)
                Button("Release Page") { NSWorkspace.shared.open(Updater.releasesPage) }
            }
        default:
            EmptyView()
        }
    }

    /// The technical side of what went wrong, on request.
    @ViewBuilder private func detailsButton(_ details: String?) -> some View {
        if let details {
            Button("Details") { showDetails.toggle() }
                .popover(isPresented: $showDetails, arrowEdge: .bottom) {
                    Text(details)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 360, alignment: .leading)
                        .padding(12)
                }
        }
    }

    private func line(_ symbol: String?, _ text: String, @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).foregroundStyle(.tint) } else { ProgressView().controlSize(.small) }
            Text(text).lineLimit(2)
            Spacer(minLength: 4)
            action().controlSize(.small)
        }
        .font(.callout)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.07)))
        .padding(.top, 14)
    }
}

/// An update's release notes (Markdown: headings, bullets, bold, links).
private struct ReleaseNotes: View {
    let markdown: String

    var body: some View {
        // No scroll view: the notes are a few lines, and a scrolling popover
        // sized from its content can come out with no height.
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(markdown.split(separator: "\n").enumerated()), id: \.offset) { _, raw in
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("#") {
                    Text(inline(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
                        .font(.headline)
                        .padding(.top, 4)
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•")
                        Text(inline(String(line.dropFirst(2))))
                    }
                } else {
                    Text(inline(line))
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 380, alignment: .leading)
        .padding(16)
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s)) ?? AttributedString(s)
    }
}
