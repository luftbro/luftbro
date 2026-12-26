"""cast.py: Google Cast TVs - discovery records, status mapping, commands, lifecycle."""

import asyncio
import ipaddress
import unittest
from types import SimpleNamespace
from unittest import mock

import helpers  # noqa: F401 - keeps the tests away from the user's config
from luftbro import airplay, cast
from luftbro.cast import (DEFAULT_RECEIVER, CastDevice, CastPlayer, CastTV,
                          device_from_service, to_playback_info)

UUID = "55302cd2267b4ccd9d23fa9cdbd95016"
URL = "http://192.168.1.10:8080/master.m3u8"
LG_TXT = {b"id": UUID.encode(), b"fn": b"jannes rum",
          b"md": b"OLED48B56LA.DEUQLJP", b"ca": b"262149"}

_real_sleep = asyncio.sleep


async def _fast_sleep(delay, *args, **kwargs):
    """The run loop's one-second tick, shortened so a test takes milliseconds."""
    await _real_sleep(min(delay, 0.005), *args, **kwargs)


def media_status(state, session=1, idle_reason=None, duration=600.0, current_time=12.5):
    return SimpleNamespace(player_state=state, media_session_id=session,
                           idle_reason=idle_reason, duration=duration,
                           current_time=current_time)


def cast_status(app_id=DEFAULT_RECEIVER, volume_level=None, display_name=None):
    return SimpleNamespace(app_id=app_id, volume_level=volume_level, display_name=display_name)


def device():
    return CastDevice(UUID, "jannes rum", "192.168.1.189", 8009, "OLED48B56LA.DEUQLJP")


class FakeMediaController:
    def __init__(self):
        self.calls = []

    def _record(name):
        def call(self, *args, **kwargs):
            self.calls.append((name, args, kwargs))
        return call

    pause = _record("pause")
    play = _record("play")
    seek = _record("seek")
    stop = _record("stop")
    play_media = _record("play_media")
    update_status = _record("update_status")


class FakeCC:
    def __init__(self, app_id=DEFAULT_RECEIVER, quit_error=None):
        self.app_id = app_id
        self.media_controller = FakeMediaController()
        self.calls = []
        self.quit_error = quit_error
        self.volume = 0.3
        self.status = cast_status(volume_level=0.3)

    def quit_app(self, timeout=None):
        self.calls.append(("quit_app", timeout))
        if self.quit_error:
            raise self.quit_error

    def disconnect(self, timeout=None):
        self.calls.append(("disconnect", timeout))

    def set_volume(self, level):
        self.calls.append(("set_volume", level))
        return level

    def volume_up(self):
        self.calls.append(("volume_up",))
        return round(self.volume + 0.1, 2)

    def volume_down(self):
        self.calls.append(("volume_down",))
        return round(self.volume - 0.1, 2)

    def names(self):
        return [c[0] for c in self.calls]


class SyncThread:
    """Runs a thread's target on start(), so close()'s cleanup is done when it returns."""

    def __init__(self, target, **_kwargs):
        self.target = target

    def start(self):
        self.target()


class DeviceFromServiceTest(unittest.TestCase):
    def test_lg_tv(self):
        d = device_from_service(LG_TXT, ["192.168.1.189"], 8009)
        self.assertIsInstance(d, CastDevice)
        self.assertEqual(d.identifier, "CAST:" + UUID)
        self.assertEqual(d.uuid, UUID)
        self.assertEqual(d.name, "jannes rum")
        self.assertEqual(d.address, ipaddress.IPv4Address("192.168.1.189"))
        self.assertEqual(d.port, 8009)
        self.assertEqual(d.model_str, "OLED48B56LA.DEUQLJP")
        self.assertTrue(d.cast)

    def test_speaker_without_video_is_skipped(self):
        txt = {**LG_TXT, b"ca": b"199428", b"md": b"Google Nest Mini"}
        self.assertIsNone(device_from_service(txt, ["192.168.1.50"], 8009))

    def test_speaker_group_is_skipped(self):
        txt = {b"id": b"f6d7e5c4b3a2918071625344aabbccdd", b"fn": b"All speakers",
               b"md": b"Google Cast Group", b"ca": b"2084"}
        self.assertIsNone(device_from_service(txt, ["192.168.1.50"], 32187))

    def test_missing_id_is_skipped(self):
        txt = {k: v for k, v in LG_TXT.items() if k != b"id"}
        self.assertIsNone(device_from_service(txt, ["192.168.1.189"], 8009))

    def test_short_id_is_skipped(self):
        self.assertIsNone(device_from_service({**LG_TXT, b"id": b"abc"}, ["192.168.1.189"], 8009))

    def test_ipv6_only_is_skipped(self):
        self.assertIsNone(device_from_service(LG_TXT, ["fe80::1234:5678"], 8009))

    def test_ipv4_is_picked_among_ipv6(self):
        d = device_from_service(LG_TXT, ["fe80::1", "192.168.1.189"], 8009)
        self.assertEqual(str(d.address), "192.168.1.189")

    def test_bad_capabilities_are_skipped(self):
        self.assertIsNone(device_from_service({**LG_TXT, b"ca": b"lots"}, ["192.168.1.189"], 8009))
        txt = {k: v for k, v in LG_TXT.items() if k != b"ca"}
        self.assertIsNone(device_from_service(txt, ["192.168.1.189"], 8009))

    def test_dashed_uuid_is_normalised(self):
        txt = {**LG_TXT, b"id": b"55302CD2-267B-4CCD-9D23-FA9CDBD95016"}
        self.assertEqual(device_from_service(txt, ["192.168.1.189"], 8009).identifier,
                         "CAST:" + UUID)

    def test_name_falls_back_to_model_then_generic(self):
        txt = {k: v for k, v in LG_TXT.items() if k != b"fn"}
        self.assertEqual(device_from_service(txt, ["192.168.1.189"], 8009).name,
                         "OLED48B56LA.DEUQLJP")
        txt = {b"id": UUID.encode(), b"ca": b"5", b"fn": None}
        d = device_from_service(txt, ["192.168.1.189"], None)
        self.assertEqual((d.name, d.model_str, d.port), ("Cast TV", "", cast.DEFAULT_PORT))

    def test_str_keys_are_accepted(self):
        txt = {k.decode(): v.decode() for k, v in LG_TXT.items()}
        self.assertEqual(device_from_service(txt, ["192.168.1.189"], 8009).name, "jannes rum")


class PlaybackInfoTest(unittest.TestCase):
    def test_playing(self):
        self.assertEqual(to_playback_info(media_status("PLAYING"), True), {
            "duration": 600.0, "position": 12.5, "rate": 1.0, "readyToPlay": True,
            "playbackBufferEmpty": False, "playbackBufferFull": False,
            "playbackLikelyToKeepUp": True})

    def test_paused(self):
        info = to_playback_info(media_status("PAUSED"), True)
        self.assertEqual((info["rate"], info["readyToPlay"], info["position"]), (0.0, True, 12.5))

    def test_buffering(self):
        info = to_playback_info(media_status("BUFFERING"), True)
        self.assertEqual((info["rate"], info["readyToPlay"], info["playbackBufferEmpty"],
                          info["playbackLikelyToKeepUp"]), (0.0, False, True, False))

    def test_missing_times_read_as_zero(self):
        info = to_playback_info(media_status("PLAYING", duration=None, current_time=None), True)
        self.assertEqual((info["duration"], info["position"]), (0.0, 0.0))

    def test_idle_is_empty(self):
        self.assertEqual(to_playback_info(media_status("IDLE"), True), {})

    def test_nothing_until_started(self):
        self.assertEqual(to_playback_info(media_status("PLAYING"), False), {})


class EventTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.p = CastPlayer(device(), URL, 0)
        self.p._loop = asyncio.get_running_loop()

    def start(self):
        self.p._on_media_status(media_status("PLAYING"))
        self.assertTrue(self.p._started)

    def test_idle_before_start_is_ignored(self):
        self.p._on_media_status(media_status("IDLE", idle_reason="FINISHED"))
        self.assertFalse(self.p._started)
        self.assertIsNone(self.p._ended)

    def test_playing_without_a_session_does_not_count_as_started(self):
        self.p._on_media_status(media_status("PLAYING", session=None))
        self.assertFalse(self.p._started)

    def test_buffering_and_paused_count_as_started(self):
        for state in ("BUFFERING", "PAUSED"):
            p = CastPlayer(device(), URL, 0)
            p._on_media_status(media_status(state))
            self.assertTrue(p._started, state)

    def test_idle_reasons_that_end_playback(self):
        for reason in ("FINISHED", "CANCELLED", "INTERRUPTED"):
            p = CastPlayer(device(), URL, 0)
            p._on_media_status(media_status("PLAYING"))
            p._on_media_status(media_status("IDLE", idle_reason=reason))
            self.assertEqual(p._ended, cast.ENDED[reason])
            self.assertIsNone(p._error)

    def test_idle_without_a_known_reason_ends(self):
        self.start()
        self.p._on_media_status(media_status("IDLE"))
        self.assertIn("no reason given", self.p._ended)

    def test_first_end_reason_is_kept(self):
        self.start()
        self.p._on_media_status(media_status("IDLE", idle_reason="CANCELLED"))
        self.p._on_media_status(media_status("IDLE", idle_reason="FINISHED"))
        self.assertEqual(self.p._ended, cast.ENDED["CANCELLED"])

    def test_idle_error_fails(self):
        self.start()
        self.p._on_media_status(media_status("IDLE", idle_reason="ERROR"))
        self.assertIsInstance(self.p._error, RuntimeError)
        self.assertIn("playback error", str(self.p._error))
        self.assertIsNone(self.p._ended)

    def test_first_error_is_kept(self):
        self.p._fail(RuntimeError("first"))
        self.p._fail(RuntimeError("second"))
        self.assertEqual(str(self.p._error), "first")

    def test_another_app_after_start_ends(self):
        self.start()
        self.p._on_cast_status(cast_status(app_id="YouTube", display_name="YouTube"))
        self.assertIn("another app took over the TV (YouTube)", self.p._ended)

    def test_another_app_before_start_is_ignored(self):
        self.p._on_cast_status(cast_status(app_id="E8C28D3C", display_name="Backdrop"))
        self.assertIsNone(self.p._ended)

    def test_default_receiver_or_no_app_does_not_end(self):
        self.start()
        self.p._on_cast_status(cast_status(app_id=DEFAULT_RECEIVER))
        self.p._on_cast_status(cast_status(app_id=None))
        self.assertIsNone(self.p._ended)

    def test_volume_is_picked_up(self):
        self.p._on_cast_status(cast_status(volume_level=0.42))
        self.assertEqual(self.p.volume_level, 0.42)
        self.p._on_cast_status(cast_status(volume_level=None))
        self.assertEqual(self.p.volume_level, 0.42)

    def test_failed_connection_fails(self):
        for status in ("FAILED", "FAILED_RESOLVE"):
            p = CastPlayer(device(), URL, 0)
            p._on_connection(status)
            self.assertIsInstance(p._error, ConnectionError, status)

    def test_failed_connection_after_close_is_ignored(self):
        self.p._closed = True
        self.p._on_connection("FAILED")
        self.assertIsNone(self.p._error)

    def test_connection_down_and_back(self):
        self.p._on_connection("LOST")
        since = self.p._down_since
        self.assertIsNotNone(since)
        self.p._on_connection("CONNECTING")
        self.assertEqual(self.p._down_since, since)   # the first drop counts
        self.p._on_connection("CONNECTED")
        self.assertIsNone(self.p._down_since)
        self.assertIsNone(self.p._error)

    async def test_callbacks_reach_the_loop(self):
        self.p.new_media_status(media_status("PLAYING"))
        self.p.new_cast_status(cast_status(volume_level=0.7))
        self.p.new_connection_status(SimpleNamespace(status="LOST"))
        self.p.load_media_failed(1, 104)
        self.assertFalse(self.p._started)              # handed over, not run on this thread
        await asyncio.sleep(0)
        self.assertTrue(self.p._started)
        self.assertEqual(self.p.volume_level, 0.7)
        self.assertIsNotNone(self.p._down_since)
        self.assertIn("Cast error 104", str(self.p._error))


class CommandTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.p = CastPlayer(device(), URL, 0)
        self.p.cc = self.cc = FakeCC()

    def calls(self):
        return [(name, args) for name, args, _ in self.cc.media_controller.calls]

    async def test_pause_and_resume(self):
        await self.p.command("/rate?value=0.000000")
        await self.p.command("/rate?value=1.000000")
        self.assertEqual(self.calls(), [("pause", (cast.COMMAND_TIMEOUT_S,)),
                                        ("play", (cast.COMMAND_TIMEOUT_S,))])

    async def test_seek(self):
        await self.p.command("/scrub?position=12.5")
        await self.p.command("/scrub?position=90.123456")
        self.assertEqual(self.calls(), [("seek", (12.5, cast.COMMAND_TIMEOUT_S)),
                                        ("seek", (90.123, cast.COMMAND_TIMEOUT_S))])

    async def test_stop(self):
        await self.p.command("/stop")
        self.assertEqual(self.calls(), [("stop", (cast.COMMAND_TIMEOUT_S,))])

    async def test_unknown_command_fails(self):
        with self.assertRaisesRegex(RuntimeError, "no /volume command"):
            await self.p.command("/volume?value=0.5")
        self.assertEqual(self.calls(), [])

    async def test_malformed_command_fails(self):
        for path in ("/rate", "/rate?value=fast", "/scrub?position="):
            with self.assertRaisesRegex(RuntimeError, "bad command"):
                await self.p.command(path)
        self.assertEqual(self.calls(), [])

    async def test_volume(self):
        await self.p.set_volume(level=55)
        self.assertEqual(self.p.volume_level, 0.55)
        await self.p.set_volume(level=150)
        await self.p.set_volume(level=-5)
        await self.p.set_volume(step="up")
        self.assertEqual(self.p.volume_level, 0.4)
        await self.p.set_volume(step="down")
        self.assertEqual(self.p.volume_level, 0.2)
        self.assertEqual(self.cc.calls, [("set_volume", 0.55), ("set_volume", 1.0),
                                         ("set_volume", 0.0), ("volume_up",), ("volume_down",)])

    async def test_volume_before_connecting_fails(self):
        self.p.cc = None
        with self.assertRaisesRegex(RuntimeError, "isn't connected"):
            await self.p.set_volume(level=10)


class LoadTest(unittest.TestCase):
    def test_stream_is_loaded_as_fmp4_hls_where_it_was(self):
        p = CastPlayer(device(), URL, "42.5", "Night Train", "S01E02")
        p.cc = FakeCC()
        p._load()
        [(name, args, kwargs)] = p.cc.media_controller.calls
        self.assertEqual((name, args), ("play_media", (URL, "application/x-mpegURL")))
        self.assertEqual(kwargs, {"title": "Night Train", "metadata": {"subtitle": "S01E02"},
                                  "current_time": 42.5, "stream_type": "BUFFERED",
                                  "media_info": cast.HLS_FMP4})
        self.assertIsNot(kwargs["media_info"], cast.HLS_FMP4)

    def test_no_metadata_without_a_subtitle(self):
        p = CastPlayer(device(), URL, None)
        p.cc = FakeCC()
        p._load()
        kwargs = p.cc.media_controller.calls[0][2]
        self.assertEqual((kwargs["metadata"], kwargs["current_time"], kwargs["title"]),
                         (None, 0.0, None))


class RunTest(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.reports = []
        airplay.add_playback_listener(self.reports.append)
        self.addCleanup(airplay.remove_playback_listener, self.reports.append)
        self.cc = FakeCC()
        self.loaded = []
        # cast's own module names are swapped, not asyncio.sleep or
        # threading.Thread themselves: the event loop and its executor use those.
        for patcher in (
                mock.patch.object(CastPlayer, "_connect", lambda p: self.cc),
                mock.patch.object(CastPlayer, "_load", lambda p: self.loaded.append(p.url)),
                mock.patch.object(cast, "asyncio", SimpleNamespace(
                    sleep=_fast_sleep, get_running_loop=asyncio.get_running_loop)),
                mock.patch.object(cast, "threading", SimpleNamespace(Thread=SyncThread))):
            patcher.start()
            self.addCleanup(patcher.stop)
        self.p = CastPlayer(device(), URL, 30)

    async def start(self):
        task = asyncio.ensure_future(self.p.run())
        await self.until(lambda: self.loaded)
        return task

    async def until(self, condition, timeout=1.0):
        async def wait():
            while not condition():
                await _real_sleep(0.002)
        await asyncio.wait_for(wait(), timeout)

    async def test_statuses_become_reports_until_the_end(self):
        task = await self.start()
        self.assertEqual(self.loaded, [URL])
        self.p.new_media_status(media_status("PLAYING", current_time=31.0))
        await self.until(lambda: any(r.get("position") == 31.0 for r in self.reports))
        self.assertEqual(self.reports[-1]["rate"], 1.0)
        self.assertIn("update_status", [c[0] for c in self.cc.media_controller.calls])
        self.p.new_media_status(media_status("PAUSED", current_time=40.0))
        await self.until(lambda: self.reports[-1].get("rate") == 0.0)
        self.p.new_media_status(media_status("IDLE", idle_reason="FINISHED"))
        await asyncio.wait_for(task, 1)
        self.assertEqual(self.reports[-1], {"_ended": cast.ENDED["FINISHED"]})
        self.assertEqual(self.cc.names(), ["disconnect"])  # the media ended by itself

    async def test_commands_reach_the_tv_while_it_plays(self):
        task = await self.start()
        await airplay.send_command("/rate?value=0.000000")
        await airplay.send_command("/scrub?position=12.5")
        names = [c[0] for c in self.cc.media_controller.calls]
        self.assertEqual([n for n in names if n != "update_status"], ["pause", "seek"])
        self.p.new_media_status(media_status("PLAYING"))
        self.p.new_media_status(media_status("IDLE", idle_reason="CANCELLED"))
        await asyncio.wait_for(task, 1)
        with self.assertRaises(RuntimeError):
            await airplay.send_command("/rate?value=0")          # no longer the target

    async def test_no_report_before_the_first_status(self):
        task = await self.start()
        await self.until(lambda: len(self.cc.media_controller.calls) >= 3)
        self.assertEqual(self.reports, [])
        self.p.new_media_status(media_status("BUFFERING", session=None))
        await self.until(lambda: self.reports)
        self.assertEqual(self.reports[-1], {})           # not ours yet: no duration
        task.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await task
        self.assertTrue(self.p._closed)

    async def test_playback_error_fails(self):
        task = await self.start()
        self.p.new_media_status(media_status("PLAYING"))
        self.p.new_media_status(media_status("IDLE", idle_reason="ERROR"))
        with self.assertRaisesRegex(RuntimeError, "playback error"):
            await asyncio.wait_for(task, 1)
        self.assertFalse(any("_ended" in r for r in self.reports))
        self.assertTrue(self.p._closed)

    async def test_load_failure_fails(self):
        task = await self.start()
        self.p.load_media_failed(1, 104)
        with self.assertRaisesRegex(RuntimeError, "could not load the stream"):
            await asyncio.wait_for(task, 1)

    async def test_failed_connection_fails(self):
        task = await self.start()
        self.p.new_connection_status(SimpleNamespace(status="FAILED"))
        with self.assertRaisesRegex(ConnectionError, "failed"):
            await asyncio.wait_for(task, 1)

    async def test_never_starting_fails(self):
        with mock.patch.object(cast, "STARTUP_TIMEOUT_S", 0.05):
            with self.assertRaisesRegex(RuntimeError, "did not start playing"):
                await asyncio.wait_for(self.p.run(), 1)

    async def test_connection_staying_down_fails(self):
        with mock.patch.object(cast, "LOST_AFTER_S", 0.05):
            task = await self.start()
            self.p.new_media_status(media_status("PLAYING"))
            await self.until(lambda: self.reports)
            self.p.new_connection_status(SimpleNamespace(status="LOST"))
            await _real_sleep(0.01)
            polls = len(self.cc.media_controller.calls)
            with self.assertRaisesRegex(ConnectionError, "was lost"):
                await asyncio.wait_for(task, 1)
            self.assertLessEqual(len(self.cc.media_controller.calls), polls + 1)

    async def test_connection_coming_back_keeps_playing(self):
        with mock.patch.object(cast, "LOST_AFTER_S", 0.1):
            task = await self.start()
            self.p.new_media_status(media_status("PLAYING"))
            self.p.new_connection_status(SimpleNamespace(status="LOST"))
            await _real_sleep(0.02)
            self.p.new_connection_status(SimpleNamespace(status="CONNECTED"))
            await _real_sleep(0.15)
            self.assertFalse(task.done())
            self.p.new_media_status(media_status("IDLE", idle_reason="FINISHED"))
            await asyncio.wait_for(task, 1)

    async def test_play_url_runs_a_player_on_the_tv(self):
        tv = device().connect()
        self.assertIsInstance(tv, CastTV)
        task = asyncio.ensure_future(tv.stream.play_url(URL, position=5, title="Quiet Hours"))
        await self.until(lambda: self.loaded)
        self.assertEqual((tv.player.start_position, tv.player.title), (5.0, "Quiet Hours"))
        tv.player.new_media_status(media_status("PLAYING"))
        tv.player.new_media_status(media_status("IDLE", idle_reason="FINISHED"))
        await asyncio.wait_for(task, 1)
        self.assertEqual(tv.close(), set())


class CloseTest(unittest.TestCase):
    def setUp(self):
        patcher = mock.patch.object(cast, "threading", SimpleNamespace(Thread=SyncThread))
        patcher.start()
        self.addCleanup(patcher.stop)

    def player(self, cc, state="PLAYING", ended=None):
        p = CastPlayer(device(), URL, 0)
        p.cc = cc
        p.status = media_status(state) if state else None
        p._ended = ended
        return p

    def test_our_playing_receiver_is_quit(self):
        cc = FakeCC()
        self.player(cc).close()
        self.assertEqual(cc.calls, [("quit_app", cast.COMMAND_TIMEOUT_S),
                                    ("disconnect", cast.COMMAND_TIMEOUT_S)])

    def test_paused_or_buffering_receiver_is_quit(self):
        for state in ("PAUSED", "BUFFERING"):
            cc = FakeCC()
            self.player(cc, state).close()
            self.assertEqual(cc.names(), ["quit_app", "disconnect"], state)

    def test_receiver_is_left_alone_when_not_ours(self):
        for kw in ({"cc": FakeCC(app_id="YouTube")}, {"cc": FakeCC(), "state": "IDLE"},
                   {"cc": FakeCC(), "state": None},
                   {"cc": FakeCC(), "ended": cast.ENDED["FINISHED"]}):
            self.player(**kw).close()
            self.assertEqual(kw["cc"].names(), ["disconnect"], kw)

    def test_quit_failing_still_disconnects(self):
        cc = FakeCC(quit_error=OSError("gone"))
        self.player(cc).close()
        self.assertEqual(cc.names(), ["quit_app", "disconnect"])

    def test_close_is_done_once(self):
        cc = FakeCC()
        p = self.player(cc)
        p.close()
        p.close()
        self.assertEqual(cc.names(), ["quit_app", "disconnect"])

    def test_close_before_connecting(self):
        p = CastPlayer(device(), URL, 0)
        p.close()
        self.assertTrue(p._closed)

    def test_close_releases_the_command_target(self):
        p = self.player(FakeCC())
        airplay.set_command_target(p._target)
        p.close()
        with self.assertRaises(RuntimeError):
            asyncio.run(airplay.send_command("/stop"))

    def test_close_leaves_another_target_alone(self):
        other = mock.AsyncMock()
        airplay.set_command_target(other)
        self.addCleanup(airplay.clear_command_target, other)
        self.player(FakeCC()).close()
        asyncio.run(airplay.send_command("/stop"))
        other.assert_awaited_once_with("/stop")

    def test_tv_close_closes_its_player(self):
        tv = CastTV(device())
        cc = FakeCC()
        tv.player = self.player(cc)
        self.assertEqual(tv.close(), set())
        self.assertEqual(cc.names(), ["quit_app", "disconnect"])


class ConnectTest(unittest.TestCase):
    def test_connects_by_address_and_listens(self):
        cc = mock.Mock(status=cast_status(volume_level=0.25))
        p = CastPlayer(device(), URL, 0)
        with mock.patch("pychromecast.get_chromecast_from_cast_info", return_value=cc) as get:
            self.assertIs(p._connect(), cc)
        (info, zconf), kwargs = get.call_args
        self.assertIsNone(zconf)
        self.assertEqual((info.host, info.port), ("192.168.1.189", 8009))
        self.assertEqual(info.uuid.hex, UUID)
        self.assertEqual((info.model_name, info.friendly_name), ("OLED48B56LA.DEUQLJP", "jannes rum"))
        # A known cast type: pychromecast then skips its slow HTTP probe.
        self.assertEqual(info.cast_type, "cast")
        self.assertEqual(kwargs, {"tries": 1, "timeout": cast.CONNECT_TIMEOUT_S})
        cc.register_connection_listener.assert_called_once_with(p)
        cc.register_status_listener.assert_called_once_with(p)
        cc.media_controller.register_status_listener.assert_called_once_with(p)
        self.assertEqual(p.volume_level, 0.25)

    def test_no_answer_disconnects_and_fails(self):
        cc = mock.Mock(status=None)
        cc.wait.side_effect = TimeoutError("no status")
        cc.disconnect.side_effect = TimeoutError("join", 0)     # its thread still running
        p = CastPlayer(device(), URL, 0)
        with mock.patch("pychromecast.get_chromecast_from_cast_info", return_value=cc):
            with self.assertRaisesRegex(ConnectionError, "could not connect to jannes rum"):
                p._connect()
        cc.disconnect.assert_called_once_with(timeout=0)

    def test_status_before_the_loop_is_set_is_dropped(self):
        p = CastPlayer(device(), URL, 0)
        p.new_cast_status(cast_status(volume_level=0.5))
        self.assertIsNone(p.volume_level)


if __name__ == "__main__":
    unittest.main()
