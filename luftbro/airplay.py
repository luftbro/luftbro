"""Apple TV discovery, pairing and URL playback via pyatv, with telemetry hooks."""

import asyncio
import ipaddress
import json
import logging
import os
import threading
import time
from pathlib import Path

import pyatv
from pyatv.const import PairingRequirement, Protocol
from pyatv.protocols.airplay import player as _player
from pyatv.storage.file_storage import FileStorage
from pyatv.support.net import get_local_address_reaching

from .config import config_dir, make_private, write_private_json
from .reach import Reachability

STATUS_ORDER = {"online": 0, "not_responding": 1, "offline": 2}

# pyatv polls /playback-info once a second while a URL plays but keeps the
# result to itself. Wrap its decoder so every report also reaches us, and
# remember the player's connection so we can send pause/seek on it.
# The simulated Apple TV (simulator.py) feeds the same two hooks: it calls
# _report() with its own playback-info dicts and installs its own command target.
_playback_listeners = []
_active = {"send": None}     # async fn(path) delivering a control request to the TV
_orig_decode = _player.decode_bplist_from_body
_orig_init = _player.AirPlayPlayer.__init__


def _report(parsed):
    """Hand one /playback-info report (a dict) to every listener."""
    for listener in list(_playback_listeners):
        listener(parsed)


def _decode_and_report(resp):
    parsed = _orig_decode(resp)
    _report(parsed)
    return parsed


def _init_and_remember(self, rtsp, stream_protocol):
    _orig_init(self, rtsp, stream_protocol)

    async def send(path):
        resp = await rtsp.connection.post(path, allow_error=True)
        if resp.code >= 400:
            raise RuntimeError(f"Apple TV answered {resp.code} to {path}")

    _active["send"] = send


STARTUP_GRACE_S = 30     # how long the TV may take to start reporting playback
END_AFTER_MISSES = 5     # reports without media after playback started = it ended
MAX_STATUS_ERRORS = 10   # consecutive HTTP errors while playing = give up
LOST_AFTER_SILENCE_S = 8  # no status answer for this long (wall clock), then the connection was lost


async def _wait_for_media_to_end(self):
    """Replacement for pyatv's AirPlayPlayer._wait_for_media_to_end.

    pyatv treats any HTTP error from /playback-info as fatal. A real Apple TV
    (tvOS 26) answers the first polls with "500 Internal Server Error" while
    its player is still being created - before it has even fetched the
    playlist - so pyatv would abort and close the connection, which stops the
    TV. Here errors and empty reports are expected during startup; we only give up
    when the TV never starts, reports a player error, or keeps failing.
    """
    started = False
    paused = False           # the latest report with media had rate 0
    misses = 0
    errors = 0
    loop = asyncio.get_running_loop()
    began = loop.time()
    answered = time.time()   # wall clock: the monotonic one stands still while the Mac sleeps
    while True:
        try:
            resp = await self.rtsp.connection.get("/playback-info", allow_error=True)
        except TimeoutError:
            # Paused, the Apple TV's screensaver leaves status polls unanswered
            # (or answers them with errors) but keeps the session: Play carries
            # on. Hold the connection and keep asking.
            if not paused:
                raise
            _report({"_unanswered": True})
            continue
        except (RuntimeError, _player.exceptions.ConnectionLostError):
            # The TV closes the connection when playback is stopped there (Menu
            # on the remote): the end. After a silence the connection was lost
            # instead (the Mac slept, the network hung): raise, the session
            # reconnects.
            silence = time.time() - answered
            if silence > LOST_AFTER_SILENCE_S:
                raise _player.exceptions.ConnectionLostError(
                    f"connection was lost (no answer for {silence:.0f} s)") from None
            _report({"_ended": f"it closed the connection {silence:.0f} s after its last answer"})
            break
        answered = time.time()
        parsed = {}
        if resp.code >= 400:
            errors += 0 if paused else 1
            _report({"_http_status": resp.code})
            if started and errors >= MAX_STATUS_ERRORS:
                raise _player.exceptions.PlaybackError(
                    f"Apple TV keeps answering playback status with HTTP {resp.code}")
        else:
            errors = 0
            if resp.body:
                parsed = _player.decode_bplist_from_body(resp)   # reports to listeners

        if "error" in parsed:
            err = parsed["error"]
            code = err.get("code", "unknown") if isinstance(err, dict) else err
            domain = err.get("domain", "unknown domain") if isinstance(err, dict) else ""
            raise _player.exceptions.PlaybackError(
                f"got error {code} ({domain}) when playing video")

        if "duration" in parsed:
            started = True
            paused = not parsed.get("rate")
            misses = 0
        elif started:
            misses += 0 if paused and resp.code >= 400 else 1
            if misses >= END_AFTER_MISSES:
                # Media ended or was stopped on the TV.
                _report({"_ended": f"it reported no media {misses} times in a row"
                                   + (f" (HTTP {resp.code})" if resp.code >= 400 else "")})
                break
        elif loop.time() - began > STARTUP_GRACE_S:
            raise _player.exceptions.PlaybackError(
                f"Apple TV did not start playing within {STARTUP_GRACE_S} s"
                + (f" (playback status answered HTTP {resp.code})" if resp.code >= 400 else ""))
        await asyncio.sleep(1)


_player.decode_bplist_from_body = _decode_and_report
_player.AirPlayPlayer.__init__ = _init_and_remember
_player.AirPlayPlayer._wait_for_media_to_end = _wait_for_media_to_end


def add_playback_listener(fn):
    _playback_listeners.append(fn)


def remove_playback_listener(fn):
    if fn in _playback_listeners:
        _playback_listeners.remove(fn)


def set_command_target(send):
    """Route send_command() to `send` (an async fn taking the request path)."""
    _active["send"] = send


def clear_command_target(send):
    if _active["send"] is send:
        _active["send"] = None


# tvOS 18+ only plays URLs through the remote-control play queue.
from . import airplay_queue  # noqa: E402

airplay_queue.install(_report, set_command_target, clear_command_target)


async def send_command(path):
    """Send an AirPlay control request (e.g. /rate?value=0) on the playing connection."""
    send = _active["send"]
    if send is None:
        raise RuntimeError("nothing is playing")
    await send(path)


def load_state():
    try:
        return json.loads((config_dir() / "state.json").read_text())
    except (FileNotFoundError, ValueError):
        return {}


def save_state(state):
    write_private_json(config_dir() / "state.json", state, indent=2)


_state_lock = threading.Lock()


def update_state(**changes):
    """Merge `changes` into state.json. API threads and the event loop both
    write it, so reading and writing happen under one lock."""
    with _state_lock:
        save_state({**load_state(), **changes})


class PrivateFileStorage(FileStorage):
    """pyatv's file storage (pairing credentials), readable by this user only
    and written atomically: pyatv rewrites the file in place, and a crash
    midway would leave credentials that no longer load."""

    async def save(self):
        await super().save()
        make_private(self._filename)        # a file from before, with the default mode

    def _save_file(self, dumped):
        write_private_json(self._filename, dumped)


# A device is either a pyatv config or a simulator.SimulatedDevice (duck-typed:
# name, identifier, address, port, model_str, simulated=True). These helpers
# hide the difference from the rest of the code.

def local_only():
    """LUFTBRO_LOCAL_ONLY=1 (automated test runs): only This Mac and simulated
    devices exist; nothing can be sent to a real Apple TV."""
    return os.environ.get("LUFTBRO_LOCAL_ONLY") == "1"


def is_simulated(conf):
    return getattr(conf, "simulated", False)


def is_local(conf):
    """The "This Mac" player window (local_player.py): simulated-style plumbing,
    but real watching."""
    return getattr(conf, "local", False)


def is_cast(conf):
    """A TV played over Google Cast (cast.py)."""
    return getattr(conf, "cast", False)


def plays_itself(conf):
    """Simulated, This Mac and Cast devices: no pyatv config, no pairing and
    no MediaRemote connection; seeks go through send_command."""
    return is_simulated(conf) or is_cast(conf)


def device_kind(conf):
    """How the device is played: "airplay", "cast", "local" (This Mac) or "simulated"."""
    if is_local(conf):
        return "local"
    if is_simulated(conf):
        return "simulated"
    return "cast" if is_cast(conf) else "airplay"


def known_kind(device_id):
    """device_kind of a device seen in an earlier scan (real devices only), by its id."""
    return "cast" if device_id.startswith("CAST:") else "airplay"


def player_name(conf):
    """What the device is called in messages."""
    return "TV" if is_cast(conf) else "Apple TV"


def airplay_port(conf):
    """The port reachability and latency probes connect to."""
    if plays_itself(conf):
        return conf.port
    return conf.get_service(Protocol.AirPlay).port or 7000


def device_model(conf):
    return conf.model_str if plays_itself(conf) else conf.device_info.model_str


def local_address_for(conf):
    """The Mac's address facing the device: an IPv4Address, as pyatv gives it
    for a real TV, so the simulator takes the same path through the code."""
    if is_simulated(conf):
        return ipaddress.IPv4Address("127.0.0.1")
    return get_local_address_reaching(conf.address)


# Feature bits of AirPlay video: bit 0 is AirPlay 1 video (Apple TV, Mac);
# TVs with AirPlay 2 built in (LG, Samsung) set only bit 4, video over HLS,
# which is what luftbro serves. Speakers such as Sonos and HomePod set neither.
VIDEO_FEATURES = 1 << 0 | 1 << 4


def plays_video(conf):
    """AirPlay receivers advertising video playback, excluding this machine itself."""
    service = conf.get_service(Protocol.AirPlay)
    if service is None:
        return False
    features = service.properties.get("features", "0").split(",")[0]
    try:
        video = int(features, 16) & VIDEO_FEATURES
    except ValueError:
        video = 0
    return bool(video) and local_address_for(conf) != conf.address


class Devices:
    """Scanning, pairing and credentials (stored in ~/.config/luftbro)."""

    def __init__(self, simulate=None, sim_speed=None):
        self.storage = None
        self.devices = {}          # identifier -> pyatv config (or simulated device)
        self.scanning = False
        self._pairing = None
        self.pairing_state = None  # {"device_id", "awaiting_pin", "error"}
        # Every real device ever seen, so switched-off TVs are listed as offline.
        self.reach = Reachability(load_state().get("known_devices"))
        # `simulate`: profile name(s), e.g. "slow" or "good,flaky" (see simulator.py).
        self.simulated = {}
        # "This Mac" is always there: play in the app's own window (local_player.py).
        from .local_player import LocalDevice
        self.local = LocalDevice()
        self.simulated[self.local.identifier] = self.local
        if simulate:
            from .simulator import SimulatedDevice, parse_profiles
            for name in parse_profiles(simulate):
                dev = SimulatedDevice(name, sim_speed)
                self.simulated[dev.identifier] = dev

    async def _storage(self):
        if self.storage is None:
            self.storage = PrivateFileStorage(str(config_dir() / "pyatv.json"),
                                              asyncio.get_running_loop())
            await self.storage.load()
        return self.storage

    async def scan(self, timeout=4):
        self.scanning = True
        try:
            # Test runs never see real Apple TVs (LUFTBRO_LOCAL_ONLY=1).
            if local_only():
                confs, casts = [], []
            else:
                confs, casts = await asyncio.gather(
                    pyatv.scan(asyncio.get_running_loop(), timeout=timeout,
                               storage=await self._storage()),
                    self._discover_cast(timeout))
        finally:
            self.scanning = False
        # A TV with both AirPlay and Cast is in the list twice, to choose from.
        self.devices = {c.identifier: c for c in confs if plays_video(c)}
        self.devices.update({c.identifier: c for c in casts})
        self.devices.update(self.simulated)
        self.reach.begin_scan()
        for c in self.devices.values():
            self.reach.saw(c.identifier, c.name, c.address, airplay_port(c), device_model(c),
                           **self._pairing_flags(c))
        await self.probe()
        return list(self.devices.values())

    async def _discover_cast(self, timeout):
        from . import cast
        try:
            return await cast.discover(timeout)
        except Exception as e:  # noqa: BLE001 - Apple TVs are still listed
            logging.getLogger("luftbro").warning("Google Cast discovery failed: %s", e)
            return []

    async def probe(self):
        """Re-check which known devices answer, without a Bonjour scan."""
        await self.reach.probe_known()
        known = {i: d for i, d in self.reach.known.items() if i not in self.simulated}
        update_state(known_devices=known)

    def status(self, device_id):
        return self.reach.status(device_id)

    def _pairing_flags(self, conf):
        if plays_itself(conf):
            return {"paired": False, "pairing_required": False}
        service = conf.get_service(Protocol.AirPlay)
        return {"paired": bool(service.credentials),
                "pairing_required": service.pairing == PairingRequirement.Mandatory}

    def list_json(self):
        """Every known device (seen now or earlier) with reachability, best first."""
        entries = [self.to_json(c) for c in self.devices.values()]
        listed = {e["id"] for e in entries}
        last = load_state().get("last_device")
        for device_id, d in self.reach.known.items():
            if device_id not in listed:
                entries.append({"id": device_id, "name": d["name"], "address": d["address"],
                                "model": d.get("model"), "kind": known_kind(device_id), "paired": d.get("paired", False),
                                "pairing_required": d.get("pairing_required", False),
                                "last_used": last == device_id, **self.reach.to_json(device_id)})
        # "This Mac" answers in microseconds; list it after the real TVs anyway.
        entries.sort(key=lambda e: (STATUS_ORDER[e["status"]], e["id"] == self.local.identifier,
                                    e["rtt_ms"] if e["rtt_ms"] is not None else 1e9, e["name"]))
        # A TV with both: its AirPlay entry comes right after its Cast one, which
        # shows subtitles (cast.py).
        casts = {e["address"]: e for e in entries if e["kind"] == "cast"}
        twins = {}
        for e in entries:
            cast = casts.get(e["address"]) if e["kind"] == "airplay" else None
            e["cast_id"] = cast["id"] if cast else None
            if cast:
                twins.setdefault(cast["id"], []).append(e)
        return [x for e in entries if not e["cast_id"] for x in (e, *twins.get(e["id"], ()))]

    def get(self, device_id):
        return self.devices.get(device_id) or self.simulated.get(device_id)

    def find(self, wanted):
        """Match a user-supplied name, IP or identifier."""
        w = wanted.lower()
        for c in {**self.simulated, **self.devices}.values():
            if w in c.name.lower() or w == str(c.address) or w == (c.identifier or "").lower():
                return c
        return None

    @staticmethod
    def needs_pairing(conf):
        if plays_itself(conf):
            return False
        service = conf.get_service(Protocol.AirPlay)
        return service.pairing == PairingRequirement.Mandatory and not service.credentials

    def to_json(self, conf):
        return {
            "id": conf.identifier,
            "name": conf.name,
            "address": str(conf.address),
            "model": device_model(conf),
            "kind": device_kind(conf),
            **self._pairing_flags(conf),
            "last_used": load_state().get("last_device") == conf.identifier,
            **self.reach.to_json(conf.identifier),
        }

    async def pair_begin(self, device_id):
        conf = self.get(device_id)
        if conf is None:
            raise RuntimeError("unknown device")
        if plays_itself(conf):
            raise RuntimeError(f"{conf.name} needs no pairing")
        if self._pairing:
            await self._pairing.close()
        self._pairing = await pyatv.pair(conf, Protocol.AirPlay, asyncio.get_running_loop(),
                                         storage=await self._storage())
        await self._pairing.begin()
        self.pairing_state = {"device_id": device_id,
                              "awaiting_pin": self._pairing.device_provides_pin,
                              "error": None}
        if not self._pairing.device_provides_pin:
            await self.pair_finish(None)

    async def pair_finish(self, pin):
        if self._pairing is None:
            raise RuntimeError("no pairing in progress")
        device_id = self.pairing_state["device_id"]
        try:
            if pin is not None:
                self._pairing.pin(pin)
            await self._pairing.finish()
            if not self._pairing.has_paired:
                raise RuntimeError("pairing was not accepted")
        except Exception as e:
            self.pairing_state = {"device_id": device_id, "awaiting_pin": False,
                                  "error": str(e) or type(e).__name__}
            raise
        finally:
            await self._pairing.close()
            self._pairing = None
        await self.storage.save()
        self.pairing_state = None
        # Rescan so the config picks up the new credentials from storage.
        confs = await pyatv.scan(asyncio.get_running_loop(), identifier=device_id,
                                 storage=self.storage)
        for c in confs:
            self.devices[c.identifier] = c
            self.reach.saw(c.identifier, c.name, c.address, airplay_port(c), device_model(c),
                           **self._pairing_flags(c))

    async def connect(self, conf):
        if plays_itself(conf):
            return conf.connect()       # simulator.FakeAppleTV, cast.CastTV, ...
        return await pyatv.connect(conf, asyncio.get_running_loop(),
                                   storage=await self._storage())
