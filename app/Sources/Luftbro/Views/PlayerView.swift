import SwiftUI

/// The remote while a stream runs: what is on (poster, title, format badges,
/// status), the filmstrip timeline, big transport buttons, audio/subtitle
/// tiles, and a footer: the sleep timer, or Skip Intro and Up Next. The TV pill at the top
/// carries the health dot; the only hint of trouble besides it is the inline
/// headline when things actually fail.
struct PlayingRemote: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let live = model.live
        let session = live?.session
        let pb = live?.playback
        let duration = max(1, session?.file?.durationS ?? pb?.duration ?? 1)
        // Before the first picture the TV reports 0: show where it will start.
        let reported = model.displayPosition ?? 0
        let position = model.isStarting && reported == 0 ? session?.startPosition ?? 0 : reported
        let tracks = model.sessionTracks

        VStack(alignment: .leading, spacing: 18) {
            NowCard(fileName: session?.file?.name ?? model.probe?.displayName ?? "Untitled",
                    nameInfo: session?.file?.name != nil ? session?.file?.nameInfo : model.probe?.nameInfo,
                    poster: model.heroPoster,
                    detail: Fmt.clock(session?.file?.durationS),
                    left: model.phase.isActive ? max(0, duration - position) : nil,
                    badges: FormatBadges.make(width: session?.video?.width, height: session?.video?.height,
                                              hdr: tracks?.video?.hdr == true,
                                              reencode: session?.video?.mode == "reencode"))

            VStack(spacing: 6) {
                Filmstrip(duration: duration, position: position,
                          buffered: min(duration, (pb?.position ?? 0) + (pb?.bufferedAheadS ?? 0)),
                          prepared: min(duration, live?.prep?.preparedS ?? 0),
                          markers: model.sessionMarkers,
                          interactive: model.canControl) { model.seek(to: $0) }
                    .zIndex(1)
                HStack {
                    Text(Fmt.clock(position)).monospacedDigit()
                    Spacer()
                    StatusLine()
                    Spacer()
                    Text("−" + Fmt.clock(max(0, duration - position))).monospacedDigit()
                }
                .font(.callout)
                .foregroundStyle(.washSecondary)
            }
            .padding(.top, 6)

            Transport()
                .frame(maxWidth: .infinity)
                .id(RemoteLayout.transportID)

            TrackTiles()

            // The same slot as the ready screen's notes (RemoteLayout.footerHeight),
            // so pressing Play or Stop doesn't move the library.
            Group {
                if model.phase == .failed {
                    FailureLine()
                } else if model.phase == .finished || model.phase == .stopped {
                    Button("Close Player") { model.playerVisible = false }
                } else if case .intro = model.activeMarker {
                    SkipIntroButton()           // the sleep timer's slot: nothing moves
                } else if model.showUpNextCard, let next = model.upNext {
                    UpNextRow(next: next)       // the same slot, until Play or Not Now
                } else {
                    // Playing on a TV: each centred under the tile above it.
                    HStack(spacing: 8) {
                        SleepTimerMenu().frame(maxWidth: .infinity)
                        if model.streamsElsewhere { DarkScreenSwitch().frame(maxWidth: .infinity) }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: RemoteLayout.footerHeight)
        }
    }
}

// MARK: - Status

/// Phase in plain words — only when not simply playing.
struct StatusLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let live = model.live
        let name = live?.session?.device?.name ?? "Apple TV"
        let status = DiagStatus(live?.diagnosis?.status)
        let failingNow = (status == .failing || status == .failed) && model.phase != .failed
        Group {
            if let hint = model.statusHint {
                Label(hint.text, systemImage: hint.symbol)            // brief: ⌘↑ / ⌘↓, Skip Intro
            } else if failingNow, let h = live?.diagnosis?.headline {
                // Real trouble is said inline, not hidden in a popover.
                Label(h, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(status == .failed ? Color.red : .orange)
            } else {
                switch model.phase {
                case .preparing:
                    if live?.prep?.stage == "subtitles" {
                        Text("Reading subtitles as text… \(Fmt.percent(live?.prep?.progress))")
                    } else {
                        // Why it isn't a fast start ("AV1 video is re-encoded").
                        Text("Preparing… \(Fmt.percent(live?.prep?.progress))"
                             + (live?.prep?.why.map { " · " + $0 } ?? ""))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(live?.prep?.why.map { "No fast start: \($0), so the stream is prepared from the start" } ?? "")
                    }
                case .connecting:
                    Text(model.reconnecting ? "Lost \(name). Reconnecting…" : "Connecting to \(name)…")
                case .pairing: Text("Waiting for the pairing code…")
                case .paused: Text("Paused")
                case .finished: Text("Finished")
                case .stopped: Text("Stopped")
                case .failed:
                    Text("Stopped. Play tries again")       // the line below says why
                case .playing:
                    if model.prepInProgress { PrepProgress() } else { Text(" ") }
                case .buffering, .stalled:
                    PrepProgress()
                case .idle, .unknown:
                    Text(" ")
                }
            }
        }
        .lineLimit(1)
        .truncationMode(.middle)
    }
}

/// When playback failed: what went wrong in one line, in the footer slot so
/// nothing moves. The big button tries again; the rest is under Details.
private struct FailureLine: View {
    @Environment(AppModel.self) private var model
    @State private var showDetails = false

    var body: some View {
        HStack(spacing: 10) {
            Label { Text(model.failureHeadline).lineLimit(1).truncationMode(.tail) } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .help(model.failureHeadline)
            Spacer(minLength: 4)
            Button("Details") { showDetails.toggle() }
                .buttonStyle(.borderless)
                .fixedSize()
                .popover(isPresented: $showDetails, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(model.failureHeadline).font(.headline)
                        Text(model.failureReason)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Button("Show Diagnostics") { showDetails = false; model.showDiagnostics(.overview) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(14)
                    .frame(width: 360, alignment: .leading)
                }
            Button("Close") { model.playerVisible = false }
                .buttonStyle(.borderless)
                .fixedSize()
                .help("Back to the file, ready to play (Esc)")
        }
        .font(.callout)
    }
}

/// Playback starts before the whole file is prepared; this shows the rest
/// being prepared (remux or re-encode) until it is done.
private struct PrepProgress: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let prep = model.live?.prep
        let phase = model.phase
        if model.prepInProgress, let progress = prep?.progress {
            HStack(spacing: 6) {
                if phase == .buffering || phase == .stalled {
                    Text(phase == .stalled ? "Waiting —" : "Buffering —")
                }
                ProgressView(value: min(1, max(0, progress)))
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                    .frame(width: 60)
                Text("Preparing · \(Fmt.percent(progress))").monospacedDigit()
            }
            .help(help(prep))
        } else if phase == .buffering {
            Text("Buffering…")
        } else if phase == .stalled {
            Text("Playback stalled")
        }
    }

    private func help(_ prep: Prep?) -> String {
        var parts: [String] = []
        if let speed = prep?.speed {
            parts.append("ffmpeg is preparing the rest of the stream at \(Fmt.speed(speed)) realtime; ready to \(Fmt.clock(prep?.preparedS)).")
        }
        if let why = prep?.why { parts.append("No fast start: \(why).") }
        return parts.joined(separator: " ")
    }
}

// MARK: - Transport

private struct Transport: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // Before the first picture the big button is a spinner, not "pause"
        // (the status line says what is happening); after a failure it retries.
        let starting = model.isStarting
        let failed = model.phase == .failed
        let canSkip = model.canControl && !starting
        // Symmetric: Stop and the volume at the two ends, equally wide.
        HStack(spacing: 22) {
            Button { model.stop() } label: { Image(systemName: "stop.fill") }
                .buttonStyle(RoundButtonStyle(size: 34))
                .help("Stop, and keep the place for Resume (⌘.)")
                .accessibilityLabel("Stop")
                .disabled(!model.canControl)
                .opacity(model.canControl ? 1 : 0.5)
                .keyFocus(.stop, radius: 17) { if model.canControl { model.stop() } }
                .frame(width: VolumeRocker.width)
            Button { model.skip(-10) } label: { Image(systemName: "gobackward.10") }
                .buttonStyle(RoundButtonStyle(size: 56))
                .help("Back 10 seconds (←), 30 with ⌘←")
                .accessibilityLabel("Back 10 seconds")
                .disabled(!canSkip)
                .opacity(canSkip ? 1 : 0.5)
                .keyFocus(.back, radius: 28) { if canSkip { model.skip(-10) } }
            Group {
                if starting {
                    Button {} label: { ProgressView().controlSize(.regular) }
                        .buttonStyle(RoundButtonStyle(size: 76))
                        .disabled(true)
                        .accessibilityLabel("Starting")
                } else if failed {
                    Button { model.retryPlayback() } label: { Image(systemName: "play.fill") }
                        .buttonStyle(RoundButtonStyle(size: 76, prominent: true))
                        .help("Try again")
                        .accessibilityLabel("Try again")
                        .disabled(model.startingPlayback)
                } else {
                    Button { model.togglePause() } label: {
                        Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(RoundButtonStyle(size: 76, prominent: true))
                    .help(model.isPaused ? "Resume (Space)" : "Pause (Space)")
                    .accessibilityLabel(model.isPaused ? "Resume" : "Pause")
                    .disabled(!model.canControl)
                    .opacity(model.canControl ? 1 : 0.5)
                }
            }
            .keyFocus(.play, radius: 38) {
                if failed { if !model.startingPlayback { model.retryPlayback() } }
                else if model.canControl && !starting { model.togglePause() }
            }
            Button { model.skip(30) } label: { Image(systemName: "goforward.30") }
                .buttonStyle(RoundButtonStyle(size: 56))
                .help("Forward 30 seconds (⌘→), 10 with →")
                .accessibilityLabel("Forward 30 seconds")
                .disabled(!canSkip)
                .opacity(canSkip ? 1 : 0.5)
                .keyFocus(.forward, radius: 28) { if canSkip { model.skip(30) } }
            VolumeRocker()
        }
    }
}

/// Louder and quieter, one step a click, repeating while held: the TV's
/// volume, or on This Mac the player's own (also ⌘↑ / ⌘↓).
private struct VolumeRocker: View {
    @Environment(AppModel.self) private var model
    static let width: CGFloat = 40

    var body: some View {
        // On a simulated device it stays clickable but dimmed: a click says
        // why (the same hint as ⌘↑ / ⌘↓) instead of doing nothing.
        let usable = model.canControl && (model.playsOnAppleTV || model.playsOnThisMac)
        VStack(spacing: 0) {
            half(up: true, symbol: "plus")
                .keyFocus(.volumeUp, radius: 12) { model.changeTVVolume(up: true) }
            half(up: false, symbol: "minus")
                .keyFocus(.volumeDown, radius: 12) { model.changeTVVolume(up: false) }
        }
        .background {
            let shape = Capsule(style: .continuous)
            shape.fill(LinearGradient(colors: [Color.primary.opacity(0.12), Color.primary.opacity(0.06)],
                                      startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        }
        .overlay {
            // Which plus and minus these are.
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 9))
                .foregroundStyle(.washSecondary)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .disabled(!model.canControl)
        .opacity(usable ? 1 : 0.5)
    }

    private func half(up: Bool, symbol: String) -> some View {
        Button { model.changeTVVolume(up: up) } label: { Image(systemName: symbol) }
            .buttonStyle(RockerHalfStyle(width: Self.width, up: up))
            .buttonRepeatBehavior(.enabled)
            .help((model.playsOnThisMac ? "Volume " : "TV volume ") + (up ? "up (⌘↑)" : "down (⌘↓)"))
            .accessibilityLabel((model.playsOnThisMac ? "Volume " : "TV volume ") + (up ? "up" : "down"))
    }
}

private struct RockerHalfStyle: ButtonStyle {
    let width: CGFloat
    let up: Bool
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: up ? width / 2 : 0, bottomLeadingRadius: up ? 0 : width / 2,
                                           bottomTrailingRadius: up ? 0 : width / 2, topTrailingRadius: up ? width / 2 : 0,
                                           style: .continuous)
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .frame(width: width, height: 38)
            // Off the middle, where the speaker is.
            .offset(y: up ? -4 : 4)
            .background(shape.fill(Color.primary.opacity(configuration.isPressed ? 0.2 : hovering ? 0.08 : 0)))
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}

// MARK: - Tracks

/// Audio and subtitles as two tiles; changing one restarts the stream at the
/// current position.
private struct TrackTiles: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let probe = model.sessionTracks
        let disabled = probe == nil || (!model.canControl && model.phase != .failed)
        HStack(spacing: 8) {
            MenuTile(caption: "AUDIO", value: audioValue) {
                if let probe { PlayerAudioMenu(probe: probe) }
            }
            .help(model.currentAudioTitle + " — click to change; playback restarts at the current position")
            // `menu:` spelled out: an `if` alone would match the plain-action version.
            .keyFocus(.audio, radius: 12, menu: { if let probe, !disabled { PlayerAudioMenu(probe: probe) } })
            let subtitleState = probe.map { model.subtitleMenuState($0, inPlayer: true) }
            MenuTile(caption: "SUBTITLES", value: subtitleValue, menuKey: subtitleState) {
                if let probe, let subtitleState {
                    SubtitleMenuContent(probe: probe, inPlayer: true, state: subtitleState)
                }
            }
            .equatable()
            .help((model.sessionSubtitleID == 0 ? "Off" : model.currentSubtitleTitle)
                  + " — click to change; playback restarts at the current position")
            .keyFocus(.subtitles, radius: 12, menu: {
                if let probe, !disabled {
                    SubtitleMenuContent(probe: probe, inPlayer: true, state: model.subtitleMenuState(probe, inPlayer: true))
                }
            })
            .overlay(alignment: .topTrailing) { SubtitleTileButton(probe: probe) }
        }
        .disabled(disabled)
    }

    private var audioValue: String {
        let tracks = model.sessionTracks?.audioTracks ?? []
        guard let id = model.sessionAudioID, let t = tracks.first(where: { $0.id == id }) else { return model.currentAudioTitle }
        return TrackLabel.audio(t, in: tracks, stereo: model.sessionStereo)
    }

    /// "Off" as on the ready screen.
    private var subtitleValue: String {
        let id = model.sessionSubtitleID
        guard id != 0 else { return "Off" }
        let tracks = model.sessionTracks?.subtitleTracks ?? []
        let name = tracks.first { $0.id == id }.map { TrackLabel.subtitle($0, in: tracks) } ?? model.currentSubtitleTitle
        return name + SubtitleMenuContent.labelSuffix(model.shownSubtitleDelay)
    }
}

/// The playing session's audio menu, for the tile and for its keyboard menu.
private struct PlayerAudioMenu: View {
    @Environment(AppModel.self) private var model
    let probe: ProbeResult

    var body: some View {
        Picker("Audio", selection: Binding(get: { model.sessionAudioID ?? -1 }, set: { model.switchTracks(audio: $0) })) {
            ForEach(probe.audioTracks) { t in Text(Fmt.trackTitle(t)).tag(t.id) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        Divider()
        Toggle("Downmix to Stereo", isOn: Binding(get: { model.sessionStereo }, set: { model.switchTracks(stereo: $0) }))
    }
}

// MARK: - Skip intro

/// During the intro (from the file's chapters), in the footer slot. Return
/// and ⏭ run it too.
private struct SkipIntroButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            hint.hidden()               // balances the hint, so the button stays centred
            Button { model.runMarker() } label: {
                Label("Skip Intro", systemImage: "forward.end.fill")
            }
            .buttonStyle(AccentButtonStyle())
            .help("Skip the intro (Return or ⏭)")
            // Faded, not removed, so the button doesn't move when Return
            // belongs to a highlighted row or control.
            hint.opacity(model.returnRunsMarker ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.3), value: model.returnRunsMarker)
    }

    private var hint: some View {
        Text("or press Return").font(.callout).foregroundStyle(.washSecondary)
    }
}

// MARK: - Up next

/// Offered during the last minutes of an episode, in the footer slot, with the
/// countdown when it starts by itself.
private struct UpNextRow: View {
    @Environment(AppModel.self) private var model
    let next: NextEpisode

    var body: some View {
        let name = Fmt.name(next.displayName, next.nameInfo)
        // One line, as tall as the sleep timer it stands in for. The show is
        // the one playing, so the episode says enough.
        let episode = [name.episode, name.episodeTitle].compactMap { $0 }.joined(separator: " · ")
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Text(model.asksStillWatching ? "Still watching?" : "Up next").foregroundStyle(.washSecondary)
                Text(episode.isEmpty ? name.headline : episode)
                    .fontWeight(.semibold)
                    .truncationMode(.tail)
            }
            .lineLimit(1)
            .help(name.title)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            if model.autoNextAt != nil || model.goingToNext {
                Text(model.goingToNext ? "Starting…" : model.autoNextSeconds.map { "in \($0) s" } ?? "at the end")
                    .monospacedDigit()
                    .foregroundStyle(.washSecondary)
                    .fixedSize()
            } else {
                // Faded, not removed, so nothing moves when it goes.
                Text("Return plays")
                    .foregroundStyle(.washSecondary)
                    .fixedSize()
                    .opacity(model.returnRunsMarker && model.activeMarker == .credits ? 1 : 0)
            }
            Button(model.autoNextAt != nil ? "Cancel" : "Not Now") { model.dismissUpNext() }
                .buttonStyle(.borderless)
                .help("Stay with the credits (Esc)")
                .fixedSize()
                .disabled(model.goingToNext)
            Button { model.playNext() } label: { Label("Play", systemImage: "play.fill") }
                .buttonStyle(AccentButtonStyle())
                .fixedSize()
                .help(model.activeMarker == .credits ? "Play the next episode (Return or ⏭)" : "Play the next episode")
                .disabled(model.startingPlayback || model.goingToNext)
        }
        .font(.callout)
        .animation(.easeOut(duration: 0.3), value: model.returnRunsMarker)
    }
}

// MARK: - Health pill

