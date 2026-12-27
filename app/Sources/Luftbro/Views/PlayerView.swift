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
        let position = model.displayPosition ?? 0
        let tracks = model.sessionTracks
        let subtitle = tracks?.subtitleTracks.first { $0.id == model.sessionSubtitleID }
        let audio = session?.audio

        VStack(alignment: .leading, spacing: 18) {
            NowCard(fileName: session?.file?.name ?? model.probe?.displayName ?? "Untitled",
                    nameInfo: session?.file?.name != nil ? session?.file?.nameInfo : model.probe?.nameInfo,
                    poster: model.heroPoster,
                    detail: Fmt.clock(session?.file?.durationS),
                    badges: FormatBadges.make(width: session?.video?.width, height: session?.video?.height,
                                              hdr: tracks?.video?.hdr == true, videoCodec: session?.video?.codec,
                                              reencode: session?.video?.mode == "reencode",
                                              // Downmixed: the TV gets stereo, whatever the track has.
                                              audioCodec: audio?.outCodec ?? (model.sessionStereo ? "aac" : audio?.codec),
                                              channels: model.sessionStereo ? 2 : audio?.channels,
                                              subtitles: subtitle != nil))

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
                    FailureCard()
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
                case .connecting: Text("Connecting to \(name)…")
                case .pairing: Text("Waiting for the pairing code…")
                case .paused: Text("Paused")
                case .finished: Text("Finished")
                case .stopped: Text("Stopped")
                case .failed:
                    Text("Failed").foregroundStyle(.red)    // the card below says why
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

/// When playback failed: what went wrong, and the ways forward.
private struct FailureCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(model.live?.diagnosis?.headline ?? "Playback failed", systemImage: "xmark.octagon.fill")
                .font(.headline)
                .symbolRenderingMode(.multicolor)
            Text(model.failureReason)
                .font(.callout)
                .foregroundStyle(.washSecondary)
                .lineLimit(2)
                .textSelection(.enabled)
                .help(model.failureReason)
            HStack {
                Button("Try Again") { model.retryPlayback() }
                    .buttonStyle(AccentButtonStyle())
                    .disabled(model.startingPlayback)
                Button("Show Diagnostics") { model.showDiagnostics(.overview) }
                Spacer()
                Button("Done") { model.playerVisible = false }
                    .buttonStyle(.borderless)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.red.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.red.opacity(0.3)))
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
        // Symmetric: Stop and TV volume, small, at the two ends.
        HStack(spacing: 22) {
            Button { model.stop() } label: { Image(systemName: "stop.fill") }
                .buttonStyle(RoundButtonStyle(size: 34))
                .help("Stop (⌘.)")
                .accessibilityLabel("Stop")
                .disabled(!model.canControl)
                .opacity(model.canControl ? 1 : 0.5)
                .keyFocus(.stop, radius: 17) { if model.canControl { model.stop() } }
            Button { model.skip(-10) } label: { Image(systemName: "gobackward.10") }
                .buttonStyle(RoundButtonStyle(size: 56))
                .help("Back 10 seconds (←)")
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
                .help("Forward 30 seconds (⌘→)")
                .accessibilityLabel("Forward 30 seconds")
                .disabled(!canSkip)
                .opacity(canSkip ? 1 : 0.5)
                .keyFocus(.forward, radius: 28) { if canSkip { model.skip(30) } }
            VolumeButton()
        }
    }
}

/// TV volume: − / + in a small popover (also ⌘↑ / ⌘↓). On This Mac the
/// player's own volume: mute and a slider (also ⌘↑ / ⌘↓ and M).
private struct VolumeButton: View {
    @Environment(AppModel.self) private var model
    @State private var open = false

    var body: some View {
        let thisMac = model.playsOnThisMac
        let hasVolume = model.playsOnAppleTV || thisMac
        let usable = model.canControl && hasVolume
        // On a simulated device it stays clickable but dimmed: a click says
        // why (the same hint as ⌘↑ / ⌘↓) instead of doing nothing.
        Button {
            if hasVolume { open.toggle() } else { model.changeTVVolume(up: true) }
        } label: {
            Image(systemName: thisMac ? model.localPlayer.adjustments.volumeSymbol : "speaker.wave.2.fill")
                .contentTransition(.symbolEffect(.replace))
        }
            .buttonStyle(RoundButtonStyle(size: 34))
            .help(thisMac ? "Volume (⌘↑ / ⌘↓, M mutes)" : model.playsOnAppleTV ? "TV volume (⌘↑ / ⌘↓)" : "No volume on a simulated device")
            .accessibilityLabel(thisMac ? "Volume" : "TV volume")
            .disabled(!model.canControl)
            .opacity(usable ? 1 : 0.5)
            .keyFocus(.volume, radius: 17) {
                guard model.canControl else { return }
                if hasVolume { open.toggle() } else { model.changeTVVolume(up: true) }
            }
            .popover(isPresented: $open, arrowEdge: .bottom) {
                Group {
                    if thisMac {
                        VolumeRow(adjustments: model.localPlayer.adjustments)
                            .padding(12)
                            .frame(width: 240)
                    } else {
                        HStack(spacing: 12) {
                            Button { model.changeTVVolume(up: false) } label: { Image(systemName: "speaker.minus.fill") }
                                .buttonStyle(RoundButtonStyle(size: 40))
                                .accessibilityLabel("Volume down")
                            Button { model.changeTVVolume(up: true) } label: { Image(systemName: "speaker.plus.fill") }
                                .buttonStyle(RoundButtonStyle(size: 40))
                                .accessibilityLabel("Volume up")
                        }
                        .padding(12)
                    }
                }
                .environment(model)
            }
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

/// During the intro (from the file's chapters), in the footer slot. Space
/// runs it while it is new; ⏭ any time.
private struct SkipIntroButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            hint.hidden()               // balances the hint, so the button stays centred
            Button { model.runMarker() } label: {
                Label("Skip Intro", systemImage: "forward.end.fill")
            }
            .buttonStyle(AccentButtonStyle())
            .help("Skip the intro (⏭)")
            // Faded, not removed, so the button doesn't move when it goes.
            hint.opacity(model.markerTakesSpace ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.3), value: model.markerTakesSpace)
    }

    private var hint: some View {
        Text("or press Space").font(.callout).foregroundStyle(.washSecondary)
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
                // During the credits Space plays it, while the offer is new.
                // Faded, not removed, so nothing moves when it goes.
                Text("Space plays")
                    .foregroundStyle(.washSecondary)
                    .fixedSize()
                    .opacity(model.markerTakesSpace && model.activeMarker == .credits ? 1 : 0)
            }
            Button(model.autoNextAt != nil ? "Cancel" : "Not Now") { model.dismissUpNext() }
                .buttonStyle(.borderless)
                .fixedSize()
                .disabled(model.goingToNext)
            Button { model.playNext() } label: { Label("Play", systemImage: "play.fill") }
                .buttonStyle(AccentButtonStyle())
                .fixedSize()
                .help(model.activeMarker == .credits ? "Play the next episode (⏭)" : "Play the next episode")
                .disabled(model.startingPlayback || model.goingToNext)
        }
        .font(.callout)
        .animation(.easeOut(duration: 0.3), value: model.markerTakesSpace)
    }
}

// MARK: - Health pill

