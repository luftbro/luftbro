"""config.py: where Luftbro keeps its state, and that it is this user's only."""

import json
import os
import stat
import unittest
from unittest import mock

from helpers import TempDirMixin
from luftbro import config


def mode(path):
    return stat.S_IMODE(os.stat(path).st_mode)


class ConfigDirTest(TempDirMixin, unittest.TestCase):
    def test_overrides_are_used_as_they_are(self):
        d = self.make_tempdir() / "cfg"
        c = self.make_tempdir() / "cache"
        with mock.patch.dict(config.os.environ, {"LUFTBRO_CONFIG_DIR": str(d), "LUFTBRO_CACHE_DIR": str(c)}):
            self.assertEqual(config.config_dir(), d)
            self.assertEqual(config.cache_dir(), c)
        self.assertTrue(d.is_dir() and c.is_dir())
        # Created private: history and pairing credentials live there.
        self.assertEqual((mode(d), mode(c)), (0o700, 0o700))

    def test_existing_dir_and_files_are_made_private_once(self):
        """A dir and files with wider modes (another umask, another tool) are tightened."""
        d = self.make_tempdir() / "cfg"
        d.mkdir(0o755)
        (d / "pyatv.json").write_text("{}")
        (d / "history.json").write_text("{}")
        os.chmod(d / "pyatv.json", 0o644)
        os.chmod(d / "history.json", 0o664)
        sub = d / "sub"
        sub.mkdir(0o755)
        with mock.patch.dict(config.os.environ, {"LUFTBRO_CONFIG_DIR": str(d)}):
            config.config_dir()
            self.assertEqual(mode(d), 0o700)
            self.assertEqual((mode(d / "pyatv.json"), mode(d / "history.json")), (0o600, 0o600))
            self.assertEqual(mode(sub), 0o755)         # files only
            # Once per run: a file made readable afterwards is left alone (it is
            # ours, written 0600 anyway) rather than stat'ed on every call.
            os.chmod(d / "history.json", 0o644)
            config.config_dir()
            self.assertEqual(mode(d / "history.json"), 0o644)

    def test_write_private_json_is_atomic_and_private(self):
        d = self.make_tempdir()
        path = d / "state.json"
        config.write_private_json(path, {"a": 1}, indent=2)
        self.assertEqual(json.loads(path.read_text()), {"a": 1})
        self.assertEqual(mode(path), 0o600)
        self.assertEqual([p.name for p in d.iterdir()], ["state.json"])    # no temp file left
        os.chmod(path, 0o644)
        config.write_private_json(path, {"a": 2})
        self.assertEqual((json.loads(path.read_text()), mode(path)), ({"a": 2}, 0o600))
        with self.assertRaises(TypeError):
            config.write_private_json(path, {"a": object()})
        self.assertEqual(json.loads(path.read_text()), {"a": 2})            # old file intact
        self.assertEqual([p.name for p in d.iterdir()], ["state.json"])

    def test_make_private(self):
        f = self.make_tempdir() / "pyatv.json"
        f.write_text("{}")
        os.chmod(f, 0o644)
        config.make_private(f)
        self.assertEqual(mode(f), 0o600)
        config.make_private(f.parent / "missing.json")        # quietly nothing


class StateFilesTest(TempDirMixin, unittest.TestCase):
    """What we write to the config dir is this user's only: history, the
    state file, and pyatv's credentials file (written by pyatv, tightened by us)."""

    def setUp(self):
        self.dir = self.make_tempdir()
        patcher = mock.patch.dict(config.os.environ, {"LUFTBRO_CONFIG_DIR": str(self.dir)})
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_history_and_state_are_private(self):
        from luftbro import airplay, history
        movie = self.dir / "movie.mkv"
        movie.write_bytes(b"x")
        history.record(movie, position=100, duration=1000, audio=1, subtitle=0, device_id="X")
        history.opened(movie, 1000)
        airplay.save_state({"last_device": "X"})
        self.assertEqual(mode(self.dir / "history.json"), 0o600)
        self.assertEqual(mode(self.dir / "state.json"), 0o600)
        self.assertEqual(airplay.load_state(), {"last_device": "X"})
        self.assertEqual(history.resume_info(movie)["resume_position"], 100)
        self.assertEqual(sorted(p.name for p in self.dir.iterdir()),
                         ["history.json", "movie.mkv", "state.json"])     # no temp files

    def test_history_remove(self):
        from luftbro import history
        save = dict(position=100, duration=1000, audio=1, subtitle=0, device_id="X")
        a, b, part = self.dir / "a.mkv", self.dir / "b.mkv", self.dir / "c.mkv.part"
        for f in (a, b, part):
            f.write_bytes(b"x")
            history.record(f, **save)
        (self.dir / "sub").mkdir()
        self.assertTrue(history.remove(self.dir / "sub" / ".." / "a.mkv"))      # resolved
        self.assertFalse(history.remove(a))                                     # missing entry
        self.assertTrue(a.exists())
        # A finished download goes by its old name as well.
        part.rename(self.dir / "c.mkv")
        self.assertTrue(history.remove(part))
        self.assertEqual([e["name"] for e in history.recent()], ["b.mkv"])
        # The entry of a file that is gone can be removed too.
        b.unlink()
        self.assertTrue(history.remove(b))
        self.assertEqual(json.loads((self.dir / "history.json").read_text()), {})

    def test_history_restore(self):
        from luftbro import history
        save = dict(duration=1000, audio=1, subtitle=0, device_id="X")
        a = self.dir / "a.mkv"
        a.write_bytes(b"x")
        self.assertFalse(history.restore(a))                    # nothing was removed
        history.record(a, position=100, **save)
        history.remove(a)
        self.assertEqual(history.recent(), [])
        self.assertTrue(history.restore(a))
        self.assertEqual(history.recent()[0]["resume_position"], 100)
        # What was saved after the removal is newer than what was removed.
        history.remove(a)
        history.record(a, position=500, **save)
        history.restore(a)
        self.assertEqual(history.recent()[0]["resume_position"], 500)

    def test_recent_says_where_a_show_goes_on(self):
        from luftbro import history
        names = [f"Night.Train.S01E0{n}.mkv" for n in (1, 2)]
        for n in names:
            (self.dir / n).write_bytes(b"x")
            history.record(self.dir / n, position=1000, duration=1000, audio=1, subtitle=0, device_id="X")
        by_name = {e["name"]: e for e in history.recent()}
        self.assertEqual(by_name[names[0]]["next"]["name"], names[1])
        self.assertIsNone(by_name[names[1]]["next"])            # the last one there is

    def test_pyatv_credentials_are_private_after_every_save(self):
        import asyncio
        from luftbro.airplay import PrivateFileStorage
        path = self.dir / "pyatv.json"

        async def run():
            storage = PrivateFileStorage(str(path), asyncio.get_running_loop())
            await storage.load()
            await storage.save()
            self.assertEqual(mode(path), 0o600)
            os.chmod(path, 0o644)
            await storage.save()
            self.assertEqual(mode(path), 0o600)
        asyncio.run(run())

    def test_pyatv_credentials_survive_a_failed_save(self):
        import asyncio
        from unittest import mock
        from luftbro import config
        from luftbro.airplay import PrivateFileStorage
        path = self.dir / "pyatv.json"
        loop = asyncio.new_event_loop()
        self.addCleanup(loop.close)
        storage = PrivateFileStorage(str(path), loop)
        storage._save_file({"devices": ["paired"]})
        with mock.patch.object(config.json, "dumps", side_effect=OSError("disk full")):
            with self.assertRaises(OSError):
                storage._save_file({"devices": []})
        self.assertEqual(path.read_text(), '{"devices": ["paired"]}')
        self.assertEqual(sorted(p.name for p in self.dir.iterdir()), ["pyatv.json"])

    def test_saving_a_paused_film_keeps_when_it_was_watched(self):
        from unittest import mock
        from luftbro import history
        movie = self.dir / "movie.mkv"
        movie.write_bytes(b"x")
        save = dict(duration=7200, audio=1, subtitle=0, device_id="X")

        def at(t, position):
            with mock.patch.object(history.time, "time", return_value=t):
                history.record(movie, position=position, **save)
            return history.resume_info(movie)["updated_at"]

        self.assertEqual(at(1000, 3600), 1000)
        self.assertEqual(at(40_000, 3600.4), 1000)      # paused overnight, saved again
        self.assertEqual(at(41_000, 3700), 41_000)      # playing again

    def test_state_updates_merge(self):
        from luftbro import airplay
        airplay.update_state(last_device="X")
        airplay.update_state(known_devices={"Y": {}})
        self.assertEqual(airplay.load_state(), {"last_device": "X", "known_devices": {"Y": {}}})


if __name__ == "__main__":
    unittest.main()
