# SPDX-License-Identifier: GPL-3.0-or-later
"""Steam artwork for non-Steam shortcuts, scraped from SteamGridDB, ScreenScraper and the Steam store. docs/emulators.md, "Artwork from the web"."""
import hashlib
import http.client
import json
import os
import re
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

import duodeck_emulator_covers as C

CONFIG_HOME = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
CONF = os.path.join(CONFIG_HOME, "duodeck", "artwork.conf")
# ScreenScraper gives each program a developer ID; DuoDeck's is put here at build time (tools/build-rootfs.sh)
DEVELOPER = os.environ.get("DUODECK_ARTWORK_DEVELOPER", "/usr/share/duodeck/artwork/screenscraper-developer")
DEVELOPER_KEYS = ("screenscraperdevid", "screenscraperdevpass")
CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "duodeck", "artwork")
SGDB_API = "https://www.steamgriddb.com/api/v2"
SGDB_HOSTS = ("steamgriddb.com",)
SS_API = "https://api.screenscraper.fr/api2"
SS_HOSTS = ("screenscraper.fr",)
STEAM_SEARCH = "https://store.steampowered.com/api/storesearch/"
STEAM_DETAILS = "https://store.steampowered.com/api/appdetails"
STEAM_HOSTS = ("steampowered.com", "steamstatic.com")
STEAM_ASSETS = "https://cdn.cloudflare.steamstatic.com/steam/apps/%d/%s"
USER_AGENT = "duodeck-artwork/1"
SOFTNAME = "duodeck"
TIMEOUT = 10
MISS_TTL = 14 * 86400
MAX_BYTES = 16 << 20
TOTAL_TIMEOUT = 30
MAX_PIXELS = 16_000_000
FAILS_BEFORE_DOWN = 3
# seconds between requests per service; a free ScreenScraper account allows one at a time
INTERVAL = {"steamgriddb": 0.5, "screenscraper": 1.2, "steam": 0.4}
TYPES = ("capsule", "wide", "hero", "logo", "icon")
SS_SYSTEMS = {"nes": 3, "snes": 4, "gb": 9, "gbc": 10, "gba": 12, "nds": 15, "n3ds": 17, "gc": 13, "wii": 16,
              "psp": 61, "psx": 57, "megadrive": 1, "mastersystem": 2, "gamegear": 21, "segacd": 20, "switch": 225}

KEYS = {"steamgriddbkey": "SteamGridDBKey", "screenscraperuser": "ScreenScraperUser",
        "screenscraperpass": "ScreenScraperPass", "screenscraperdevid": "ScreenScraperDevId",
        "screenscraperdevpass": "ScreenScraperDevPass", "steamstore": "SteamStore"}
TEMPLATE = """# DuoDeck artwork settings: one Key=value per line, nothing else. Only this user can read the file.
# SteamGridDB: your API key (steamgriddb.com, Preferences, API).
SteamGridDBKey=
# ScreenScraper: your own login (screenscraper.fr).
ScreenScraperUser=
ScreenScraperPass=
# Steam's own artwork for games that are also on Steam: on or off.
SteamStore=on
# A Steam store app to use for one title, when the search cannot find it or it is a game for an emulator:
# SteamAppId.Title=app id
"""


class Offline(Exception):
    """The service could not be reached; nothing is remembered about the game."""


class Refused(Exception):
    """The service turned the request down for good this run: wrong credentials or the daily quota."""

    def __init__(self, state):
        super().__init__(state)
        self.state = state


class NotFound(Exception):
    pass


def read_config(path=None):
    """{lower-case key: value} from the settings file; values are kept byte for byte. Without a path, DuoDeck's
    ScreenScraper developer ID fills in where the user's file has none."""
    out = read_file(path or CONF)
    if path is None:
        for key, value in read_file(DEVELOPER).items():
            if key in DEVELOPER_KEYS and not out.get(key):
                out[key] = value
    return out


def read_file(path):
    out = {}
    try:
        with open(path, encoding="utf-8", errors="surrogateescape", newline="") as f:
            for raw in f:
                line = raw.rstrip("\r\n")
                if not line.strip() or line.lstrip().startswith("#") or "=" not in line:
                    continue
                key, _, value = line.partition("=")
                out[key.strip().lower()] = value
    except OSError:
        pass
    return out


def write_private(path, text):
    folder = os.path.dirname(path)
    os.makedirs(folder, mode=0o700, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=folder, prefix=".artwork-", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8", errors="surrogateescape", newline="") as f:
            f.write(text)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def set_value(key, value, path=None):
    """Writes one setting, keeping the file's other lines and comments; the file stays readable only by its owner."""
    name = KEYS.get(key.lower())
    if not name and key.lower().startswith("steamappid.") and key[11:].strip():
        name = key
    if not name:
        raise ValueError("unknown setting %s" % key)
    if re.search(r"[\r\n\0]", value):
        raise ValueError("a setting is one line")
    path = path or CONF
    try:
        with open(path, encoding="utf-8", errors="surrogateescape", newline="") as f:
            lines = f.read().split("\n")
        if lines and lines[-1] == "":
            lines.pop()
    except OSError:
        lines = TEMPLATE.splitlines()
    for i, line in enumerate(lines):
        if line.partition("=")[0].strip().lower() == name.lower() and not line.lstrip().startswith("#"):
            lines[i] = "%s=%s" % (name, value)
            break
    else:
        lines.append("%s=%s" % (name, value))
    write_private(path, "\n".join(lines) + "\n")


def ensure_config(path=None):
    path = path or CONF
    if not os.path.exists(path):
        write_private(path, TEMPLATE)
    return path


HARMLESS = re.compile(r"^(usa|europe|japan|world|korea|china|asia|australia|brazil|canada|france|germany|italy|spain|"
                      r"sweden|russia|uk|en|fr|de|es|it|ja|nl|pt|ru|sv|zh|ko|rev ?[a-z0-9.]+|v ?\d[\d.]*|beta|proto|unl)$")


def identity(title):
    """The title as a comparison key: case, punctuation, a leading "The" and region or revision tags do not count;
    any other tag (an edition, a disc) does."""
    base = C.norm(title)
    if not base:
        return None
    tags = re.findall(r"[\(\[]([^\)\]]*)[\)\]]", title)
    kept = [re.sub(r"[^a-z0-9]+", "", t.lower()) for t in tags
            if not all(HARMLESS.match(p.strip().lower()) for p in t.split(","))]
    return base, tuple(sorted(kept))


def match(title, names):
    """The first of the names that is the same title, or None."""
    want = identity(title)
    if want is None:
        return None
    for name in names:
        if identity(name) == want:
            return name
    return None


def unique(title, pairs):
    """The id of the one game called like the title among (name, id) pairs; None when none or several distinct ones."""
    want = identity(title)
    ids = {i for name, i in pairs if want is not None and identity(name) == want}
    return ids.pop() if len(ids) == 1 else None


def slug(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")[:40] or "game"


def entry_dir(source, entry, salt=""):
    key = "%s|%s|%s" % (entry.get("system") or "", C.norm(entry["title"]), salt)
    return os.path.join(CACHE, source, "%s-%s" % (slug(entry["title"]), hashlib.sha1(key.encode()).hexdigest()[:8]))


def host_ok(url, base, suffixes):
    parts = urllib.parse.urlsplit(url)
    host, ours = parts.hostname or "", urllib.parse.urlsplit(base).hostname
    return parts.scheme == urllib.parse.urlsplit(base).scheme and (
        host == ours or any(host == s or host.endswith("." + s) for s in suffixes))


class SameHost(urllib.request.HTTPRedirectHandler):
    def __init__(self, allowed):
        self.allowed = allowed

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if not self.allowed(newurl):
            return None
        return super().redirect_request(req, fp, code, msg, headers, newurl)


class Source:
    name = ""
    api, suffixes = "", ""
    loose = False

    def __init__(self, conf):
        self.conf = conf
        self.base = globals().get(self.api, "")
        self.hosts = globals().get(self.suffixes, ())
        self.last = 0.0
        self.down = False
        self.fails = 0
        self.opener = urllib.request.build_opener(SameHost(lambda url: host_ok(url, self.base, self.hosts)))

    def enabled(self):
        return True

    def salt(self, entry):
        return ""

    def fail(self):
        self.fails += 1
        raise Offline()

    def read(self, response):
        start, data = time.time(), bytearray()
        declared = response.headers.get("Content-Length")
        while True:
            chunk = response.read1(64 << 10)
            if not chunk:
                if declared and declared.isdigit() and len(data) < int(declared):
                    raise http.client.IncompleteRead(bytes(data))
                return bytes(data)
            data += chunk
            if len(data) > MAX_BYTES:
                raise NotFound()
            if time.time() - start > TOTAL_TIMEOUT:
                raise TimeoutError()

    def get(self, url, headers=None, api=True):
        """The bytes at the url. 401 and 403 turn the source away only on API calls; five-hundreds and timeouts count
        towards FAILS_BEFORE_DOWN in a row."""
        wait = self.last + INTERVAL[self.name] - time.time()
        if wait > 0:
            time.sleep(wait)
        self.last = time.time()
        req = urllib.request.Request(url, headers=dict({"User-Agent": USER_AGENT}, **(headers or {})))
        try:
            with self.opener.open(req, timeout=TIMEOUT) as r:
                data = self.read(r)
        except urllib.error.HTTPError as e:
            if e.code in (429, 430, 431):
                raise Refused("quota")
            if e.code in (401, 403) and api:
                raise Refused("rejected")
            if e.code >= 500:
                self.fail()
            self.fails = 0
            raise NotFound()
        except (urllib.error.URLError, http.client.HTTPException, OSError, ValueError):
            self.fail()
        self.fails = 0
        return data

    def json(self, url, headers=None):
        try:
            return json.loads(self.get(url, headers).decode("utf-8", "replace"))
        except ValueError:
            raise NotFound()

    def download(self, url):
        if not host_ok(url, self.base, self.hosts):
            raise NotFound()
        return self.get(url, api=False)


class SteamGridDB(Source):
    name, api, suffixes = "steamgriddb", "SGDB_API", "SGDB_HOSTS"
    # preferred sizes first; other sizes of the same shape are accepted
    KINDS = (("capsule", "grids", "600x900,342x482,660x930"), ("wide", "grids", "920x430,460x215"),
             ("hero", "heroes", "1920x620,3840x1240,1600x650"), ("logo", "logos", ""), ("icon", "icons", ""))

    def enabled(self):
        return bool(self.conf.get("steamgriddbkey"))

    def fetch(self, entry):
        auth = {"Authorization": "Bearer " + self.conf["steamgriddbkey"]}
        found = self.json("%s/search/autocomplete/%s" % (self.base, urllib.parse.quote(entry["title"], safe="")), auth)
        game = unique(entry["title"], [(g["name"], g["id"]) for g in found.get("data") or []
                                       if g.get("name") and g.get("id")])
        if not game:
            return {}
        out = {}
        for kind, what, dims in self.KINDS:
            query = {"nsfw": "false", "humor": "false", "epilepsy": "false"}
            if dims:
                query["dimensions"] = dims
            if kind in ("logo", "icon"):
                query["mimes"] = "image/png"
            else:
                query["types"] = "static"
            try:
                items = self.json("%s/%s/game/%d?%s" % (self.base, what, game, urllib.parse.urlencode(query)),
                                  auth).get("data") or []
            except NotFound:
                continue
            exact = dims.split(",")[0] if dims else None
            ranked = sorted((i for i in items if fits(kind, i.get("width"), i.get("height")) and i.get("url")),
                            key=lambda i: ("%sx%s" % (i["width"], i["height"]) != exact, -(i.get("score") or 0)))
            for item in ranked[:2]:
                try:
                    data = self.download(item["url"])
                except NotFound:
                    continue
                if usable(kind, data):
                    out[kind] = data
                    break
        return out


class ScreenScraper(Source):
    name, api, suffixes = "screenscraper", "SS_API", "SS_HOSTS"
    loose = True
    REGIONS = ("us", "wor", "eu", "ss", "jp")
    MEDIA = {"capsule": ("box-2D",), "wide": ("marquee", "screenmarquee", "sstitle"), "hero": ("fanart", "ss"),
             "logo": ("wheel-hd", "wheel"), "icon": ()}

    def enabled(self):
        c = self.conf
        return all(c.get(k) for k in ("screenscraperuser", "screenscraperpass") + DEVELOPER_KEYS)

    def auth(self):
        c = self.conf
        return {"devid": c["screenscraperdevid"], "devpassword": c["screenscraperdevpass"], "softname": SOFTNAME,
                "ssid": c["screenscraperuser"], "sspassword": c["screenscraperpass"]}

    def fetch(self, entry):
        system = SS_SYSTEMS.get(entry.get("system"))
        if not system or not entry.get("file"):
            return {}
        query = dict(self.auth(), output="json", systemeid=system, romtype="rom", romnom=entry["file"])
        game = (self.json("%s/jeuInfos.php?%s" % (self.base, urllib.parse.urlencode(query))).get("response") or {}) \
            .get("jeu") or {}
        names = [n.get("text") for n in game.get("noms") or [] if n.get("text")]
        if not match(entry["title"], names):
            return {}
        medias = [m for m in game.get("medias") or [] if m.get("parent", "jeu") == "jeu" and m.get("url")]
        out = {}
        for kind, types in self.MEDIA.items():
            for t in types:
                pick = sorted((m for m in medias if m.get("type") == t),
                              key=lambda m: self.REGIONS.index(m["region"]) if m.get("region") in self.REGIONS
                              else len(self.REGIONS))
                if not pick:
                    continue
                url = pick[0]["url"]
                if not host_ok(url, self.base, self.hosts):
                    continue
                try:
                    data = self.download(url)
                except NotFound:
                    continue
                if usable(kind, data, self.loose):
                    out[kind] = data
                    break
        return out


class SteamStore(Source):
    name, api, suffixes = "steam", "STEAM_SEARCH", "STEAM_HOSTS"
    FILES = {"capsule": "library_600x900.jpg", "wide": "header.jpg", "hero": "library_hero.jpg", "logo": "logo.png"}

    def enabled(self):
        return self.conf.get("steamstore", "on").lower() not in ("off", "no", "0", "false")

    def alias(self, title):
        """The Steam app id the user gave this title in the settings (SteamAppId.<title>=<id>)."""
        want = identity(title)
        for k, v in self.conf.items():
            if k.startswith("steamappid.") and v.strip().isdigit() and identity(k[len("steamappid."):]) == want:
                return int(v)
        return None

    def salt(self, entry):
        return str(self.alias(entry["title"]) or "")

    def fetch(self, entry):
        app = self.alias(entry["title"])
        if app is None:
            # retro titles collide with modern Steam games
            if entry.get("system") not in (None, "", "ports"):
                return {}
            found = self.json("%s?%s" % (self.base, urllib.parse.urlencode({"term": entry["title"], "l": "english",
                                                                              "cc": "us"})))
            app = unique(entry["title"], [(i["name"], i["id"]) for i in found.get("items") or []
                                          if i.get("type") == "app" and i.get("name") and i.get("id")])
            if not app:
                return {}
            details = self.json("%s?%s" % (STEAM_DETAILS, urllib.parse.urlencode({"appids": app, "filters": "basic"})))
            if ((details.get(str(app)) or {}).get("data") or {}).get("type") != "game":
                return {}
        out = {}
        for kind, file in self.FILES.items():
            try:
                data = self.get(STEAM_ASSETS % (app, file), api=False)
            except NotFound:
                continue
            if usable(kind, data, True):
                out[kind] = data
        return out


SOURCES = (SteamGridDB, ScreenScraper, SteamStore)


# (narrowest, widest, least width) per slot; LOOSE is for box art and screenshots, which images() fits to the slot
RATIO = {"capsule": (0.61, 0.72, 300), "wide": (1.97, 2.31, 460), "hero": (2.4, 3.4, 1200), "logo": (1.0, 12.0, 200),
         "icon": (0.9, 1.1, 64)}
LOOSE = {"capsule": (0.45, 1.1, 240), "wide": (1.2, 3.4, 320), "hero": (1.2, 3.4, 480), "logo": (1.0, 12.0, 200),
         "icon": (0.9, 1.1, 64)}


def fits(kind, w, h, loose=False):
    try:
        w, h = int(w), int(h)
    except (TypeError, ValueError):
        return False
    lo, hi, least = (LOOSE if loose else RATIO)[kind]
    return h > 0 and lo <= w / h <= hi and w >= least


def pil():
    import warnings
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = MAX_PIXELS
    warnings.simplefilter("ignore", Image.DecompressionBombWarning)
    return Image


def usable(kind, data, loose=False):
    """Whether the bytes are a picture of the right shape for the slot; without Pillow only the format is checked."""
    if data[:8] != b"\x89PNG\r\n\x1a\n" and data[:3] != b"\xff\xd8\xff" and data[:4] != b"RIFF":
        return False
    try:
        import io
        img = pil().open(io.BytesIO(data))
        if img.width * img.height > MAX_PIXELS:
            return False
        img.load()
    except ImportError:
        return True
    except Exception:  # noqa: BLE001
        return False
    return fits(kind, *img.size, loose=loose)


def state_path():
    return os.path.join(CACHE, "state.json")


def remember(source, state):
    try:
        with open(state_path()) as f:
            data = json.load(f)
    except (OSError, ValueError):
        data = {}
    if data.get(source, {}).get("state") == state:
        return
    data[source] = {"state": state, "at": int(time.time())}
    os.makedirs(CACHE, exist_ok=True)
    with open(state_path() + ".tmp", "w") as f:
        json.dump(data, f)
    os.replace(state_path() + ".tmp", state_path())


def read_state():
    try:
        with open(state_path()) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


class Scraper:
    """Remembers sources that are unreachable or refused this run, so one failure costs one request."""

    def __init__(self, conf=None, offline=False):
        self.conf = read_config() if conf is None else conf
        self.offline = offline
        self.sources = [s(self.conf) for s in SOURCES]

    def active(self):
        return [s for s in self.sources if s.enabled()]

    def lookup(self, source, entry):
        """{type: path} from the cache or, once (a partial result again after MISS_TTL), from the service."""
        folder = entry_dir(source.name, entry, source.salt(entry))
        try:
            with open(os.path.join(folder, "meta.json")) as f:
                meta = json.load(f)
            types = [t for t in meta["types"] if os.path.exists(os.path.join(folder, t + ".img"))]
        except (OSError, ValueError, KeyError):
            meta, types = None, []
        have = {t: os.path.join(folder, t + ".img") for t in types}
        miss = folder + ".missing"
        if meta is not None:
            if len(types) >= len(TYPES) or time.time() - meta.get("fetched", 0) < MISS_TTL:
                return have
        else:
            try:
                if time.time() - os.path.getmtime(miss) < MISS_TTL:
                    return {}
            except OSError:
                pass
        if self.offline or source.down:
            return have
        try:
            got = source.fetch(entry)
        except Offline:
            if source.fails >= FAILS_BEFORE_DOWN:
                source.down = True
                remember(source.name, "offline")
            return have
        except Refused as e:
            source.down = True
            remember(source.name, e.state)
            return have
        except NotFound:
            got = {}
        remember(source.name, "ok")
        if not got and meta is None:
            os.makedirs(os.path.dirname(miss), exist_ok=True)
            open(miss, "w").close()
            return {}
        os.makedirs(folder, exist_ok=True)
        for kind, data in got.items():
            with open(os.path.join(folder, kind + ".img"), "wb") as f:
                f.write(data)
        have.update({t: os.path.join(folder, t + ".img") for t in got})
        with open(os.path.join(folder, "meta.json"), "w") as f:
            json.dump({"title": entry["title"], "system": entry.get("system"), "fetched": int(time.time()),
                       "types": sorted(have)}, f)
        return have

    def for_entry(self, entry):
        """{type: (path, source)} for the types the sources have, the first source in order winning each."""
        out = {}
        for source in self.active():
            for kind, path in self.lookup(source, entry).items():
                out.setdefault(kind, (path, source.name))
            if all(t in out for t in TYPES):
                break
        return out


def key(found):
    """A short text that changes when the scraped pictures of a game do."""
    return ",".join("%s=%s:%d" % (k, found[k][1], os.path.getsize(found[k][0])) for k in sorted(found)
                    if os.path.exists(found[k][0]))


def images(found):
    """{Steam artwork type: png bytes} from scraped pictures: sized to Steam's slots, the icon from the grid when no
    source had one. Keys are the numbers of duodeck_emulator_art (CAPSULE, HERO, LOGO, WIDE) and "icon"."""
    import duodeck_emulator_art as A
    Image = pil()
    sizes = {"capsule": (A.CAPSULE, (600, 900)), "wide": (A.WIDE, (920, 430)), "hero": (A.HERO, (1920, 620))}
    out = {}
    opened = {}
    for kind, (path, _) in found.items():
        try:
            img = Image.open(path)
            if img.width * img.height > MAX_PIXELS:
                continue
            img.load()
            opened[kind] = img.convert("RGBA")
        except Exception:  # noqa: BLE001
            continue
    for kind, (slot, (w, h)) in sizes.items():
        img = opened.get(kind)
        if img is None:
            continue
        if abs(img.width / img.height * h / w - 1) <= 0.08:
            out[slot] = A.to_png(A.fill(img.convert("RGB"), w, h))
        elif kind == "hero":
            out[slot] = A.to_png(A.fill(img.convert("RGB"), w, h))
        else:
            out[slot] = A.to_png(A.framed(img, w, h, 28 if kind == "capsule" else 24))
    if "logo" in opened:
        logo = opened["logo"]
        box = logo.getbbox()
        logo = logo.crop(box) if box else logo
        if logo.width > 1280:
            logo = logo.resize((1280, round(logo.height * 1280 / logo.width)), Image.LANCZOS)
        out[A.LOGO] = A.to_png(logo)
    mark = opened.get("icon") or opened.get("capsule")
    if mark is not None:
        sq = Image.new("RGBA", (256, 256), (0, 0, 0, 0))
        mark = A.fit(mark, 256)
        sq.alpha_composite(mark, ((256 - mark.width) // 2, (256 - mark.height) // 2))
        out["icon"] = A.to_png(sq)
    return out


def status():
    """What the settings page shows: which sources work, and how many games have scraped artwork. Never the values."""
    conf = read_config()
    sources = {s.name: s.enabled() for s in (c(conf) for c in SOURCES)}
    last = read_state()
    games = set()
    for source in sources:
        try:
            games.update(d for d in os.listdir(os.path.join(CACHE, source)) if not d.endswith(".missing"))
        except OSError:
            pass
    return {"sources": sources, "last": {k: v.get("state") for k, v in last.items()}, "games": len(games),
            "has": {k: bool(conf.get(k)) for k in KEYS},
            "screenscraper_in_build": all(conf.get(k) for k in DEVELOPER_KEYS)}


def clear_cache(misses_only=False):
    """Forgets the downloads (or only the games no source knew), so the next run asks again."""
    removed = 0
    for root, dirs, files in os.walk(CACHE, topdown=False):
        for name in files:
            if name.endswith(".missing") or (not misses_only and name != "state.json"):
                os.unlink(os.path.join(root, name))
                removed += 1
        if root != CACHE:
            try:
                os.rmdir(root)
            except OSError:
                pass
    return removed
