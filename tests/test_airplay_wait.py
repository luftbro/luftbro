"""The patched status poll: a TV that closes the connection stopped playback
there; a connection that dies after a silence (the Mac slept) was lost."""

import asyncio
import unittest
from unittest import mock

import helpers  # noqa: F401 - isolates the config dir
from luftbro import airplay

ConnectionLostError = airplay._player.exceptions.ConnectionLostError


class Player:
    """Just what _wait_for_media_to_end uses: rtsp.connection.get."""

    def __init__(self, get):
        self.rtsp = mock.Mock()
        self.rtsp.connection.get = get


class WaitForMediaToEndTest(unittest.TestCase):
    def run_poll(self, clock):
        async def closed(path, allow_error=True):
            raise ConnectionLostError("connection was lost")

        with mock.patch.object(airplay.time, "time", side_effect=clock):
            return asyncio.run(airplay._wait_for_media_to_end(Player(closed)))

    def test_closed_right_away_is_a_stop_on_the_tv(self):
        self.assertIsNone(self.run_poll(iter([100.0, 101.0]).__next__))

    def test_closed_after_a_silence_is_a_lost_connection(self):
        # 42 s between the last answer and the error: the Mac was asleep.
        with self.assertRaisesRegex(ConnectionLostError, r"no answer for 42 s"):
            self.run_poll(iter([100.0, 142.0, 142.0]).__next__)


class PausedScreensaverTest(unittest.TestCase):
    """Paused, the Apple TV's screensaver leaves status polls unanswered: the
    connection is held, and playing again carries on with it."""

    def poll(self, answers):
        answers = iter(answers)

        async def get(path, allow_error=True):
            a = next(answers)
            if isinstance(a, BaseException):
                raise a
            return a

        reports = []
        airplay.add_playback_listener(reports.append)
        try:
            with mock.patch.object(airplay.asyncio, "sleep", mock.AsyncMock()), \
                    mock.patch.object(airplay._player, "decode_bplist_from_body",
                                      side_effect=lambda r: airplay._report(r.parsed) or r.parsed):
                asyncio.run(airplay._wait_for_media_to_end(Player(get)))
        finally:
            airplay.remove_playback_listener(reports.append)
        return reports

    @staticmethod
    def report(rate):
        return mock.Mock(code=200, body=b"x", parsed={"duration": 600.0, "position": 50.0, "rate": rate})

    def test_unanswered_polls_while_paused_keep_the_connection(self):
        silent = TimeoutError("no response to GET /playback-info (HTTP/1.1)")
        closed = ConnectionLostError("connection was lost")
        reports = self.poll([self.report(0.0)] + [silent] * 3
                            + [mock.Mock(code=500, body=b"")] * 12
                            + [self.report(1.0), closed])
        self.assertEqual(sum("_unanswered" in r for r in reports), 3)
        self.assertEqual(reports[-2]["rate"], 1.0)
        self.assertIn("closed the connection", reports[-1]["_ended"])

    def test_no_media_reports_say_how_it_ended(self):
        empty = mock.Mock(code=200, body=b"x", parsed={})
        reports = self.poll([self.report(1.0)] + [empty] * airplay.END_AFTER_MISSES)
        self.assertEqual(reports[-1], {"_ended": f"it reported no media {airplay.END_AFTER_MISSES} times in a row"})

    def test_unanswered_poll_while_playing_is_a_lost_connection(self):
        with self.assertRaises(TimeoutError):
            self.poll([self.report(1.0), TimeoutError("no response")])


if __name__ == "__main__":
    unittest.main()
