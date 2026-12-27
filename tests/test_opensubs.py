"""Subtitles from OpenSubtitles.com, against a local server that answers as
their documentation says. Nothing here goes on the network."""

import http.server
import json
import os
import shutil
import struct
import threading
import unittest
from pathlib import Path
from unittest import mock
from urllib.parse import parse_qsl, urlparse

from helpers import TempDirMixin, audio_stream, make_media, sub_stream, video_stream
from luftbro import media as media_mod
from luftbro import opensubs

SRT = b"1\n00:00:01,000 --> 00:00:02,000\nHello\n"


def item(file_id, release="Night.Train.S01E03", **attributes):
    return {"id": str(file_id), "type": "subtitle",
            "attributes": {"language": "en", "download_count": 10, "release": release, "comments": None,
                           "feature_details": {"feature_id": 1, "title": "Quiet Hours", "parent_title": "Night Train",
                                               "season_number": 1, "episode_number": 3},
                           "files": [{"file_id": file_id, "cd_number": 1, "file_name": release}], **attributes}}


class FakeService(http.server.BaseHTTPRequestHandler):
    log = []
    remaining = 20
    results = []
    token = "token-1"
    redirect = False

    def log_message(self, *args):
        pass

    def answer(self, status, body, raw=None, headers=()):
        data = raw if raw is not None else json.dumps(body).encode()
        self.send_response(status)
        for k, v in headers:
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def handle_any(self):
        cls = type(self)
        u = urlparse(self.path)
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or b"{}")
        cls.log.append((self.command, u.path, dict(parse_qsl(u.query)), body, dict(self.headers)))
        if u.path == "/file.srt":
            return self.answer(200, None, raw=SRT)
        if self.headers.get("Api-Key") != "test-key" or not self.headers.get("User-Agent", "").startswith("Luftbro v"):
            return self.answer(403, {"message": "You cannot consume this service"})
        if u.path == "/login":
            if body != {"username": "someone", "password": "right"}:
                return self.answer(401, {"message": "Error, invalid username/password", "status": 401})
            return self.answer(200, {"user": {"allowed_downloads": 20}, "base_url": "evil.example.com",
                                     "token": cls.token, "status": 200})
        if u.path == "/subtitles":
            if cls.redirect:
                cls.redirect = False
                return self.answer(301, {}, headers=[("Location", "/subtitles?query=sorted")])
            return self.answer(200, {"total_pages": 1, "data": cls.results})
        if self.headers.get("Authorization") != f"Bearer {cls.token}":
            return self.answer(406, {"message": "invalid token"})
        if u.path == "/infos/user":
            return self.answer(200, {"data": {"allowed_downloads": 20, "remaining_downloads": cls.remaining}})
        if u.path == "/logout":
            return self.answer(200, {"message": "token successfully destroyed", "status": 200})
        if u.path == "/download":
            if body.get("file_id") == 404:
                return self.answer(406, {"message": "Invalid file_id", "status": 406})
            cls.remaining -= 1
            quota = {"requests": 21 - cls.remaining, "remaining": cls.remaining,
                     "reset_time": "7 hours", "reset_time_utc": "2026-01-01T00:00:00.000Z", "message": "…"}
            if cls.remaining < 0:
                return self.answer(406, quota)
            return self.answer(200, {**quota, "link": f"http://{self.headers['Host']}/file.srt", "file_name": "x.srt"})
        self.answer(404, {})

    do_GET = do_POST = do_DELETE = handle_any


class ServiceCase(TempDirMixin, unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), FakeService)
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()

    def setUp(self):
        FakeService.log = []
        FakeService.remaining = 20
        FakeService.results = [item(1)]
        FakeService.token = "token-1"
        env = mock.patch.dict(os.environ, {
            "LUFTBRO_OPENSUBTITLES_URL": f"http://127.0.0.1:{self.server.server_address[1]}",
            "LUFTBRO_OPENSUBTITLES_KEY": "test-key",
            "LUFTBRO_CONFIG_DIR": str(self.make_tempdir())})
        env.start()
        self.addCleanup(env.stop)
        self.dir = self.make_tempdir()
        self.media = make_media(self.dir, [video_stream(0), audio_stream(1), sub_stream(2)],
                                name="Night.Train.S01E03.1080p.WEB-DL-GRP.mkv", content=b"\1" * 200_000)
        self.addCleanup(shutil.rmtree, opensubs.fallback_dir(self.media), True)
        self.service = opensubs.OpenSubtitles()

    def signed_in(self):
        self.service.login("someone", "right")
        return self.service


class SignInTest(ServiceCase):
    def test_nothing_is_sent_before_sign_in(self):
        for call in (lambda: self.service.search(self.media, ["en"]), lambda: self.service.download(1)):
            with self.assertRaises(opensubs.SubtitleServiceError) as e:
                call()
            self.assertEqual(e.exception.reason, "sign_in")
        self.assertEqual(FakeService.log, [])

    def test_sign_in_and_out(self):
        account = self.service.login("someone", "right")
        self.assertEqual((account["signed_in"], account["username"], account["remaining"]), (True, "someone", 20))
        self.assertFalse(self.service.logout()["signed_in"])
        self.assertEqual([e[1] for e in FakeService.log], ["/login", "/infos/user", "/logout"])

    def test_wrong_password_is_tried_once(self):
        with self.assertRaises(opensubs.SubtitleServiceError) as e:
            self.service.login("someone", "wrong")
        self.assertEqual(e.exception.reason, "sign_in")
        self.assertEqual(len(FakeService.log), 1)
        self.assertFalse(self.service.account()["signed_in"])

    def test_only_opensubtitles_hosts_get_the_token(self):
        self.signed_in()
        self.assertIsNone(self.service.base)            # base_url was evil.example.com
        for url, ok in (("https://vip-api.opensubtitles.com/x", True), ("https://opensubtitles.com.evil.io/", False),
                        ("http://api.opensubtitles.com/", False), ("https://notopensubtitles.com/", False)):
            self.assertEqual(opensubs._theirs(url), ok, url)

    def saved(self):
        return opensubs.OpenSubtitles._saved_file()

    def test_an_expired_token_is_renewed(self):
        self.signed_in()
        FakeService.token = "token-2"
        self.assertEqual(self.service.download(1), SRT)
        self.assertEqual([e[1] for e in FakeService.log].count("/login"), 2)

    def test_the_sign_in_outlives_the_backend(self):
        self.signed_in()
        self.assertEqual(self.saved().stat().st_mode & 0o777, 0o600)
        FakeService.log = []
        again = opensubs.OpenSubtitles()
        account = again.account()
        self.assertEqual((account["signed_in"], account["username"]), (True, "someone"))
        self.assertEqual(FakeService.log, [])               # nothing sent just by looking
        self.assertEqual(len(again.search(self.media, ["en"])), 1)
        self.assertEqual(again.account()["remaining"], 20)

    def test_sign_out_removes_the_saved_password(self):
        self.signed_in().logout()
        self.assertFalse(self.saved().exists())
        self.assertFalse(opensubs.OpenSubtitles().account()["signed_in"])

    def test_a_password_changed_there_is_tried_once(self):
        self.signed_in()
        self.saved().write_text(json.dumps({"username": "someone", "password": "old"}))
        FakeService.log = []
        again = opensubs.OpenSubtitles()
        for _ in range(2):
            with self.assertRaises(opensubs.SubtitleServiceError) as e:
                again.search(self.media, ["en"])
            self.assertEqual(e.exception.reason, "sign_in")
        self.assertEqual([e[1] for e in FakeService.log], ["/login"])

    def test_without_a_key_it_is_off(self):
        with mock.patch.dict(os.environ, {"LUFTBRO_OPENSUBTITLES_KEY": ""}), mock.patch.object(opensubs, "API_KEY", ""):
            self.assertFalse(self.service.account()["available"])


class SearchTest(ServiceCase):
    def sent(self):
        return [e for e in FakeService.log if e[1] == "/subtitles"]

    def test_sends_title_and_hash_but_not_the_file_name(self):
        self.signed_in().search(self.media, ["sv", "EN"])
        query = self.sent()[-1][2]
        self.assertEqual(query, {"episode_number": "3", "languages": "en,sv", "query": "night train",
                                 "season_number": "1", "type": "episode",
                                 "moviehash": opensubs.movie_hash(self.media.path)})
        self.assertEqual(list(query), sorted(query))

    def test_a_film_a_year_off_is_searched_without_the_year(self):
        FakeService.results = []
        film = make_media(self.dir, [video_stream(0), audio_stream(1)], name="Deep.Water.2021.mkv")
        self.signed_in().search(film, ["nb"])
        self.assertEqual([e[2].get("year") for e in self.sent()], ["2021", None])
        self.assertEqual(self.sent()[0][2]["languages"], "no")
        self.assertNotIn("moviehash", self.sent()[0][2])       # too small a file

    def test_best_first_and_split_films_left_out(self):
        split = item(9)
        split["attributes"]["files"] *= 2
        FakeService.results = [item(1, download_count=900), item(2, ai_translated=True, download_count=9999),
                               item(3, from_trusted=True), item(4, "Night.Train.S01E03.1080p.WEBRip.x264-GRP"), split]
        found = self.signed_in().search(self.media, ["en"])
        self.assertEqual([r["file_id"] for r in found], [4, 3, 1, 2])
        self.assertEqual([r["same_release"] for r in found], [True, False, False, False])

    def test_the_hash_doesnt_outweigh_the_film_and_release(self):
        film = make_media(self.dir, [video_stream(0), audio_stream(1)],
                          name="Deep.Water.Rising.2018.1080p.BluRay.x264-[GRP.AM].mp4")

        def entry(n, release, title="Deep Water: Rising", year=2018, **a):
            return item(n, release, feature_details={"feature_id": title, "title": title, "year": year}, **a)
        FakeService.results = [
            entry(1, "Other.Film.2019.1080p.WEBRip.x264-[GRP.LT]", "Other Film", 2019, moviehash_match=True, download_count=10 ** 6),
            entry(2, "Deep Water Rising 2018 720p HD-CAM X264 HQ-CPG", moviehash_match=True, from_trusted=True, download_count=10 ** 5),
            entry(3, "EXTRAS.1080p.WEB-DL.X264 (EXTRAS ONLY)", moviehash_match=True),
            entry(4, "1080p.WEB-DL.H264.AC3-EVO", moviehash_match=True, from_trusted=True, download_count=10 ** 6),
            entry(5, "Deep.Water.Rising.2018.720p.BluRay.x264-SPARKS", from_trusted=True),
            entry(6, "Deep.Water.Rising.2018.1080p.BluRay.x264-.GRP.AM"), entry(6, "the same one again")]
        found = self.signed_in().search(film, ["en"])
        self.assertEqual([r["file_id"] for r in found], [6, 5, 4, 2])
        self.assertTrue(found[0]["same_release"])
        self.assertEqual(self.sent()[0][2]["query"], "deep water rising")

    def test_a_title_in_another_language(self):
        def entry(n, film, **a):
            return item(n, feature_details={"feature_id": film, "title": f"Film {film}", "year": 2018}, **a)
        FakeService.results = [entry(1, 7, moviehash_match=True), entry(2, 8, moviehash_match=True), entry(3, 7)]
        film = make_media(self.dir, [video_stream(0), audio_stream(1)], name="Djupt.vatten.2018.mkv")
        found = self.signed_in().search(film, ["sv"])
        self.assertEqual({r["file_id"] for r in found}, {1, 3})
        self.assertEqual(found[0]["film"], "Film 7")        # the list says which film

    def test_a_number_that_looks_like_a_year(self):
        film = make_media(self.dir, [video_stream(0), audio_stream(1)], name="Deep.Water.2049.2017.mkv")
        self.assertEqual(opensubs.search_params(film, ["en"])["query"], "deep water")
        film = make_media(self.dir, [video_stream(0), audio_stream(1)], name="1917.2019.mkv")
        self.assertEqual(opensubs.search_params(film, ["en"])["query"], "1917")

    def test_a_full_page_asks_for_the_most_downloaded_too(self):
        FakeService.results = [item(n) for n in range(1, 51)]
        self.signed_in().search(self.media, ["en"])
        first, second = [e[2] for e in self.sent()]
        self.assertIn("moviehash", first)
        self.assertNotIn("moviehash", second)
        self.assertEqual(second["order_by"], "download_count")

    def test_follows_a_redirect(self):
        self.signed_in()
        FakeService.redirect = True
        self.assertEqual(len(self.service.search(self.media, ["en"])), 1)
        self.assertEqual(self.sent()[-1][2], {"query": "sorted"})

    def test_hash(self):
        f = self.dir / "hash.bin"
        words = [2 ** 64 - 1] + [0] * (opensubs.HASH_BLOCK // 8 - 1)
        block = struct.pack(f"<{len(words)}Q", *words)
        f.write_bytes(block + b"\0" * 100 + block)
        size = f.stat().st_size
        self.assertEqual(opensubs.movie_hash(f), f"{size - 2:016x}")        # sums wrap at 64 bits
        f.write_bytes(b"x" * 1000)
        self.assertIsNone(opensubs.movie_hash(f))


class DownloadTest(ServiceCase):
    def test_the_file_is_fetched_without_key_or_token(self):
        self.assertEqual(self.signed_in().download(1), SRT)
        headers = {k.lower() for k in FakeService.log[-1][4]}
        self.assertFalse(headers & {"api-key", "authorization"})
        self.assertEqual(self.service.account()["remaining"], 19)

    def test_the_406s_are_told_apart(self):
        self.signed_in()
        with self.assertRaises(opensubs.SubtitleServiceError) as e:
            self.service.download(404)
        self.assertEqual(e.exception.reason, "")
        FakeService.remaining = 0
        with self.assertRaises(opensubs.SubtitleServiceError) as e:
            self.service.download(1)
        self.assertEqual(e.exception.reason, "quota")
        self.assertIn("7 hours", str(e.exception))
        self.assertEqual(self.service.account()["remaining"], 0)

    def test_saved_beside_the_video_and_last_in_the_list(self):
        (self.dir / "Night.Train.S01E03.1080p.WEB-DL-GRP.sv.srt").write_bytes(b"sv --> sv")
        self.media.subs += media_mod.find_sidecar_subs(self.media.path)
        before = list(self.media.subs)
        first = opensubs.save(self.media, SRT, "en")
        self.media.add_downloads()
        second = opensubs.save(self.media, SRT + b"!", "en", hearing_impaired=True)
        self.media.add_downloads()
        self.assertEqual(first.name, "Night.Train.S01E03.1080p.WEB-DL-GRP.en.opensubtitles.srt")
        self.assertEqual(self.media.subs[:2], before)           # their ids hold
        self.assertEqual([t.file for t in self.media.subs[2:]], [first, second])
        self.assertEqual([(t.lang, t.title) for t in self.media.subs[2:]],
                         [("en", "OpenSubtitles"), ("en", "SDH OpenSubtitles")])
        kept = self.media.subs[2]
        self.media.add_downloads()
        self.assertIs(self.media.subs[2], kept)
        # The same order when the file is opened again.
        again = make_media(self.dir, [video_stream(0), audio_stream(1), sub_stream(2)],
                           name=self.media.path.name, content=b"\1" * 200_000)
        self.assertEqual([t.file for t in again.subs], [t.file for t in self.media.subs])

    def test_never_over_another_file(self):
        first = opensubs.save(self.media, SRT, "en")
        self.assertEqual(opensubs.save(self.media, SRT, "en"), first)
        other = opensubs.save(self.media, SRT + b"!", "en")
        self.assertNotEqual(other, first)
        self.assertEqual(first.read_bytes(), SRT)

    def test_a_folder_that_cant_be_written_to(self):
        os.chmod(self.dir, 0o500)
        self.addCleanup(os.chmod, self.dir, 0o700)
        f = opensubs.save(self.media, SRT, "pt-br", forced=True)
        self.assertEqual(f.parent, opensubs.fallback_dir(self.media))
        self.media.add_downloads()
        t = self.media.subs[-1]
        self.assertEqual((t.file, t.lang, t.forced, t.title), (f, "pt", True, "Brazilian OpenSubtitles"))

    def test_api(self):
        from luftbro import api
        c = mock.Mock(spec=["opensubs", "_media"], opensubs=self.service)
        c._media.return_value = self.media
        for a in ("login", "logout", "search", "download"):
            setattr(c, "_subtitles_" + a, getattr(api.Controller, "_subtitles_" + a).__get__(c))
        call = lambda a, body: api.Controller.subtitles_online(c, a, body)  # noqa: E731
        self.assertEqual(call("search", {"path": "x", "languages": ["en"]})["reason"], "sign_in")
        self.assertTrue(call("login", {"username": " someone ", "password": "right"})["ok"])
        self.assertEqual(len(call("search", {"path": "x", "languages": ["en"]})["results"]), 1)
        r = call("download", {"path": "x", "file_id": 1, "language": "en"})
        self.assertEqual((r["ok"], r["subtitle"], r["remaining"]), (True, 2, 19))
        self.assertEqual(Path(self.media.subs[1].file).read_bytes(), SRT)
        with self.assertRaises(api.ApiError):
            call("download", {"path": "x", "file_id": 1, "language": "../../en"})


if __name__ == "__main__":
    unittest.main()
