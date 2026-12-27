# Luftbro — UI design

Native SwiftUI macOS app (macOS 14+, SwiftPM, no dependencies) in `app/`.
It talks to the Python backend only through the contract in `docs/API.md`.

## Principles

1. Calm by default, deep on demand. The main window is a player, not a
   dashboard. Everything needed to explain a failure exists, but lives in an
   opt-in Diagnostics drawer. Telemetry is *always* recorded (client ring
   buffers are fed by the `/api/state` poll whether or not the drawer is
   open), so opening Diagnostics after a failure shows the whole story. The
   poll runs every second while something plays, starts or pairs (and while
   paused with Luftbro in front); idle, every 5 s in front and 15 s behind
   other apps, and at once when Luftbro comes to the front or a command
   wants a quicker pace.
2. A first-party feel. Standard controls (Form/Picker/Toggle/Table/Menu,
   sheets, popovers), SF Symbols, system colors and materials, unified
   toolbar, menus with keyboard shortcuts.
   Dark only: the film's backdrop needs it, and one look gets all the polish.
   The film colours the picture parts (backdrop, timeline); controls keep one
   accent (`Brand`), with dark text on it.
3. Consequences in plain words: "Video is copied, not
   re-encoded — original quality, almost no CPU" instead of "mode: copy".
4. "Why did it fail?" is answered with a ranked list of causes and evidence
   from the backend, and charts whose reference lines say what "good" is.

## Windows and flow

### Main window (`Window "main"`, 480 pt wide, min 640 tall)

The TV is the screen, so the Mac shows a **remote** (`RemoteLayout`): one
480 pt column — now card, filmstrip timeline, big round transport,
audio/subtitle tiles — with the **library** under it. Always one column:
the window is exactly the column's width and only its height changes, so it
stays remote-shaped and looks the same on every screen (no side-by-side
layout for wide windows). No
`NavigationSplitView`: the library is a first-class panel under the remote.
Each file shows in one place: the film at the top (`topPath`) has no row in
the library, the next episode has the **Next** row, everything else is under
**Recent**. Recent dims while something plays and brightens under the pointer
or with ↑ / ↓ (not with Increase Contrast). The Diagnostics drawer
slides up under everything.

Keyboard: ↑ / ↓ move a highlight through the library in screen order (Next,
then Recent), playing or not; ↑ from the first row and Esc go back to the film
at the top. The highlight never loads a file: a loaded file moves to the top of
the window, and the rows would shift at every step. Return plays the
highlighted row, else the file at the top, resumed. While something plays, a
highlight goes after 8 s without a list key (and with Space), so that a Return
much later can't replace the film on the TV. Esc (`stepBack`) drops the
highlight, else the Up Next countdown, else goes back to what plays. Play
pressed while a file is being read starts that file, once read. Space pauses what plays,
always; with nothing playing it does what Return does. TV volume is
⌘↑ / ⌘↓ (as in Music; one step per 0.15 s while held), listed in the
TV menu. Return only acts when there is a file to
play (else it stays with the default button, e.g. Choose File…). Space works in
the main and This Mac windows only, and leaves text fields, tables and a button
focused with Full Keyboard Access alone; ⌘ + arrows in a text field edit the
text instead of skipping or changing the volume; ⌘← / ⌘→ skip only with the
playing picture in front; ⌘. doesn't stop playback while the PIN sheet is up.
Plain keys (arrows, H / J, M, Space) are the key monitor's alone: the
Playback menu lists them with the key in the title but has no shortcut for
them, since an enabled plain-key shortcut would take the key from a text
field. They work with Diagnostics open; a focused Diagnostics table keeps
only ↑ / ↓ (Esc hands the keys back), a text field keeps everything.
In the This Mac window AVKit's J / K / L shuttle keys are swallowed (J is the
subtitle nudge when it applies) and the player's rate is held at 0 or 1×, so a
stray L can't have it playing at 2×. In the This Mac window the picture (`KeylessPlayerView`) never takes the keys,
and Space, ← / → and ↑ / ↓ bring up the control bar. Library rows are one
VoiceOver button each (selected state, a Play action). The library keeps its order while the app runs: new files go on
top, what was played moves up at the next launch, and the backend never moves a
listed file on opening. While another file is at the top, what plays has a row
of its own (play badge, live progress; clicking it shows the player). *Next* is
the episode after the one at the top, the same before and after Play, so
pressing Play moves nothing.
Switching files keeps the current remote until the next is read, and the
film's backdrop has a fixed height (`RemoteLayout.backdropHeight`), so neither
collapses and regrows.

The toolbar carries the TV choice, so the remote doesn't say it again at its
top: the TV menu at the left (where it plays: "Play on" while
playing, the picker with a reachability dot when ready; TVs first, This Mac last and only
chosen by itself when no TV is found), Open and
Diagnostics at the right. The TV picked there is global: every file plays on
it (a file's history keeps its tracks, not its TV), and it is remembered
across launches. The Diagnostics glyph gets a coloured dot when the
stream has a problem (none while healthy) and bounces once when it worsens.
The window title isn't drawn (macOS 15+): the now card says what is on.

**Remote, playing** (`PlayingRemote`): the now card: poster tile, show name, "Season 1 · Episode 3" and the episode
title (from the backend's `name_info`; `Fmt` parses the file name only as a
fallback, e.g. in mock mode), when it ends ("Ends 22:41", which holds still for
differences under 20 s), and badges for 4K, HDR and "Re-encode" (orange). Codecs
and channels are in the track menus and Diagnostics. The **filmstrip** is the timeline: frames from the preview
thumbnails across the episode, played part dimmed, a white playhead, prepared
(grey) and TV-buffered (accent) on a 2 pt line under it; hovering or dragging
lifts an enlarged frame + time above the pointer (on demand only), `seek` on
release (the model holds the target until the TV gets there). Times and the
phase in plain words (only when not simply playing) under it. Transport: big
round −10 / play-pause (filled) / +30, small stop. Audio and subtitle tiles
re-POST `/api/play` at the current position. The subtitle menu opens with
Fix Subtitle Timing and the Delay submenu, above the tracks, so a long track
list can't push them out of sight; the menu reads a snapshot (`SubtitleMenuState`), not the model,
so the once-a-second state updates don't rebuild it and close the submenu.
Find Subtitles Online (`SubtitleSearch`, `SubtitleSearchSheet`, backend `opensubs.py`)
is a sheet with a fixed height: sign-in, then results. A search only runs when
the user opens the sheet or changes its language. The credit to
OpenSubtitles.com is a condition of their API. The backend keeps the sign-in
(`opensubtitles.json` in the config folder, 0600) and renews the day-long token
by itself; the keychain would lose it at each update of an ad-hoc signed app. On a
film without subtitles the tile says "Find online" where "Fix timing" goes.
Fix Subtitle Timing (also "Fix timing" on the tile itself, `SubtitleTileButton`;
`AppModel+Subtitles`, backend `subsync.py`,
`/api/subsync`; also in the Playback menu, by Subtitles Earlier / Later): for a text track (or picture subtitles read
as text) the backend listens to three five-minute stretches of the audio
and finds the delay that puts the speech inside the subtitles, and for
subtitles that drift a stretch as well (`subtitle_scale`: cue times × it,
then the delay; usually a frame-rate ratio such as 25/23.976); the app
polls, then sets both through the usual restart. While it runs the item
reads "Fixing Subtitle Timing…" (disabled) and one line says so in place: the player's
status line (the hint slot ⌘↑ / ⌘↓ use), or the note under the ready
screen's tiles; the outcome takes the same line for a few seconds
("Subtitles moved 2.4 s later", "Subtitles stretched 4.3 % to fit (made
for 25 fps)", "The subtitles drift in a way no stretch fits…", "Couldn’t
tell…"); the player's line leaves out the delay and the reason, which don't
fit between the times. Nothing else moves, and nothing is applied when the backend isn't
sure. A stretch shows in the Delay submenu as a disabled line ("Stretched
4.3 % to fit (made for 25 fps)") with **Use the File’s Timing** under it,
which drops the stretch and the delay; the delay picker and H / J move the
delay on top of a stretch and leave it in place. Delay and stretch are kept
per file (UserDefaults, and the backend's history) and carried over to the
series' next episode together.
**Skip Intro / Next Episode**
(`AppModel+Markers`, probe `markers` from named chapters, backend
`markers.py`): during the intro a prominent Skip Intro button takes the
sleep timer's footer slot (nothing moves; it seeks to the intro's end), and
from the start of the credits the Up Next row shows (from chapters, else
found by the backend: credits in the picture, the intro by matching its sound
with the nearest episodes; `/api/markers`, polled while the episode plays; only when they are unknown: the last 2½ min, so short credits
don't put Up Next over the final scene; Next Episode follows the row exactly).
The timeline marks them too: a thin white band (with a shadow, for any
colours) along the strip's top edge over the intro and the credits, "· Intro"
/ "· Credits" in the hover time, and in its VoiceOver value. The ready
screen shows the chapters' and whatever was already found for the file. Return runs it
while it shows ("or press Return", faded while Return belongs to a highlighted
row or a focused control); ⏭ (F9, Control Center, `nextTrackCommand`)
runs it whenever it shows, else skips +30 s. In the This Mac window the same
button sits at the bottom right above the control bar, as on the streaming services, and
takes clicks while the bar is hidden; subtitles move up past it. **Touch
Bar** (`Support/TouchBar`, AppKit, set on `NSApp` so a text field's own bar
wins): one full-width custom item, a gradient from the accent (a deep shade: titles there are white) to black
(an OLED strip, kept dim), with title, −10 / play-pause / +30, Skip Intro /
Next Episode and the time. It follows the model (Observation) only while
`NSTouchBar.isVisible`, so on a Mac without a Touch Bar it costs nothing. **Up
Next** (last 2½ min of an episode, or from the credits) is one line in the same footer slot, so nothing moves: Play (same TV, tracks matched by language/title)
or Not Now. It starts by itself (`AppModel+AutoNext`, off switch in Settings and the
Playback menu): 10 s after the credits are met when their start is known, else 2 s
before the end; the countdown follows the film's position, so a pause holds it. Cancel drops it for that file. After
three in a row without input on the Mac or a pause, the row says "Still watching?"
and waits. The sleep timer carries over between the episodes. An episode left in
its credits is saved as watched (`previous_watched`). The next episode — from Play or loaded at the
end — gets the audio/subtitle languages and stereo the session actually
played (a forced subtitle track only stands in for a forced one), unless it
was left part-way with tracks of its own. A file with neither history nor series
choices starts with the subtitles last picked in a menu, by language
(`SubtitleMemory`; only a pick counts, not a file's default). "Up next after …" on its ready
screen goes once something plays. **Media keys / Control Center / AirPods**
(`NowPlaying`) drive the same transport.

**Backend trouble**: a start that fails is tried once more before anything is
said, and a backend that stops by itself is started again unless that happened
in the last minute. Each failure is logged (`com.luftbro.app`, category
`backend`, in Console).

**Window closed**: the film goes on (`AppDelegate`); the Dock icon opens the
window again and its menu has Pause and Stop. When playback ends with the
window closed the app quits. Quit and an update's Install ask first while
something plays, except when the Mac logs out or shuts down.

**When playback fails** the footer slot says why in one line (`FailureLine`,
the raw error under Details), so nothing moves, and the big button tries
again. A file that can't be opened leaves the loaded one in place.

**Remote, ready** (`ReadyRemote`, a file loaded, nothing plays until Play):
the same layout (the TV picker is in the toolbar), the filmstrip has the playhead at the resume point ("Stopped at 27:10 ·
yesterday"); a click there only moves the start ("Starts at 41:10", Undo, "Play from 41:10"), one primary **Resume 27:10** (or **Play** / **Pair & Play**) with
**Start Over** beside it, the same tiles, and one quiet cost line ("Video will
be re-encoded", "Audio is converted") with details in a popover. When the search found no TV
the same slot says so, with what to check (`NoTVNote`). At launch it shows the newest
file, or the next episode if that one was watched to the end.

Frames show everywhere (posters, film roll, scrub preview), unwatched parts
included: a "no spoilers" rule that hides frames from unwatched parts hides
most of the timeline after a few jumps. Posters fall back to a neutral tile
("S1 · E4" or the title's initials) only while thumbnails don't exist yet.
The now card's picture is what the backend chooses for the file (`poster` in
`GET /api/thumbs`): its cover art, else its title card (the frames around the
end of the intro, or a film's opening minutes, read with the OCR helper and
matched against the title), else its best-lit, most colourful frame. Until
the choice arrives, the frame at the resume point (else 10 % in) shows; the
better picture then replaces it with one soft crossfade (`PosterTile` draws
through `FadingImage`), and the tile never changes size.

**Library** (`LibraryPanel`, titled *Recent*): one list (from
`GET /api/recent`: played and merely opened files; 10 rows, up to 50 after a
quiet "Show All (N)" row under them, collapsed at launch; what plays keeps its
row past the tenth). A show has one row, at the episode played last or the one
after it (`next` in the answer), and none while the film at the top belongs to
it; a row watched to the end drops out after two weeks. The history keeps every
entry. Rows: poster (the file's
chosen picture, else a frame from a watched part; only if thumbnails already
exist — `thumbs?make=0`; the stack is lazy, so only rows near the screen ask), show + "S1 · E2" and the episode's title, or cleaned
title, "Watched" / progress + time left / "Not started". Click loads the file
into the ready view; **double-click plays it** at its resume point on the TV
picked in the toolbar; context menu: Resume/Play, Start Over, Show in Finder, Remove from Recent (also
⌫ on the selected row), which deletes the history entry and its resume point,
never the video; for a show, those of all its episodes. ⌘Z, or Undo beside the
heading for 8 s, restores them. Not offered for what plays. A removed file that is loaded
stays loaded without the resume offer, and ↑ / ↓ go on from where its row was;
while something plays the highlight moves to the next row. A removed file is
not suggested again until the next launch or until it is opened.

While another file plays, the ready remote shows a "Now playing ›" pill back
to it. Reachability is re-probed when Luftbro comes to the front and every
30 s while it stays there (not behind other apps); a user's explicit TV
choice is never overridden. *Launch restore*: the newest resumable history
entry is loaded (never auto-played). When an episode is watched to the end,
the next one is loaded ready to play. Pairing (Apple TVs only; a Google Cast
TV needs none) uses a PIN sheet; after success the pending Play continues. Empty state: dashed drop target ("Drop a video or
press ⌘O") above the library.

**This Mac** (`Store/LocalPlayer`, backend `local_player.py`): a device that is
always listed (after the real TVs). The session runs unchanged; instead of an
Apple TV, an `AVPlayerView` window ("This Mac", the film's shape from `presentationSize`, width and position remembered) plays
`state.local_player.url`, applies the queued commands (pause / resume / seek /
stop; acked by id) and POSTs what AVPlayer sees about once a second (every
5 s while paused, at once on commands and changes) to
`/api/local/report` (timer in the common run-loop modes: an open menu or
⌘O panel must not silence it — the backend fails the session after 10 s
without a report), which the backend turns into the same playback-info an
Apple TV sends. "Waiting for data" and the rate come from `timeControlStatus`
(`isPlaybackBufferEmpty` goes stale after seeks). The session's subtitle
rendition is selected explicitly, and Luftbro draws it, not AVKit
(`AVPlayerItemLegibleOutput`, `suppressesPlayerRendering`; `PlayerSubtitles`):
drawn in the picture, the control bar would cover the lines and the picture
filters would dim them. The lines sit at the bottom and move up above the bar while it
shows; cues placed in the top half (WebVTT `line:`) stay at the top; italic,
bold and underline are kept. The window is ordered front without
becoming key, so Space and the arrows stay with the main window until the
user clicks it or goes full screen (double-click or the bar's button; Esc
leaves it from any window). AVKit's own controls stay off (they would act behind
the session's back); Luftbro's control bar (`PlayerControls`: −10 /
play-pause / +30, scrubber with times, stop, audio and subtitle menus as on
the remote's tiles, full screen) fades in when the
mouse moves and out after 2.5 s idle (kept while paused or hovered), the
pointer hiding with it over the picture. In full screen, where there is no
title bar, the name of what plays shows at the top left with it
(`PlayerTitle`; cues placed at the top move below it). It sends the remote's commands. Its
hosting view reports only its intrinsic size: the default min/max sizing
would constrain the window and keep the picture small in full screen.
Picture & Sound (`PlayerAdjustments`, the bar's slider button; kept in
UserDefaults `thisMac.*`): brightness (a gamma curve), contrast, saturation,
Fit / Fill (`videoGravity`) and the player's own volume and mute (also the
remote's volume button, ⌘↑ / ⌘↓ and M while This Mac plays). An HLS stream
ignores `AVVideoComposition` and `AVAudioMix`, so the picture is adjusted with
Core Image `contentFilters` on the video view; a filtered layer loses HDR
highlights, so at the neutral settings there are no filters at all.
Next Episode and track changes start a new stream, and the backend
publishes it only once it's ready: the window stays (black, still full
screen) until it arrives, for up to 45 s, instead of closing in the gap.
Closing the window = Stop. A failure refreshes Recents. Resume history is
saved (unlike the simulator). Not in mock mode.

### Diagnostics drawer (opt-in)

Toggled with View ▸ Show Diagnostics (⌥⌘I; ⌥⌘D
is taken by macOS for Dock hiding), the toolbar button, or the
indicator popover. When the screen has room beside the window, it opens as
a 520 pt panel that slides out from beneath it (`DiagnosticsSidePanel`: a
borderless child window ordered below the main one, tucked 8 pt under its
edge, 14 pt shorter at top and bottom; right if there's room, else left;
it follows the window and its height; it can take the keys, as the main
window, but never becomes main, so the main window stays active). The main
window never changes size, so the remote and the toolbar buttons don't move
(widening it would move the Diagnostics button ~520 pt and slide the remote).
Otherwise, and in full screen, as a drawer under the remote, resizable from its top edge
(height remembered) and top-aligned, so a short window cuts a pane's bottom,
never its tabs. Optional
Settings toggle "Open Diagnostics automatically when playback fails"
(default off). While it is open the app POSTs `/api/telemetry
{"level":"detailed"}` (1 Hz latency probe), and `basic` when it closes.

Header: tabs **Summary · Charts · Segments · Events** (problem counts in the
titles), the one-line verdict (status glyph + headline) on every tab, Copy
Report, close.

- **Diagnosis banner**: status color + symbol (phase appended only when it
  adds information — never "FAILED · FAILED"), headline, the raw
  `session.error` in a selectable monospaced box with a Copy button (the
  duplicate "Error: …" details line is hidden), details, Apple TV
  `playback.error` / `prep.error` in red, and *Likely causes* ranked by
  confidence with a confidence bar, percentage ("ruled out" < 5 %) and
  evidence. Collapsed to a one-line summary when status is ok.
- **Summary**: the diagnosis banner, then **KPI tiles** (6 across, 3×2 when narrow): Throughput (avg10, now, needed,
  recent segment speed), TV buffer, Prep headroom / Done, Round trip (avg,
  loss), Stalls (count, total), HTTP (errors, client aborts). Each has a
  status glyph and a colored edge when warning or worse. Throughput health
  is judged by *segment delivery speed* (realtime ratio of recent segments),
  because a full TV buffer idles the link on purpose: low average throughput
  with a full buffer is not a problem.
  A collapsed *Stream details* row holds video mode, bitrate, prepared
  segments, stream URL, telemetry level and the TV's last report.
- **Charts**: timeline charts (Swift Charts; range picker 1 / 5 / 15 min / Session;
  long ranges are bucketed to ≤ 600 points — mean for rates, min for
  buffers, max for RTT). All charts share the x-domain and one hover
  crosshair; each card's header reads out its value at the hovered second.
  1. *Throughput to Apple TV*: per-second area (bursts clipped at 3× the
     bitrate so the reference stays readable) + 10 s average line + dashed
     "needed" rule at `stream_bitrate_bps`.
  2. *TV buffer ahead* (s) with stall intervals (`tv_buffer_empty`) as red
     bands.
  3. *Round trip* (ms): line through measured samples (works at 1 Hz and at
     the 5 s "basic" rate), red × for timeouts. A missing RTT is a gap, not a
     timeout — see contract note below.
  4. *Prep headroom* (s) with a 2-segment danger rule; caption says when the
     whole file is prepared (encoder ruled out).
  5. *ffmpeg speed* (× realtime) with a 1× rule. (Separate charts instead of
     a dual axis.)
- **Segments**: summary (sent / fast / marginal / too slow-failed / median
  ratio), a bar per segment of *time to send* vs. the dashed segment
  duration (6 s = realtime; green ≥ 1.5×, yellow 1–1.5×, red < 1× or
  failed), and a `Table` of requests (time, segment, kind, status, size,
  send time, Mbit/s, realtime ×, error); filters "Segments only" /
  "Slow or failed only"; ⌘C copies selected rows, Copy copies all visible.
- **Events**: newest first, level filter (All / Warnings & Errors / Errors),
  source menu, "This session only", search, ⌘C / Copy.
- **Copy Report** (⇧⌘C): plain-text summary for sharing (session, diagnosis
  + suspects, playback/prep/network numbers, recent warnings/errors).

## Visual language

- **Ambience**: the remote sits on a soft wash of its poster frame (else the
  film's palette), from under the toolbar (macOS 15+: the window's
  background, toolbar background hidden) fading into the window where the
  library starts, which is on the plain window. It is veiled enough for the
  title's secondary text to stay readable on a bright scene. The wash is blurred once on a 48 px copy (`Ambience`), then
  drawn as a plain image — no live blur (see Engineering notes). Pictures are
  cut to 16:9 first (films are 2.39:1 to 16:9, and each filled at its own
  scale would zoom the background in and out between titles) and change with a
  Core Animation fade (`FadingImage`), never a SwiftUI insert/remove
  transition, which briefly lays the new picture out at another size. Over its top
  a softened frame (blurred once at 480 px) shows the scene behind the now
  card, fading out by the timeline: the most colourful frame of the five
  minutes where the file was first shown (not the poster's — no echo, no
  spoilers), chosen once per file, so the colours stay put while it plays. The whole backdrop fades to transparent at its bottom, so
  it meets the library without a seam whatever the window colour is (on
  macOS 26 it differs from `windowBackgroundColor` and is translucent).
- **Accent**: one teal for every film (`Brand.tint`): Play / Resume, progress,
  the selected row, switches. No status uses it (green, orange and red say how
  playback is doing), and text on it is dark (`Brand.ink`,
  `AccentButtonStyle`): white would be below 2:1. No glows or shadows of light
  under buttons; size says what is primary.
- **Timeline**: 32 pt, the palette at 60 % saturation, the played part dimmed
  by 65 %, so position reads before colour.
- **Device icons** (`DeviceIcon`): AirPlay's symbol, the Cast mark, or a Mac;
  the protocol's name is only in tooltips and for VoiceOver. A TV with both is
  listed twice, Cast first, the AirPlay row with "no subtitles".
- Launch: the window opens in last run's colours (`SavedLook`: the frame,
  poster and palette saved on quit, with the remote's size) and shows only
  them until the backend runs and the restored file has its poster frame
  (at most 1.5 s); then the remote fades in at once. "Starting Luftbro…"
  appears only if that takes over 1.2 s. No piece-by-piece filling in.
- Surfaces have a little depth instead of flat fills: a top-to-bottom
  gradient with a hairline edge (transport buttons, tiles), soft shadows under
  posters and the play button; small-caps section captions (AUDIO, NOW PLAYING).
- Status colors are reserved for state and always paired with a symbol:
  good = green `checkmark`, warning = yellow `exclamationmark.triangle`,
  serious = orange `exclamationmark.octagon`, critical = red `xmark.octagon`.
- Series colors are identity only, one per measure, consistent between tiles
  and charts: throughput blue, buffer teal, headroom indigo, ffmpeg purple,
  RTT cyan; references are secondary-ink dashed rules; incidents (stalls,
  timeouts) are red.
- Text stays in primary/secondary ink; axes carry units (Mbit/s, s, ms,
  × realtime); grids are faint; every multi-mark chart has a small legend.

## Keyboard

⌘O open · ⌘↩ play/resume · Space pause/resume · ← / → skip −10 / +10 s ·
⌘← / ⌘→ skip −30 / +30 s · H / J subtitles −0.5 / +0.5 s · ⌘. stop · ⌘R scan for Apple TVs · ⌥⌘I
Diagnostics · ⇧⌘C copy report.

Space and plain arrows are handled by a local key monitor, only in the main
window while the player is shown and never when a text field has focus
(Diagnostics tables and search keep their arrows). Skips use
`/api/control {"action":"skip","seconds":±N}` (in place on the TV): clicks
and key presses within 300 ms of each other are merged into one request
(3 quick → presses = one +30 s); a held arrow key accumulates its repeats
and sends once, 300 ms after it is released,
the scrubber jumps optimistically at once and `/api/state` corrects it, and
a small "+30 s" bubble above the playhead fades after 0.8 s. The transport
buttons (−10 / +30) use the same path. The Playback menu lists all skips.

## Engineering notes

- Staying connected: the Apple TV fetches every segment from the Mac, and
  nobody touches the Mac while watching, so left alone macOS would idle-sleep
  it mid-film (display off, "Idle Sleep" 5 s later) and the AirPlay connection
  with it. While a session streams (not while paused) the app holds a
  `.userInitiated` activity (`SleepGuard`: PreventUserIdleSystemSleep; the
  display may still sleep; the lid still sleeps the Mac). While playing on a
  TV the screen is darkened, not slept (`ScreenDimmer`, `AppModel+DarkScreen`,
  the switch beside the sleep timer, ⇧⌘D, Settings): a black colour table and
  the built-in backlight at 0 through DisplayServices, with the display kept
  awake so the playback keys reach the app instead of waking it (a sleeping
  screen swallows that key). The mouse, a click (swallowed) or another key
  restores it, modifiers included except ⌘ (half of ⌘← / ⌘→ and ⌘↑ / ⌘↓);
  keys in other apps through the system's time since the last key-down or
  modifier change, checked every 0.25 s while dark: no Input Monitoring
  needed; Play after a pause, or 15 s idle with Luftbro in front, darkens it
  again after a 2.5 s notice. While dark the poll runs every 5 s. A helper,
  the app's own executable with `--restore-brightness-after <pid>`, sets the
  brightness back if the app ends while dark. A connection lost
  anyway (Wi-Fi drop, the lid) is retried from the TV's last reported position
  after 1, 3, 5, 10, 20 and 30 s (`RECONNECT_DELAYS`, the MediaRemote connection
  reopened too; a connection that played 60 s gets the full set again), shown
  as "connecting". The status poll tells a stop on the TV (it closes the
  connection: the end) from a lost one by the silence before it: no answer for
  over 8 s of wall clock (monotonic time stands still while the Mac sleeps).
  The play queue (tvOS 18+) tells them apart the same way: the TV closes it
  when another app takes its playback over too, and reconnecting would send
  the film again and take the screen back from that app.
  A Google Cast TV (backend `cast.py`) has neither: its receiver's media
  status says the media ended (the film's end, Stop on the TV's remote,
  another app or sender taking over), and a connection down for over 8 s
  counts as lost and is retried the same way, loading the stream again.
  The end is logged with how the TV signalled it (closed connection, five
  reports without media, the queue's "stopped", or the receiver's idle
  reason) and its last reported state; before the last 5 % of
  the film that is a warning, so it shows in the copied Diagnostics report.
- `Backend` protocol with `LiveBackend` (spawns
  `.venv/bin/python -m luftbro serve --api-port 0` in `LUFTBRO_BACKEND_DIR`,
  parses `LUFTBRO_READY`, keeps stdin open, shows stderr tail on failure,
  closes stdin + SIGTERM on quit; `LUFTBRO_API_PORT` attaches to a running
  backend) and `MockBackend` (`--mock` / `LUFTBRO_MOCK=1`).
- Activity Monitor: the backend runs as "Luftbro Backend" — a copy of the
  venv's Python launcher in `~/Library/Caches/luftbro/bin`, refreshed when
  Python changes, pointed at the venv with `__PYVENV_LAUNCHER__` (plain
  `.venv/bin/python` if it won't start). ffmpeg and `luftbro-ocr-*` run under it.
- `LUFTBRO_LOCAL_ONLY=1` (automated test runs): the backend never scans for
  Apple TVs and refuses to play to anything but This Mac or a simulated device.
- Housekeeping: work dirs go when a session ends (and stale ones at startup);
  thumbnails keep 40 files' worth; cached subtitle texts keep the 200 most
  recently used; only the current OCR helper build is kept.
- Decoding is lenient: optionals everywhere, enum-like fields as strings
  mapped with fallbacks, lossy arrays for samples/requests/events.
- Ring buffers: samples (4 h), requests (8000), events (3000); samples and
  requests reset when `session.id` changes (a track switch is a new session);
  events persist across sessions.
- Mock: 4 Apple TVs (online paired + last used, online needs pairing — any
  4-digit PIN works, not responding, offline), probe with 4 audio / 5
  subtitle tracks (one PGS), 3 recents (mid-way with resume — restored on
  launch, watched, 10 % in). Playback runs preparing → connecting →
  buffering → playing; ~60 s in the Wi-Fi degrades (segments < 1×
  realtime, RTT spikes and timeouts, a client abort, buffer drains, one
  stall; diagnosis warning → failing with network as top suspect) and
  recovers at ~105 s. Picking the PGS subtitle switches to a ~1.4× re-encode.
  `LUFTBRO_MOCK_SPEED=N` runs the simulation faster,
  `LUFTBRO_MOCK_AUTOPLAY=1` starts playing the sample file at launch,
  `LUFTBRO_MOCK_FAIL=N` makes the session fail N sim-seconds in (with a
  `session.error` message) to exercise the failure UI, and
  `LUFTBRO_MOCK_RECENTS=N` fills the history up to N files.
- Thumbnails (`Store/Thumbnails`): one `Thumbnails` object follows the
  file on screen (the playing file in the player, else the loaded one),
  polls `/api/thumbs` until `done`, and loads JPEGs on demand into a ≤ 240
  image cache; `image(at:)` returns the nearest loaded frame while the exact
  one loads, so hovering never flickers. No live SwiftUI blur, materials or
  repeating symbol effects over large areas: any animation redraws the whole
  layer every frame (a pulsing glyph over a live blur keeps the main thread
  ~65 % busy and stalls the UI). Mock mode draws its thumbnails.
- `LUFTBRO_SNAPSHOT_DIR` / `_PLAN` / `_FULL` / `_SIZE` / `_QUIT` /
  `_HOVER`: in-app window capture to PNG (diagnostics tab names open the
  drawer on that tab; `_HOVER=0.3` pretends the pointer hovers the filmstrip
  at 30 %), plus `do-arrowright…` / `do-pause` steps; `LUFTBRO_MOCK_START=2600`
  makes mock autoplay start near the end (Up Next) (development aid; known
  limits: Form/List content and some materials render blank).

## Contract notes

- RTT timeouts: with the 5 s "basic" probe rate most seconds are simply not
  probed, so a missing `rtt_ms` is a gap, not a timeout. The app treats a
  second as a timeout only if `rtt_timeout: true` is present, or — as a
  fallback — if `rtt_ms` is an explicit `null` *and* a `network`
  warning/error event is within ±1 s.
