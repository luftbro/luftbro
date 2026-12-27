# Using Luftbro

[Back to the README](../README.md)

- [Opening a file](#opening-a-file)
- [Picking an Apple TV](#picking-an-apple-tv)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [The timeline](#the-timeline)
- [Skip Intro and Next Episode](#skip-intro-and-next-episode)
- [Audio and subtitles](#audio-and-subtitles)
- [Sleep timer](#sleep-timer)
- [Darken Mac screen](#darken-mac-screen)
- [Volume, media keys and the Touch Bar](#volume-media-keys-and-the-touch-bar)
- [This Mac](#this-mac)
- [Diagnostics](#diagnostics)
- [Updates and settings](#updates-and-settings)

## Opening a file

<img src="screenshots/ready.png" width="300" align="right" alt="A file loaded and ready: the timeline with the playhead at the resume point, Resume and Start Over buttons, audio and subtitle tiles, the next episode with its play button, and Recent below">

Open a video by dropping it on the window, with ⌘O, or from the library. It
opens ready to play, with **Resume** and **Start Over** if you've watched part
of it, and nothing starts until you press Play. Double-click a file in the
library to start it straight away. Above the timeline you see what's playing
and when it ends, with 4K, HDR and Re-encode (the video has to be converted)
where they apply.

The next episode of the show is right under the remote, with a play button.
*Recent* below it holds the other films and shows you've played or opened, with
how far you got; it dims while something plays, until the pointer is over it. A
show has one row, at the episode where you go on, and what you've watched to the
end drops out after two weeks. It shows ten rows; *Show All* has the rest, and
*File → Open Recent* lists single files. To take a row off the list, right-click
it and choose *Remove from Recent*, or highlight it with ↑ / ↓ and press ⌫. That
also forgets where you stopped, for a show in every episode; the videos stay on
the disk. *Undo* beside the heading, or ⌘Z, brings the row back.

Luftbro opens with the last file ready to play, or with the next episode if
you watched that one to the end.
When an episode ends, the next one is loaded ready to play, and from the start
of the credits *Up next* under the tiles offers to play it. It goes on
by itself: ten seconds into the credits when Luftbro knows where they start, else at the
end. *Cancel* stops that, pausing holds it, and *Playback → Play Next Episode
Automatically* turns it off. Only the same show's next episode in the folder is
played. After three in a row with no sign of you it asks *Still watching?* and
waits. The sleep timer still stops playback at its time.

When Luftbro has to prepare a file before it can play, the ready screen says
why (for instance "Video will be re-encoded"), with the details in a popover.

<br clear="right">

Closing the window doesn't stop a film on the TV. Click Luftbro in the Dock to
get the window back; its Dock menu has Pause and Stop. With the window closed,
Luftbro quits when playback stops. Quitting during a film asks first.

If playback stops because of a problem, a line under the tiles says what
happened, with more under *Details*. The big button tries again from the same
place.

## Picking an Apple TV

The TV picked in the menu at the top left is where everything plays,
whichever file you start, until you pick another. You can move playback to
another TV in the middle of a film. This Mac is last in the menu and is only
used when you pick it or there is no TV. If yours isn't listed, use *Scan for TVs*
(⌘R) in that menu; *No TV found* under the tiles lists what to check.

The first time you play to an Apple TV, it shows a PIN to type into Luftbro. If
the PIN is wrong, the TV shows a new one.

TVs with Google Cast built in (LG, Sony, Philips, Android and Google TV) are
listed too, and need no PIN. They play the same stream, subtitles included.
Many of them also have AirPlay. Such a TV is in the menu twice, with the Cast
icon first and the AirPlay icon after it, so you can pick either; over AirPlay
these TVs never show the subtitles, and the menu says so. Stop in Luftbro closes its player on the
TV. When the TV ends playback itself (Stop on its remote, or another app
taking over), Luftbro stops too, and Resume picks up from there.

## Keyboard shortcuts

The same list is in the app under *Help → Keyboard Shortcuts* (⌘/).

### Playing

| Keys | Action |
|---|---|
| Space | Pause / resume what's playing, always; with nothing playing, play the file at the top, or the highlighted one |
| ← / → | Back / forward 10 s (quick presses add up) |
| ⌘← / ⌘→ | Back / forward 30 s |
| ⌘↩ | Play / resume the loaded file |
| ⌘. | Stop |
| Return · ⏭ (F9) | Skip Intro / Next Episode, while the button shows |
| H / J | Subtitles half a second earlier / later (as in VLC; quick presses add up to one restart) |
| ⌘↑ / ⌘↓ | Volume: the TV's, or This Mac's |
| M | Mute / unmute This Mac |
| ⇧⌘D | Darken the Mac's screen while playing on a TV: on / off |

### Library

| Keys | Action |
|---|---|
| ↑ / ↓ | Highlight the previous / next file: Return plays it. While something plays the highlight goes after a few seconds |
| Esc | Drop the highlight; else cancel the countdown to the next episode; else go back from another file to what plays |
| ⌥↑ / ⌥↓, Home / End | First / last file |
| Page Up / Page Down | Five files up / down |
| Return | Play the highlighted file, else the one at the top |
| ⌫ · ⌘Z | Remove the highlighted file or show from Recent (the videos stay on the disk) · undo |
| Tab / ⇧Tab | Move between the buttons, menus and the library: Return uses one, Esc goes back |

### This Mac window

| Keys | Action |
|---|---|
| Double-click | Full screen (Esc leaves it) |
| Move the mouse | Show the controls (in full screen also what plays) |

### App

| Keys | Action |
|---|---|
| ⌘O | Open a video |
| ⌘R | Scan for TVs |
| ⌥⌘I | Show / hide Diagnostics |
| ⇧⌘C | Copy the Diagnostics report |
| ⌘/ | The list of shortcuts |

## The timeline

Hover the timeline to see a frame and its time; click or drag to jump. On the
ready screen that picks where Play will start; nothing starts by itself. The part you've watched is
dimmed. Thin bright marks along the top edge show where the intro and the end
credits are, and hovering there says "Intro" or "Credits".

[How the colours are chosen](how-it-works.md#the-colour-timeline).

## Skip Intro and Next Episode

A Skip Intro button shows during an episode's intro, and Next Episode when the
end credits start. Return or ⏭ (F9, or the media key) presses it; Space only
ever pauses. Luftbro takes the intro and credits from the
file's chapters, or finds them itself when there are none
([how](how-it-works.md#finding-the-intro-and-the-credits)).

## Audio and subtitles

Change them from the two tiles, before or while playing. Playback restarts at
the same spot. The audio menu also has *Downmix to Stereo*.

Text subtitles work: SRT, ASS and WebVTT inside the file, and `.srt` files next
to the video or in a subfolder like `Eng/` or `Subs/`, also when they're named
by language only, as in `Subs/English.srt` or `Subs/SDH.eng.srt`. A film alone
in its folder also gets a subtitle file named for another release of it, like
`Film.2026.WEB-DL-English.srt` next to `Film.2026.WEBRip.mp4`. Blu-ray
picture subtitles (PGS) work too: they're read as text with the OCR built into
macOS, which takes about ten seconds the first time for each file.

If the subtitles are out of sync, **Subtitles → Delay** shifts them earlier or
later in half-second steps, in one pick, or use H / J. Each file keeps its
delay (and stretch, below) across launches.

**Fix timing** on the Subtitles tile does it for you (*Fix Subtitle Timing* in the
menu it opens and in the menu bar's Subtitles menu), which helps when the subtitle file was made for another release of the
film (a longer studio logo, a cut intro, another frame rate). Luftbro listens
to a few minutes of the audio and moves the subtitles to where the speech is. A
line above or under the tiles says what it found, for example "Subtitles moved
2.4 s later". Subtitles that drift further off as the film goes on, because
they were made for a release at another frame rate (25 fps for a 23.976 fps
film, say), are stretched to fit as well: "Subtitles stretched 4.3 % to fit
(made for 25 fps)". The Delay menu then shows the stretch on a line of its own;
the delay choices and H / J still move the subtitles earlier or later on top of
it, and **Use the File's Timing** puts them back as the file has them. If
Luftbro isn't sure, or the subtitles are for another cut of the film, it leaves
them as they were and says so.

No subtitles, or not in your language? **Find online** on the Subtitles tile
(when the file has none), or *Find Subtitles Online…* in the same menus, searches [OpenSubtitles.com](https://opensubtitles.com). It
needs your own free account there, which allows 20 downloads a day. Sign in with
the username, not the email address, there or in Settings. The best fit for
your file comes first, and subtitles marked "Same release as yours" usually fit
as they are. If they come early or late, click *Fix timing*. The file
is saved next to the video, or in Luftbro's own folder when that isn't
possible, and is there the next time you open the film.
[What is sent](how-it-works.md#what-leaves-your-mac).

Each series remembers your audio language, subtitles and subtitle delay (and
stretch), so every episode starts the way you left the last one.

Everything else starts with the subtitles you picked last: pick English once,
and any file with English subtitles starts with them on, also when its only
subtitle file doesn't say which language it is. Pick *Off*, and files start
without, apart from tracks that only translate foreign-language parts. A file
you left part-way keeps the subtitles it had.

## Sleep timer

It's under the tiles while playing, or in *Playback → Sleep Timer*. Playback
stops at the end of the episode or film, or after 15 minutes to 2 hours, and
Resume picks up from there.

## Darken Mac screen

A couple of seconds after a film starts on the Apple TV, the Mac's screen goes
dark, so it doesn't light up the room. A notice under the timeline says so
first, and if you use the Mac during those seconds, the screen is left as it
is. The film keeps playing.

The playback keys work in the dark and the screen stays dark: Space, ← / →,
⌘← / ⌘→, ⌘↑ / ⌘↓, H / J, M and the media keys. Move the mouse, click, or press
any other key, also in another app, to bring the screen back. A click in the
dark only brings the screen back, so nothing gets clicked by accident. Press
Play after a pause, or leave the Mac alone for 15 seconds with Luftbro in
front, and the screen goes dark again, with the same notice first.

The **Darken Mac screen** switch beside the sleep timer (ⓘ explains it) turns
this on and off, as does *TV → Darken Mac Screen While Playing on a TV*
(⇧⌘D), and during a film the choice acts at once. Settings has the same
switch. Switched off, the screen dims and turns off as your Mac's own settings
say (System Settings → Lock Screen). On This Mac the film is on the screen, so
it stays lit.

The screen is darkened, not put to sleep, because a sleeping Mac screen
swallows the key that wakes it. The picture goes black and the built-in
screen's backlight goes to zero, so it uses almost no power, and Luftbro
checks on the TV less often while nobody looks. An external display shows
black but keeps its backlight on. If Luftbro quits while the screen is dark,
the screen comes back on its own.

## Volume, media keys and the Touch Bar

+ and − beside the playback buttons, or ⌘↑ / ⌘↓, change the TV's volume. That goes through the Apple TV, so it must be
set up to control your TV's volume (Apple TV Settings → Remotes and Devices →
Volume Control). A Cast TV sets its own volume. *TV → Mac Volume Keys
Control the TV* makes the Mac's own volume keys do it while Luftbro is in
front; this needs the Accessibility permission.

The media keys, Control Center and AirPods controls drive playback too.

On a MacBook Pro with a Touch Bar (set to show app controls), Luftbro fills it
with what's playing, −10 / play-pause / +30, Skip Intro / Next Episode and the
time, on a gradient in the film's colour.

## This Mac

Choose *This Mac* in the device menu to play in a window on the Mac. Move the
mouse to show the controls, which include the audio and subtitle menus and
*Picture & Sound*: brightness, contrast, saturation, Fit / Fill and volume.
M mutes, ⌘↑ / ⌘↓ change the volume. Double-click (or the button in the
controls) for full screen, Esc to leave it. Closing the window stops playback.

## Diagnostics

<img src="screenshots/charts.png" width="300" align="right" alt="Diagnostics, Charts tab: throughput to the Apple TV against what the stream needs, the TV's buffer, round trip, prep headroom and ffmpeg speed over time">

The button at the top right of the window, or ⌥⌘I. A coloured dot appears on
the button when something is wrong. The panel slides out from beneath the
window when the screen has room beside it, and the window itself never moves
or changes size. Otherwise, and in full screen, it opens under the remote.

It has four tabs. Summary names the likely cause of a problem (network,
encoder, Apple TV, source file or Luftbro's own server) with the evidence, and
the numbers that matter: throughput, the TV's buffer, round trip, stalls.
Charts shows the same over time. Segments lists every piece of the stream the
TV asked for and how fast it went. Events is the log.

It records all the time, so you can open it after something went wrong.
*Copy Report* (⇧⌘C) gives a plain-text summary to paste into an
[issue](https://github.com/luftbro/luftbro/issues).

<br clear="right">

## Updates and settings

The downloaded app checks GitHub for a newer release once a day. When there is
one, a line above Recent says so. Luftbro only offers a release signed with
its maintainer's key, which isn't kept on GitHub. **Install** downloads it,
checks it against the signed checksum, quits Luftbro (during a film it asks first), replaces it and opens
the new one.
Nothing installs without that click. **Luftbro → Check for Updates…** checks
right away. For this to work Luftbro has to be in a folder it can write to,
like Applications. macOS may ask once whether Luftbro may modify apps; allow it.

Settings has the next episode, the darkened screen, the Mac's volume keys, your
OpenSubtitles account, the daily update check, and *Show Diagnostics when
playback fails* (off unless you turn it on).
