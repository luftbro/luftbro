"""TVs with Google Cast (LG, Sony, Philips, Android and Google TV).

TVs with AirPlay built in play luftbro's HLS stream over AirPlay but never
load its subtitle rendition. Many of them also take Google Cast, whose
Default Media Receiver plays the same stream (fMP4 video, E-AC-3 or AAC
audio, WebVTT) and shows the subtitle track marked DEFAULT by itself. Such a
TV is listed as a Cast device in place of its AirPlay entry (airplay.Devices).

`CastDevice` is duck-typed like a pyatv config (name, identifier, address,
port, model_str; cast=True, see airplay.is_cast). Its connect() returns a
`CastTV` whose `stream.play_url()` loads the stream on the TV and waits for it
to end, as This Mac's player does (local_player.py):

* The receiver's media status, asked for once a second, becomes the
  playback-info dict an Apple TV sends and goes to `airplay._report()`.
* Pause, resume, seek and stop arrive as AirPlay-style requests through
  `airplay.send_command` and become Cast media commands.
* play_url returns when the receiver ends the media (the end, Stop on the
  TV's remote, another app or sender taking over). It raises when the
  receiver can't load the stream, reports an error, or the connection stays
  down (the session then reconnects and loads it again where it was).

pychromecast runs its connection on a thread of its own; its callbacks are
handed to the event loop, and its blocking calls run in the executor.
"""

import asyncio
import ipaddress
import threading
import time
from urllib.parse import parse_qs, urlsplit
from uuid import UUID

from . import airplay

ID_PREFIX = "CAST:"
SERVICE_TYPE = "_googlecast._tcp.local."
DEFAULT_PORT = 8009
VIDEO_OUT = 1 << 0            # "ca" capability bit; speakers and speaker groups lack it
DEFAULT_RECEIVER = "CC1AD845"  # Google's Default Media Receiver app
INFO_TIMEOUT_MS = 1500        # resolving one discovered service's address and TXT record
CONNECT_TIMEOUT_S = 10.0
STARTUP_TIMEOUT_S = 30.0      # the receiver must start playing by then
LOST_AFTER_S = 8.0            # connection down this long = lost (the session reconnects)
COMMAND_TIMEOUT_S = 10.0
# The Default Media Receiver takes HLS with fMP4 segments only when told so;
# it assumes MPEG-TS otherwise.
HLS_FMP4 = {"hlsSegmentFormat": "fmp4", "hlsVideoSegmentFormat": "fmp4"}
# Media status idle reasons that end playback without an error.
ENDED = {"FINISHED": "the film reached its end",
         "CANCELLED": "it was stopped on the TV",
         "INTERRUPTED": "other media was loaded on the TV"}


class CastDevice:
    """Duck-typed stand-in for a pyatv config: one TV seen over mDNS."""

    cast = True

    def __init__(self, uuid, name, address, port=DEFAULT_PORT, model=""):
        self.uuid = uuid                    # 32 hex digits, as the TXT record's "id"
        self.identifier = ID_PREFIX + uuid
        self.name = name
        self.address = ipaddress.IPv4Address(address)
        self.port = port
        self.model_str = model

    def __repr__(self):
        return f"<CastDevice {self.identifier} {self.name} {self.address}>"

    def connect(self):
        return CastTV(self)


def device_from_service(properties, addresses, port):
    """A CastDevice from a `_googlecast._tcp` service, or None for one that
    shows no video (a speaker or speaker group) or lacks an id or IPv4 address.
    `properties` is the TXT record as zeroconf gives it (bytes keys and values)."""
    txt = {k.decode("utf-8", "replace") if isinstance(k, bytes) else k:
           v.decode("utf-8", "replace") if isinstance(v, bytes) else (v or "")
           for k, v in (properties or {}).items()}
    try:
        capabilities = int(txt.get("ca", "0"))
    except ValueError:
        capabilities = 0
    uuid = txt.get("id", "").replace("-", "").lower()
    v4 = [a for a in addresses if isinstance(ipaddress.ip_address(a), ipaddress.IPv4Address)]
    if not capabilities & VIDEO_OUT or len(uuid) != 32 or not v4:
        return None
    return CastDevice(uuid, txt.get("fn") or txt.get("md") or "Cast TV", v4[0],
                      port or DEFAULT_PORT, txt.get("md", ""))


async def discover(timeout):
    """Cast devices that show video, seen within `timeout` seconds."""
    from zeroconf import IPVersion, ServiceStateChange
    from zeroconf.asyncio import AsyncServiceBrowser, AsyncServiceInfo, AsyncZeroconf

    names = set()

    def changed(zeroconf, service_type, name, state_change):
        if state_change is not ServiceStateChange.Removed:
            names.add(name)

    azc = AsyncZeroconf(ip_version=IPVersion.V4Only)
    browser = AsyncServiceBrowser(azc.zeroconf, SERVICE_TYPE, handlers=[changed])
    try:
        await asyncio.sleep(timeout)
        infos = [AsyncServiceInfo(SERVICE_TYPE, name) for name in names]
        found = await asyncio.gather(*(i.async_request(azc.zeroconf, INFO_TIMEOUT_MS) for i in infos))
    finally:
        await browser.async_cancel()
        await azc.async_close()
    devices = {}
    for info, ok in zip(infos, found):
        if ok and (d := device_from_service(info.properties, info.parsed_addresses(), info.port)):
            devices[d.identifier] = d
    return list(devices.values())


class CastTV:
    """What CastDevice.connect() returns: the session's `atv` while it plays."""

    def __init__(self, device):
        self.device = device
        self.stream = _Stream(self)
        self.player = None

    def close(self):
        if self.player:
            self.player.close()
        return set()


class _Stream:
    def __init__(self, tv):
        self._tv = tv

    async def play_url(self, url, position=0, title=None, subtitle=None, **_kwargs):
        player = CastPlayer(self._tv.device, url, position, title, subtitle)
        self._tv.player = player
        await player.run()


class CastPlayer:
    def __init__(self, device, url, start_position=0, title=None, subtitle=None):
        self.device = device
        self.url = url
        self.start_position = float(start_position or 0)
        self.title = title
        self.subtitle = subtitle
        self.cc = None                  # pychromecast.Chromecast once connected
        self.status = None              # the latest media status (pychromecast.MediaStatus)
        self.volume_level = None        # 0..1, from the receiver's status
        self._loop = None
        self._started = False           # the receiver played or paused our media
        self._ended = None              # why the receiver ended it (ENDED / another app)
        self._error = None
        self._down_since = None         # monotonic time the connection went down
        self._closed = False
        # One bound method, so clear_command_target's identity check matches.
        self._target = self.command

    # ---- pychromecast callbacks (its socket thread) ------------------------

    def _hand_over(self, fn, *args):
        """Run `fn` on the event loop; a status before run() set the loop, or
        after it closed, is dropped."""
        loop = self._loop
        if loop is None:
            return
        try:
            loop.call_soon_threadsafe(fn, *args)
        except RuntimeError:        # the loop is closed
            pass

    def new_media_status(self, status):
        self._hand_over(self._on_media_status, status)

    def load_media_failed(self, queue_item_id, error_code):
        self._hand_over(self._fail, RuntimeError(
            f"{self.device.name} could not load the stream (Cast error {error_code})"))

    def new_connection_status(self, status):
        self._hand_over(self._on_connection, status.status)

    def new_cast_status(self, status):
        self._hand_over(self._on_cast_status, status)

    # ---- on the event loop ----------------------------------------------------

    def _on_media_status(self, status):
        self.status = status
        state = status.player_state
        if state in ("PLAYING", "PAUSED", "BUFFERING") and status.media_session_id is not None:
            self._started = True
        elif state == "IDLE" and self._started and self._ended is None:
            reason = status.idle_reason
            if reason == "ERROR":
                self._fail(RuntimeError(f"{self.device.name} reported a playback error"))
            else:
                self._ended = ENDED.get(reason, f"it went idle ({reason or 'no reason given'})")

    def _on_connection(self, status):
        if status == "CONNECTED":
            self._down_since = None
        elif self._down_since is None:
            self._down_since = time.monotonic()
        if status in ("FAILED", "FAILED_RESOLVE") and not self._closed:
            self._fail(ConnectionError(f"connection to {self.device.name} failed"))

    def _on_cast_status(self, status):
        if status.volume_level is not None:
            self.volume_level = status.volume_level
        if self._started and self._ended is None and status.app_id not in (None, DEFAULT_RECEIVER):
            self._ended = f"another app took over the TV ({status.display_name or status.app_id})"

    def _fail(self, error):
        self._error = self._error or error

    # ---- from the session (airplay.send_command) ---------------------------

    async def command(self, path):
        u = urlsplit(path)
        q = parse_qs(u.query)
        mc = self.cc.media_controller
        try:
            if u.path == "/rate":
                call = mc.pause if float(q["value"][0]) == 0 else mc.play
                args = (COMMAND_TIMEOUT_S,)
            elif u.path == "/scrub":
                call, args = mc.seek, (round(float(q["position"][0]), 3), COMMAND_TIMEOUT_S)
            elif u.path == "/stop":
                call, args = mc.stop, (COMMAND_TIMEOUT_S,)
            else:
                raise RuntimeError(f"Cast TVs have no {u.path} command")
        except (KeyError, ValueError) as e:
            raise RuntimeError(f"bad command {path}") from e
        await asyncio.get_running_loop().run_in_executor(None, call, *args)

    async def set_volume(self, level=None, step=None):
        """`level` 0-100, or `step` "up" / "down" by a tenth."""
        cc = self.cc
        if cc is None:
            raise RuntimeError("the TV isn't connected yet")
        loop = asyncio.get_running_loop()
        if level is not None:
            new = await loop.run_in_executor(None, cc.set_volume, max(0.0, min(1.0, level / 100)))
        elif step == "up":
            new = await loop.run_in_executor(None, cc.volume_up)
        else:
            new = await loop.run_in_executor(None, cc.volume_down)
        if new is not None:
            self.volume_level = new

    # ---- lifecycle -----------------------------------------------------------

    async def run(self):
        self._loop = loop = asyncio.get_running_loop()
        try:
            self.cc = await loop.run_in_executor(None, self._connect)
            airplay.set_command_target(self._target)
            await loop.run_in_executor(None, self._load)
            began = time.monotonic()
            while True:
                await asyncio.sleep(1)
                if self._error:
                    raise self._error
                if self._ended:
                    airplay._report({"_ended": self._ended})
                    return
                now = time.monotonic()
                if self._down_since is not None:
                    if now - self._down_since > LOST_AFTER_S:
                        raise ConnectionError(f"connection to {self.device.name} was lost "
                                              f"({now - self._down_since:.0f} s without it)")
                    continue
                if not self._started and now - began > STARTUP_TIMEOUT_S:
                    raise RuntimeError(f"{self.device.name} did not start playing within "
                                       f"{STARTUP_TIMEOUT_S:.0f} s")
                self.cc.media_controller.update_status()
                if self.status is not None:
                    airplay._report(to_playback_info(self.status, self._started))
        finally:
            self.close()

    def _connect(self):
        import pychromecast
        from pychromecast.const import CAST_TYPE_CHROMECAST
        d = self.device
        # With the cast type given, pychromecast skips its HTTP probe of the
        # device (a fixed 30 s timeout when the TV is off).
        info = pychromecast.CastInfo({pychromecast.HostServiceInfo(str(d.address), d.port)},
                                     UUID(d.uuid), d.model_str or None, d.name, str(d.address),
                                     d.port, CAST_TYPE_CHROMECAST, None)
        cc = pychromecast.get_chromecast_from_cast_info(info, None, tries=1,
                                                        timeout=CONNECT_TIMEOUT_S)
        try:
            cc.register_connection_listener(self)
            cc.register_status_listener(self)
            cc.media_controller.register_status_listener(self)
            cc.wait(timeout=CONNECT_TIMEOUT_S)
        except Exception as e:
            _disconnect(cc, 0)
            raise ConnectionError(f"could not connect to {d.name} over Google Cast: {e}") from e
        if cc.status is not None:
            self.volume_level = cc.status.volume_level
        return cc

    def _load(self):
        metadata = {"subtitle": self.subtitle} if self.subtitle else None
        self.cc.media_controller.play_media(
            self.url, "application/x-mpegURL", title=self.title, metadata=metadata,
            current_time=self.start_position, stream_type="BUFFERED", media_info=dict(HLS_FMP4))

    def close(self):
        """Stop listening; the media and the receiver app are stopped when
        they are still ours (Stop in Luftbro), never another app's."""
        if self._closed:
            return
        self._closed = True
        airplay.clear_command_target(self._target)
        cc = self.cc
        if cc is None:
            return
        ours = (self._ended is None and cc.app_id == DEFAULT_RECEIVER
                and self.status is not None and self.status.player_state != "IDLE")

        def finish():
            try:
                if ours:
                    cc.quit_app(timeout=COMMAND_TIMEOUT_S)
            except Exception:  # noqa: BLE001 - the TV may be gone already
                pass
            _disconnect(cc, COMMAND_TIMEOUT_S)

        threading.Thread(target=finish, daemon=True, name="cast-close").start()


def _disconnect(cc, timeout):
    """Close the connection; its thread not ending within `timeout` (join
    raises then) is no reason to fail, it ends on its own."""
    try:
        cc.disconnect(timeout=timeout)
    except Exception:  # noqa: BLE001
        pass


def to_playback_info(status, started):
    """A media status as the playback-info dict an Apple TV sends. No
    "duration" until the receiver plays our media (like the TV)."""
    state = status.player_state
    if not started or state not in ("PLAYING", "PAUSED", "BUFFERING"):
        return {}
    return {"duration": float(status.duration or 0),
            "position": float(status.current_time or 0),
            "rate": 1.0 if state == "PLAYING" else 0.0,
            "readyToPlay": state != "BUFFERING",
            "playbackBufferEmpty": state == "BUFFERING",
            "playbackBufferFull": False,
            "playbackLikelyToKeepUp": state != "BUFFERING"}
