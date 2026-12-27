import SwiftUI

/// The remote with a file loaded but not playing: the same layout as the
/// playing remote, with Resume / Play in place of the transport and the TV
/// picker in the pill. Nothing starts until Play is pressed.
struct ReadyRemote: View {
    @Environment(AppModel.self) private var model
    let probe: ProbeResult

    var body: some View {
        let resume = model.resumeEntry?.resumePosition
        let start = model.readyPosition ?? 0
        let duration = max(1, probe.durationS ?? 1)

        VStack(alignment: .leading, spacing: 18) {
            NowCard(fileName: probe.displayName, nameInfo: probe.nameInfo,
                    poster: model.heroPoster,
                    detail: Fmt.clock(probe.durationS),
                    left: probe.durationS.map { max(0, $0 - start) },
                    badges: FormatBadges.make(width: probe.video?.width, height: probe.video?.height,
                                              hdr: probe.video?.hdr == true,
                                              reencode: model.willReencodeVideo))

            VStack(spacing: 6) {
                // Click or drag: where Play will start.
                Filmstrip(duration: duration, position: start,
                          markers: model.markers(for: probe.path, chapters: probe.markers)) {
                    model.libraryCursor = nil       // Return and Space play this file
                    model.startPoint = min($0, max(0, duration - 30))      // not the very end
                }
                HStack(spacing: 4) {
                    if let picked = model.startPoint {
                        Text("Starts at \(Fmt.clock(picked))")
                        Button("Undo") { model.startPoint = nil }
                            .buttonStyle(.link)
                            .help(resume.map { "Back to \(Fmt.clock($0)), where you stopped" } ?? "Back to the beginning")
                    } else {
                        Text(resume.map { "Stopped at \(Fmt.clock($0))" } ?? "Not started")
                        if let at = model.resumeEntry?.updatedAt { Text("· " + Fmt.ago(at)) }
                    }
                    Spacer()
                    Text(Fmt.clock(probe.durationS))
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            .padding(.top, 6)

            PlayButtons(start: model.readyPosition, picked: model.startPoint != nil)
                .id(RemoteLayout.transportID)
                .frame(maxWidth: .infinity)

            ChoiceTiles(probe: probe)

            // Always at least the player's footer (sleep timer) tall, so
            // pressing Play doesn't move the library.
            VStack(alignment: .leading, spacing: 10) {
                if model.noTVFound {
                    NoTVNote()
                } else if let hint = model.deviceHint {
                    Text(hint).font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                }
                Notes(probe: probe)
                OCRNote()
                SubtitleSyncNote()
                if let f = model.lastFailure, f.path == probe.path {
                    // The failure stays in view after "Done", until the next Play.
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text("Stopped\(f.position.map { " at \(Fmt.clock($0))" } ?? ""): \(f.message)")
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(f.message)
                        Button("Details") { model.showDiagnostics(.overview) }
                            .buttonStyle(.link)
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                if let finished = model.upNextAfter {
                    Label("Up next after \(finished)", systemImage: "play.square.stack")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: RemoteLayout.footerHeight, alignment: .topLeading)
        }
        .task { await model.runDeviceProbeLoop() }
    }
}

// MARK: - Device picker

/// The TV to play on, as a toolbar menu with a reachability dot.
struct DevicePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let d = model.selectedDevice
        HStack(spacing: 7) {
            Menu {
                DevicePickerItems()
            } label: {
                Label {
                    Text(d?.displayName ?? (model.scanning ? "Looking…" : "Choose TV"))
                } icon: {
                    (d?.deviceKind ?? .airplay).icon
                }
            }
            .labelStyle(.titleAndIcon)
            .fixedSize()
            // This Mac standing in for a missing TV is nothing to be green about.
            if !model.noTVFound { StatusDot(color: dotColor(d)) }
        }
        .help(d.map(hint) ?? "The TV to play on")
        .keyFocus(.device, radius: 8) { DevicePickerItems() }
    }

    private func dotColor(_ d: Device?) -> Color {
        switch d?.reachability {
        case .online?: return d?.needsPairing == true ? .yellow : .green
        case .notResponding?: return .yellow
        default: return Color.secondary.opacity(0.5)
        }
    }

    private func hint(_ d: Device) -> String {
        let status: String
        switch d.reachability {
        case .online: status = d.needsPairing ? "Needs pairing — you’ll be asked for the code shown on the TV" : "Online" + (d.rttMs.map { " · \(Fmt.ms($0))" } ?? "")
        case .notResponding: status = "Not responding; Play will try to wake it"
        case .offline: status = "Offline"
        }
        return [d.deviceKind.label, status, d.showsSubtitles ? nil : "Subtitles don’t show over AirPlay on this TV"]
            .compactMap { $0 }.joined(separator: " · ")
    }

}

/// The device menu's items, for the toolbar menu and for its keyboard menu.
private struct DevicePickerItems: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Picker("TV", selection: Binding(get: { model.selectedDeviceID ?? "" }, set: { model.selectDevice($0) })) {
            ForEach(model.devices) { d in
                Label { Text(d.menuTitle) } icon: { d.deviceKind.icon }.tag(d.id)
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        // This Mac is always listed, so it doesn't count.
        if !model.devices.contains(where: { $0.deviceKind != .local }) {
            Text(model.scanning ? "Looking for TVs…" : "No TVs found")
        }
        Divider()
        Button("Scan for TVs") { Task { await model.loadDevices(.refresh) } }
            .disabled(model.scanning)
    }
}

// MARK: - Play buttons

/// Under the tiles when the search found no TV: what to check.
private struct NoTVNote: View {
    @Environment(AppModel.self) private var model
    @State private var showDetails = false

    var body: some View {
        HStack(spacing: 6) {
            Button { showDetails.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "tv.slash").foregroundStyle(.orange)
                    Text(model.devicesError == nil ? "No TV found" : "Couldn’t look for TVs")
                    Image(systemName: "info.circle").foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showDetails, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    if let error = model.devicesError { Text(error).textSelection(.enabled) }
                    Text("Is the TV on, and on the same network as this Mac?")
                    Text("Is Luftbro switched on in System Settings → Privacy & Security → Local Network?")
                    Text("A VPN can hide the TV from the Mac.")
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .padding(14)
                .frame(width: 340, alignment: .leading)
            }
            Button("Look Again") { Task { await model.loadDevices(.refresh) } }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
    }
}

/// One primary action: Resume (or Play), Start Over beside it.
private struct PlayButtons: View {
    @Environment(AppModel.self) private var model
    /// Where it starts (nil: the beginning), and whether that was picked on the timeline.
    let start: Double?
    let picked: Bool

    var body: some View {
        let pair = model.selectedDevice?.needsPairing == true
        // Not the TV one expects: the button says so.
        let place = model.noTVFound && model.selectedDevice?.deviceKind == .local ? " on This Mac" : ""
        VStack(spacing: 8) {
            // The main button stays centred and Start Over sits to its left:
            // centring the pair would move Play sideways when stepping between
            // a file with a resume point and one without.
            HStack(spacing: 12) {
                // Not a Group: an empty one has no frame, and Play would go left.
                ZStack(alignment: .trailing) {
                    Color.clear.frame(height: 0)
                    if start != nil {
                        Button("Start Over") { model.play() }
                            .controlSize(.large)
                            .buttonBorderShape(.capsule)
                            .foregroundStyle(.primary)
                            .help("Play from the beginning")
                            .keyFocus(.startOver, radius: 100) { if model.canPlay { model.play() } }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                if let start {
                    let verb = picked ? "Play from" : "Resume"
                    primary("\(pair ? "Pair & \(verb)" : verb) \(Fmt.clock(start))\(place)") { model.play(startPosition: start) }
                        .help(picked ? "Start at the point picked on the timeline (⌘↩)" : "Continue where you left off (⌘↩)")
                } else {
                    primary((pair ? "Pair & Play" : "Play") + place) { model.play() }
                        .help("Start streaming (⌘↩)")
                }
                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
            }
            .disabled(!model.canPlay)
            .frame(minHeight: 76)
        }
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if model.startingPlayback { ProgressView().controlSize(.small) } else { Image(systemName: "play.fill") }
                Text(title)
            }
            .fixedSize()
            .frame(minWidth: 130)
        }
        .buttonStyle(AccentButtonStyle(large: true))
        // Its own width, always: the row offers each of its three parts a
        // third, too little for a longer title ("Pair & Resume 16:21"). The
        // sides share what's left.
        .fixedSize()
        .keyboardShortcut(.defaultAction)
        .keyFocus(.play, radius: 100) { if model.canPlay { action() } }
    }

}

// MARK: - Track tiles

private struct ChoiceTiles: View {
    @Environment(AppModel.self) private var model
    let probe: ProbeResult

    var body: some View {
        @Bindable var model = model
        let audio = model.selectedAudio
        let subtitle = model.selectedSubtitle
        HStack(spacing: 8) {
            MenuTile(caption: "AUDIO",
                     value: audio.map { TrackLabel.audio($0, in: probe.audioTracks, stereo: model.stereo) } ?? "Audio") {
                AudioMenuContent(probe: probe)
            }
            .help(audio.map { Fmt.trackTitle($0) + (model.stereo ? " · stereo downmix" : "") } ?? "Audio track")
            .keyFocus(.audio, radius: 12) { AudioMenuContent(probe: probe) }
            let subtitleState = model.subtitleMenuState(probe, inPlayer: false)
            MenuTile(caption: "SUBTITLES",
                     value: subtitle.map { TrackLabel.subtitle($0, in: probe.subtitleTracks)
                         + SubtitleMenuContent.labelSuffix(model.subtitleDelay) } ?? "Off",
                     menuKey: subtitleState) {
                SubtitleMenuContent(probe: probe, inPlayer: false, state: subtitleState)
            }
            .equatable()
            .help(subtitle.map { Fmt.trackTitle($0, in: probe.subtitleTracks) } ?? "Subtitles off")
            .keyFocus(.subtitles, radius: 12) {
                SubtitleMenuContent(probe: probe, inPlayer: false, state: model.subtitleMenuState(probe, inPlayer: false))
            }
            .overlay(alignment: .topTrailing) { SubtitleTileButton(probe: probe) }
        }
    }
}

/// The audio menu's items, for the tile and for its keyboard menu.
private struct AudioMenuContent: View {
    @Environment(AppModel.self) private var model
    let probe: ProbeResult

    var body: some View {
        @Bindable var model = model
        Picker("Audio", selection: $model.audioID) {
            ForEach(probe.audioTracks) { t in Text(Fmt.trackTitle(t) + (t.mode == "transcode" ? " · converted" : "")).tag(t.id) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        Divider()
        Toggle("Downmix to Stereo", isOn: $model.stereo)
    }
}

// MARK: - Notes

/// One quiet line, only when the choices cost something (re-encoding,
/// converted audio); the full explanation is behind the info button.
private struct Notes: View {
    @Environment(AppModel.self) private var model
    let probe: ProbeResult
    @State private var showDetails = false

    var body: some View {
        if let note {
            Button { showDetails.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: note.symbol).foregroundStyle(note.tint)
                    Text(note.title)
                    Image(systemName: "info.circle").foregroundStyle(.tertiary)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showDetails, arrowEdge: .bottom) {
                Text(note.details)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(14)
                    .frame(width: 360)
            }
        }
    }

    private var note: (symbol: String, tint: Color, title: String, details: String)? {
        if probe.video?.mode == "reencode" {
            return ("cpu", .orange, "Video will be re-encoded",
                    "\(probe.video?.reason ?? "The video format isn’t supported by Apple TV"). Your Mac converts the picture while streaming: heavy CPU use and slightly lower quality. If it can’t encode faster than realtime, playback pauses to wait for it — Diagnostics shows this as “Preparation / encoder”.")
        }
        if let s = model.selectedSubtitle, s.burnsIn {
            return ("cpu", .orange, "Subtitles are burned in — video will be re-encoded",
                    "\(Fmt.codec(s.codec)) subtitles are pictures, not text, so they are painted into the video. That means re-encoding the whole picture: heavy CPU use and slightly lower quality. Pick a text track (SRT/ASS) if there is one.")
        }
        if probe.downloading == true {
            return ("arrow.down.circle", .secondary, "Still downloading",
                    "This file is a download in progress. It plays anyway: parts that haven’t arrived yet show as a short glitch. When the download finishes, Luftbro switches to the finished file by itself, also in the middle of playback.")
        }
        if model.stereo {
            return ("arrow.triangle.2.circlepath", .secondary, "Audio mixed down to stereo",
                    "Converted to 2-channel AAC while streaming (light CPU use). Video is passed through untouched.")
        }
        if let a = model.selectedAudio, a.mode == "transcode" {
            return ("arrow.triangle.2.circlepath", .secondary, "Audio is converted",
                    "Apple TV can’t play \(Fmt.codec(a.codec)) directly, so it is converted while streaming (light CPU use). Video is passed through untouched.")
        }
        return nil
    }
}

