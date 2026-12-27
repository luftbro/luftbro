"""Finding and downloading subtitles on OpenSubtitles.com.

Nothing here runs by itself: a search or a download is always one the user
asked for, and only while signed in to their own (free) account, which is
whose daily downloads are used. Their token lasts a day and lives in memory
only; the username and password are kept until Sign Out in the config dir
(opensubtitles.json, readable by this user only, as the Apple TV pairing is),
to sign in again with. Not in the keychain: an ad-hoc signed app is another
app to it after every update, and can't read what the last version saved.

A search sends the film's hash (its size and a sum of its first and last
64 KiB) and its title, season and episode as Luftbro reads them from the name,
not the file name itself.

A downloaded file is saved next to the video ("Film.en.opensubtitles.srt"),
where any player finds it, or in the config dir when that folder can't be
written to.
"""

import json
import os
import re
import struct
import threading
import unicodedata
from pathlib import Path
from urllib.parse import urlparse

import requests

from . import __version__, names
from .config import config_dir, write_private_json

API_URL = "https://api.opensubtitles.com/api/v1"
# Identifies the app, as OpenSubtitles requires of each one; it is no secret
# and gives access to nobody's account. Empty: the feature is off.
API_KEY = "B0d1glEbWSOi5rxBvc6rCP3IH9HYVRHb"
TIMEOUT_S = 15
MAX_FILE_BYTES = 5_000_000
MAX_RESULTS = 30
HASH_BLOCK = 65536
HASH_MAX_BYTES = 9_000_000_000        # OpenSubtitles keeps no hashes of larger files
MARK = "opensubtitles"      # in the name of every file saved here

# Luftbro's codes that OpenSubtitles writes another way.
LANGUAGES = {"nb": "no", "nn": "no", "pt": "pt-pt", "zh": "zh-cn"}

# What a region adds to a language, as a word for the track's title.
REGIONS = {"pt-br": "Brazilian", "pt-pt": "", "zh-cn": "Simplified", "zh-tw": "Traditional"}


class SubtitleServiceError(Exception):
    """`reason`: "sign_in" (not signed in, or no longer), "quota" (no
    downloads left today) or "" for anything else."""

    def __init__(self, message, reason=""):
        super().__init__(message)
        self.reason = reason


def movie_hash(path):
    """OpenSubtitles' hash of a video: its size plus the 64-bit words of its
    first and last 64 KiB, as 16 hex digits. None for a file too small or too large."""
    size = os.path.getsize(path)
    if not 2 * HASH_BLOCK < size < HASH_MAX_BYTES:
        return None
    total = size
    with open(path, "rb") as f:
        for at in (0, size - HASH_BLOCK):
            f.seek(at)
            block = f.read(HASH_BLOCK)
            if len(block) != HASH_BLOCK:
                return None
            total += sum(struct.unpack(f"<{HASH_BLOCK // 8}Q", block))
    return f"{total & 0xFFFFFFFFFFFFFFFF:016x}"


def is_download(path):
    return MARK in Path(path).name.lower()


def fallback_dir(media):
    """Where a film's downloads go when its own folder can't be written to."""
    return config_dir() / "subtitles" / re.sub(r"[^0-9a-f]+", "-", media.fingerprint)


def _title(info, media):
    title = info["show"] or info["title"] or names.without_partial(media.path).stem
    return re.sub(r"\s*\(\d{4}\)$", "", title)


def search_params(media, languages):
    info = names.parse(media.path)
    params = {"languages": ",".join(sorted({LANGUAGES.get(c.lower(), c.lower()) for c in languages}))}
    params["query"] = _title(info, media).lower()
    if info["kind"] == "episode" and info["episode"] is not None:
        params["type"] = "episode"
        params["episode_number"] = info["episode"]
        if info["season"] is not None:
            params["season_number"] = info["season"]
    elif info["year"]:
        params["year"] = info["year"]
        # OpenSubtitles takes the number in "Blade Runner 2049" for a year and
        # finds nothing; rank() keeps the right film.
        params["query"] = re.sub(r"(?<=\w)\s+(19|20)\d\d$", "", params["query"])
    # A download in progress has neither its size nor its end yet.
    if not media.partial and (h := movie_hash(media.path)):
        params["moviehash"] = h
    # Sorted: OpenSubtitles redirects any other order to this one.
    return dict(sorted(params.items()))


# Where a release was taken from. Each source has its own cut and start, so
# subtitles seldom fit another one; a camera copy's fit nothing else.
_SOURCES = [("cam", r"(hd|hq)?-?cam(rip)?|(hd)?-?ts(rip)?|telesync|(hd)?-?tc|telecine|(dvd)?scr(eener)?"),
            ("disc", r"blu-?ray|bd-?rip|br-?rip|bdremux|uhd|remux"),
            ("web", r"web|web-?dl|web-?rip|amzn|dsnp|hmax|atvp"),
            ("tv", r"hdtv|pdtv|tv-?rip"), ("dvd", r"dvd|dvd-?rip|dvd-?[59r]")]
_SOURCES = [(name, re.compile(rf"(?i)(?<![a-z0-9])(?:{p})(?![a-z0-9])")) for name, p in _SOURCES]
_EXTRAS_RE = re.compile(r"(?i)\b(extras|extra.features|deleted.scenes|not.(the.)?movie)\b")


def _release(name):
    """(source, resolution, group) as a release name tells them, None for what it doesn't."""
    source = next((n for n, p in _SOURCES if p.search(name)), None)
    size = re.search(r"(?i)(?<!\d)(480|576|720|1080|2160)p", name)
    # "x264-[GRP.AM]", "x264-.GRP.AM", "H264-GRP.eng"; no group after "WEB-DL" or "Blu-ray".
    m = re.search(r"(?i)(?:[xh]\.?26[45]|xvid|hevc|av1|aac[\d.]*|e?-?ac-?3|dd[p+]?[\d.]*|dts|atmos|dl|rip|ray|hdtv)"
                  r"-[\[.]?([a-z][a-z0-9]+)", name)
    group = m.group(1).lower() if m and m.group(1).lower() not in ("dl", "rip", "ray") else None
    return source, size and size.group(1), group


def _plain(title):
    title = "".join(c for c in unicodedata.normalize("NFKD", title or "") if not unicodedata.combining(c))
    return re.sub(r"[\W_]+", " ", title.replace("&", "and").replace("'", "").replace("’", "").casefold()).strip()


def _is_the_film(item, info, title):
    """The entry is for the film or episode the file's name says."""
    d = (item.get("attributes") or {}).get("feature_details") or {}
    if info["kind"] == "episode" and info["episode"] is not None:
        return (_plain(d.get("parent_title")) == _plain(title) and d.get("episode_number") == info["episode"]
                and info["season"] in (None, d.get("season_number")))
    years = info["year"], d.get("year")
    return _plain(d.get("title")) == _plain(title) and (not all(years) or abs(years[0] - years[1]) <= 1)


def rank(items, media):
    """Search results for the list: this film only, best fit first.

    The hash alone proves little. Any player's user can tie a subtitle to a
    file, and popular files have dozens tied to them: other films, camera
    copies, bonus material. So the release name counts for more.
    """
    info = names.parse(media.path)
    title = _title(info, media)
    unique = {str(i.get("id")): i for i in reversed(items)}
    items = list(reversed(unique.values()))
    ours = [i for i in items if _is_the_film(i, info, title)]
    certain = bool(ours)
    if not certain:
        # The name may be in another language than theirs: go by what the title found.
        def film(i):
            return ((i.get("attributes") or {}).get("feature_details") or {}).get("feature_id")
        films = {film(i) for i in items if not (i.get("attributes") or {}).get("moviehash_match")}
        ours = [i for i in items if film(i) in films] or items
    source, size, group = _release(names.without_partial(media.path).stem)
    found = []
    for item in ours:
        result = _result(item)
        if result is None:
            continue
        a = item["attributes"]
        name = f"{result['release']} {a['files'][0].get('file_name') or ''}"
        if _EXTRAS_RE.search(name) and not _EXTRAS_RE.search(title):
            continue
        their_source, their_size, their_group = _release(name)
        same_source = source is not None and source == their_source
        score = 0
        if their_source == "cam" and source != "cam":
            score -= 20
        elif same_source:
            score += 4
        elif source and their_source:
            score -= 2
        same_group = group is not None and group == their_group
        score += 3 * same_group + (size is not None and size == their_size) + 2 * bool(a.get("moviehash_match"))
        score += result["trusted"]
        d = a.get("feature_details") or {}
        # Which film it is for, where that needs saying.
        result["film"] = None if certain else d.get("movie_name") or d.get("title")
        result["same_release"] = same_source and same_group and size == their_size
        found.append((result["ai_translated"], -score, -result["downloads"], result))
    found.sort(key=lambda f: f[:3])
    return [f[3] for f in found[:MAX_RESULTS]]


def _result(item):
    a = item.get("attributes") or {}
    files = a.get("files") or []
    # Films split over several CDs have a file for each: no use for one video.
    if len(files) != 1 or not files[0].get("file_id"):
        return None
    return {"file_id": files[0]["file_id"], "language": (a.get("language") or "").lower(),
            "release": a.get("release") or files[0].get("file_name") or "",
            "hearing_impaired": bool(a.get("hearing_impaired")),
            "forced": bool(a.get("foreign_parts_only")),
            "ai_translated": bool(a.get("ai_translated")),
            "trusted": bool(a.get("from_trusted")),
            "downloads": a.get("download_count") or 0}


def _file_name(media, language, hearing_impaired, forced, n):
    base, region = language.lower().split("-")[0], REGIONS.get(language.lower(), "")
    base = "nb" if base == "no" else base           # as media.py names Norwegian
    parts = [names.without_partial(media.path).stem, base, region, "forced" if forced else "",
             "SDH" if hearing_impaired else "", MARK, str(n) if n > 1 else "", "srt"]
    return ".".join(p for p in parts if p)


def save(media, content, language, hearing_impaired=False, forced=False):
    """Write a downloaded file as a new one, never over another."""
    for folder in (media.path.parent, fallback_dir(media)):
        try:
            folder.mkdir(parents=True, exist_ok=True)
            for n in range(1, 100):
                f = folder / _file_name(media, language, hearing_impaired, forced, n)
                try:
                    with open(f, "xb") as out:
                        out.write(content)
                    return f
                except FileExistsError:
                    if f.read_bytes() == content:
                        return f
        except OSError:
            continue
    raise SubtitleServiceError("The subtitles couldn’t be saved.")


def _theirs(url):
    """An https address of OpenSubtitles' own, or of the test server."""
    u = urlparse(url)
    host = u.hostname or ""
    if u.scheme == "https" and (host == "opensubtitles.com" or host.endswith(".opensubtitles.com")):
        return True
    test = os.environ.get("LUFTBRO_OPENSUBTITLES_URL")
    return bool(test) and u.netloc == urlparse(test).netloc


class OpenSubtitles:
    def __init__(self):
        self._lock = threading.Lock()
        self._forget()

    @staticmethod
    def _saved_file():
        return config_dir() / "opensubtitles.json"

    def _saved(self):
        """(username, password) as last signed in with, or None."""
        try:
            data = json.loads(self._saved_file().read_text())
            return data["username"], data["password"]
        except (OSError, ValueError, KeyError, TypeError):
            return None

    def _forget(self):
        self.token = None
        self.base = None
        self.user = None            # {"username", "remaining", "allowed", "resets_at"}

    @property
    def key(self):
        return os.environ.get("LUFTBRO_OPENSUBTITLES_KEY") or API_KEY

    def account(self):
        saved = self._saved() if self.token is None else None
        return {"available": bool(self.key), "signed_in": self.token is not None or saved is not None,
                **(self.user or {"username": saved and saved[0], "remaining": None, "allowed": None, "resets_at": None})}

    def login(self, username, password):
        with self._lock:
            self._forget()
            r = self._request("POST", "/login", json={"username": username, "password": password}, signed=False)
            if r.status_code in (400, 401):
                raise SubtitleServiceError("Wrong username or password. OpenSubtitles wants the username, not the email address.",
                                           "sign_in")
            body = self._body(r)
            if not body.get("token"):
                raise SubtitleServiceError("OpenSubtitles didn’t accept the sign-in.", "sign_in")
            user = body.get("user") or {}
            self.token = body["token"]
            # VIP accounts are answered by another host.
            host = body.get("base_url")
            if host and _theirs(f"https://{host}"):
                self.base = f"https://{host}/api/v1"
            self.user = {"username": username, "allowed": user.get("allowed_downloads"),
                         "remaining": None, "resets_at": None}
            try:
                data = self._body(self._request("GET", "/infos/user")).get("data") or {}
                self.user["remaining"] = data.get("remaining_downloads")
                self.user["allowed"] = data.get("allowed_downloads", self.user["allowed"])
            except SubtitleServiceError:
                pass                # only the count is missing
        try:
            write_private_json(self._saved_file(), {"username": username, "password": password})
        except OSError:
            pass                    # signed in all the same, until Luftbro quits
        return self.account()

    def logout(self):
        with self._lock:
            if self.token:
                try:
                    self._request("DELETE", "/logout")
                except SubtitleServiceError:
                    pass            # the token is dropped here all the same
            self._forget()
            self._saved_file().unlink(missing_ok=True)
        return self.account()

    def _signed_in(self, call):
        """`call()`, signing in with the saved password first when there is no
        token, and once more when OpenSubtitles says it has expired."""
        fresh = self.token is None
        if fresh:
            self._sign_in_again()
        try:
            return call()
        except SubtitleServiceError as e:
            if fresh or e.reason != "sign_in":
                raise
            self._sign_in_again()
            return call()

    def _sign_in_again(self):
        saved = self._saved()
        if saved is None:
            raise SubtitleServiceError("Sign in to OpenSubtitles first.", "sign_in")
        try:
            self.login(*saved)
        except SubtitleServiceError as e:
            if e.reason == "sign_in":       # changed there: never tried again
                self._saved_file().unlink(missing_ok=True)
            raise

    def search(self, media, languages):
        return self._signed_in(lambda: self._search(media, languages))

    def _search(self, media, languages):
        params = search_params(media, languages)
        body = self._body(self._request("GET", "/subtitles", params=params))
        if not body.get("data") and params.pop("year", None):
            # File names are often a year off (festival or release at home).
            body = self._body(self._request("GET", "/subtitles", params=params))
        items = list(body.get("data") or [])
        if len(items) >= (body.get("per_page") or 50):
            # A page comes in no useful order, and with a hash there is only
            # one: the most downloaded are asked for by themselves.
            params.pop("moviehash", None)
            params.update(order_by="download_count", order_direction="desc")
            for page in (1, 2):
                if page > 1:
                    params["page"] = page
                more = self._body(self._request("GET", "/subtitles", params=dict(sorted(params.items()))))
                items += more.get("data") or []
                if page >= (more.get("total_pages") or 1):
                    break
        return rank(items, media)

    def download(self, file_id):
        """The subtitle file's content (UTF-8 SRT). Uses one of the day's downloads."""
        return self._signed_in(lambda: self._download(file_id))

    def _download(self, file_id):
        r = self._request("POST", "/download", json={"file_id": int(file_id), "sub_format": "srt"})
        try:
            info = r.json()
        except ValueError:
            info = {}
        if self.user is not None and info.get("remaining") is not None:
            self.user["remaining"] = max(0, info["remaining"])
            self.user["resets_at"] = info.get("reset_time_utc")
        if r.status_code == 406 and (info.get("remaining") or 0) <= 0 and "remaining" in info:
            when = f" There are more in {info['reset_time']}." if info.get("reset_time") else " There are more tomorrow."
            raise SubtitleServiceError("You’ve used today’s downloads at OpenSubtitles." + when, "quota")
        link = self._body(r).get("link")
        if not link or not _theirs(link):
            raise SubtitleServiceError("OpenSubtitles gave no file to download.")
        # The link needs neither the key nor the token, so it gets neither.
        try:
            with requests.get(link, timeout=TIMEOUT_S, stream=True, allow_redirects=False,
                              headers={"User-Agent": self._agent()}) as f:
                if f.status_code != 200:
                    raise SubtitleServiceError(f"The download failed (HTTP {f.status_code}).")
                content = b""
                for chunk in f.iter_content(65536):
                    content += chunk
                    if len(content) > MAX_FILE_BYTES:
                        raise SubtitleServiceError("That file is too large to be subtitles.")
        except requests.RequestException as e:
            raise SubtitleServiceError("OpenSubtitles can’t be reached.") from e
        if b"-->" not in content:
            raise SubtitleServiceError("The downloaded file holds no subtitles.")
        return content

    # ---- HTTP -------------------------------------------------------------

    def _agent(self):
        return f"Luftbro v{__version__}"

    def _request(self, method, path, signed=True, **kw):
        if not self.key:
            raise SubtitleServiceError("This build of Luftbro can’t search for subtitles.")
        headers = {"Api-Key": self.key, "User-Agent": self._agent(), "Accept": "*/*"}
        if signed and self.token:
            headers["Authorization"] = f"Bearer {self.token}"
        base = os.environ.get("LUFTBRO_OPENSUBTITLES_URL") or self.base or API_URL
        url = base + path
        try:
            for _ in range(3):
                r = requests.request(method, url, headers=headers, timeout=TIMEOUT_S,
                                     allow_redirects=False, **kw)
                target = r.headers.get("Location")
                if method != "GET" or r.status_code not in (301, 302, 307, 308) or not target:
                    break
                # Followed by hand: the key and the token go to OpenSubtitles only.
                url = requests.compat.urljoin(url, target)
                kw.pop("params", None)
                if not _theirs(url):
                    raise SubtitleServiceError("OpenSubtitles gave an unexpected answer.")
        except requests.RequestException as e:
            raise SubtitleServiceError("OpenSubtitles can’t be reached.") from e
        # An expired token (24 h) comes as any of these, by its message.
        if signed and self.token and (r.status_code == 401 or (
                r.status_code in (406, 500) and "invalid token" in r.text[:500].lower())):
            self._forget()
            raise SubtitleServiceError("Sign in to OpenSubtitles again.", "sign_in")
        if r.status_code == 403:
            raise SubtitleServiceError("OpenSubtitles doesn’t accept this version of Luftbro.")
        if r.status_code == 429:
            raise SubtitleServiceError("Too many requests to OpenSubtitles. Try again in a moment.")
        if r.status_code >= 500:
            raise SubtitleServiceError("OpenSubtitles has a problem right now. Try again later.")
        return r

    @staticmethod
    def _body(r):
        try:
            body = r.json()
        except ValueError:
            body = None
        if r.status_code != 200 or not isinstance(body, dict):
            raise SubtitleServiceError(f"OpenSubtitles gave an unexpected answer (HTTP {r.status_code}).")
        return body
