# SPDX-License-Identifier: GPL-3.0-or-later
"""Steam artwork for non-Steam shortcuts from the web: SteamGridDB (the user's API key), ScreenScraper (the user's
login and a developer ID), then the public Steam store for titles that are also on Steam. Each source gives the
grid (portrait capsule), wide capsule, hero, logo and icon it has; what no source has stays with the covers and cards
duodeck_emulator_covers and duodeck_emulator_art make. Settings are plain text in ~/.config/duodeck/artwork.conf,
downloads are kept in ~/.cache/duodeck/artwork and never fetched twice. docs/emulators.md, "Artwork from the web"."""
import difflib
import hashlib
import json
import os
import re
import time
import urllib.error
import urllib.parse
import urllib.request

import duodeck_emulator_covers as C

CONFIG_HOME = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
CONF = os.path.join(CONFIG_HOME, "duodeck", "artwork.conf")
CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "duodeck", "artwork")
SGDB_API = "https://www.steamgriddb.com/api/v2"
SGDB_HOSTS = ("steamgriddb.com",)
SS_API = "https://api.screenscraper.fr/api2"
SS_HOSTS = ("screenscraper.fr",)
STEAM_SEARCH = "https://store.steampowered.com/api/storesearch/"
STEAM_ASSETS = "https://cdn.cloudflare.steamstatic.com/steam/apps/%d/%s"
USER_AGENT = "duodeck-artwork/1"
SOFTNAME = "duodeck"
TIMEOUT = 10
MISS_TTL = 14 * 86400
MAX_BYTES = 16 << 20
# seconds between two requests to one service: SteamGridDB and the store publish no limit, ScreenScraper allows one
# request at a time to a free account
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
# ScreenScraper: your own login (screenscraper.fr). Its API also wants a developer ID for the software; DuoDeck has
# none of its own, so ScreenScraper stays off until you ask them for one and enter it here.
ScreenScraperUser=
ScreenScraperPass=
ScreenScraperDevId=
ScreenScraperDevPass=
# Steam's own artwork for games that are also on Steam: on or off.
SteamStore=on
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


# ---------------------------------------------------------------- settings

def read_config(path=None):
    """{lower-case key: value} from the settings file; {} when there is none."""
    out = {}
    try:
        with open(path or CONF, encoding="utf-8", errors="replace") as f:
            for line in f:
                line = line.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                key, _, value = line.partition("=")
                value = value.strip()
                if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
                    value = value[1:-1]
                out[key.strip().lower()] = value
    except OSError:
        pass
    return out


def write_private(path, text):
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    tmp = path + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(text)
    os.replace(tmp, path)


def set_value(key, value, path=None):
    """Writes one setting, keeping the file's other lines and comments; the file stays readable only by its owner."""
    name = KEYS.get(key.lower())
    if not name:
        raise ValueError("unknown setting %s" % key)
    if re.search(r"[\r\n\0]", value):
        raise ValueError("a setting is one line")
    path = path or CONF
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            lines = f.read().splitlines()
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


# ---------------------------------------------------------------- what a game is called

def match(title, names):
    """The candidate that is the same game: equal once case, punctuation, tags and a leading "The" are ignored, or
    very close with the same numbers (so "Name 2" never stands in for "Name")."""
    want = C.norm(title)
    if not want:
        return None
    best, score = None, 0
    for name in names:
        got = C.norm(name)
        if got == want:
            return name
        if re.findall(r"\d+", got) != re.findall(r"\d+", want):
            continue
        ratio = difflib.SequenceMatcher(None, want, got).ratio()
        if ratio > score:
            best, score = name, ratio
    return best if score >= 0.9 else None


def slug(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")[:40] or "game"


def entry_dir(source, entry):
    key = "%s|%s" % (entry.get("system") or "", C.norm(entry["title"]))
    return os.path.join(CACHE, source, "%s-%s" % (slug(entry["title"]), hashlib.sha1(key.encode()).hexdigest()[:8]))


# ---------------------------------------------------------------- sources

def host_ok(url, base, suffixes):
    parts = urllib.parse.urlsplit(url)
    host, ours = parts.hostname or "", urllib.parse.urlsplit(base).hostname
    return parts.scheme == urllib.parse.urlsplit(base).scheme and (
        host == ours or any(host == s or host.endswith("." + s) for s in suffixes))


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

    def enabled(self):
        return True

    def get(self, url, headers=None):
        wait = self.last + INTERVAL[self.name] - time.time()
        if wait > 0:
            time.sleep(wait)
        self.last = time.time()
        req = urllib.request.Request(url, headers=dict({"User-Agent": USER_AGENT}, **(headers or {})))
        try:
            with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
                data = r.read(MAX_BYTES + 1)
        except urllib.error.HTTPError as e:
            if e.code == 404:
                raise NotFound()
            if e.code in (401, 403):
                raise Refused("rejected")
            if e.code in (429, 430, 431):
                raise Refused("quota")
            raise Offline()
        except (urllib.error.URLError, OSError, ValueError):
            raise Offline()
        if len(data) > MAX_BYTES:
            raise NotFound()
        return data

    def json(self, url, headers=None):
        try:
            return json.loads(self.get(url, headers).decode("utf-8", "replace"))
        except ValueError:
            raise NotFound()

    def download(self, url):
        if not host_ok(url, self.base, self.hosts):
            raise NotFound()
        return self.get(url)


class SteamGridDB(Source):
    name, api, suffixes = "steamgriddb", "SGDB_API", "SGDB_HOSTS"
    # asked for in these sizes, taken in any size of about the same shape (Steam's own are listed first)
    KINDS = (("capsule", "grids", "600x900,342x482,660x930"), ("wide", "grids", "920x430,460x215"),
             ("hero", "heroes", "1920x620,3840x1240,1600x650"), ("logo", "logos", ""), ("icon", "icons", ""))

    def enabled(self):
        return bool(self.conf.get("steamgriddbkey"))

    def fetch(self, entry):
        auth = {"Authorization": "Bearer " + self.conf["steamgriddbkey"]}
        found = self.json("%s/search/autocomplete/%s" % (self.base, urllib.parse.quote(entry["title"], safe="")), auth)
        games = {g["name"]: g["id"] for g in found.get("data") or [] if g.get("name") and g.get("id")}
        name = match(entry["title"], games)
        if not name:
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
                items = self.json("%s/%s/game/%d?%s" % (self.base, what, games[name], urllib.parse.urlencode(query)),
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
        return all(c.get(k) for k in ("screenscraperuser", "screenscraperpass", "screenscraperdevid",
                                      "screenscraperdevpass"))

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
                parts = urllib.parse.urlsplit(url)
                qs = dict(urllib.parse.parse_qsl(parts.query), **self.auth())
                try:
                    data = self.download(urllib.parse.urlunsplit(parts._replace(query=urllib.parse.urlencode(qs))))
                except NotFound:
                    continue
                if usable(kind, data, self.loose):
                    out[kind] = data
                    break
        return out


class SteamStore(Source):
    name, api, suffixes = "steam", "STEAM_SEARCH", ""
    FILES = {"capsule": "library_600x900.jpg", "wide": "header.jpg", "hero": "library_hero.jpg", "logo": "logo.png"}

    def enabled(self):
        return self.conf.get("steamstore", "on").lower() not in ("off", "no", "0", "false")

    def fetch(self, entry):
        # a game with a libretro database has its covers there, and a retro game's name is often a modern one's too
        if entry.get("libretro"):
            return {}
        found = self.json("%s?%s" % (self.base, urllib.parse.urlencode({"term": entry["title"], "l": "english",
                                                                          "cc": "us"})))
        apps = {i["name"]: i["id"] for i in found.get("items") or [] if i.get("type") == "app" and i.get("name")}
        name = match(entry["title"], apps)
        if not name:
            return {}
        out = {}
        for kind, file in self.FILES.items():
            try:
                data = self.get(STEAM_ASSETS % (apps[name], file))
            except NotFound:
                continue
            if usable(kind, data, True):
                out[kind] = data
        return out


SOURCES = (SteamGridDB, ScreenScraper, SteamStore)


# ---------------------------------------------------------------- images

# (narrowest, widest, least width) of a picture for a slot. SteamGridDB's are chosen from many and must be shaped for
# the slot; box art and screenshots from the other sources are laid out to fit (images), so their shape is free.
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


def usable(kind, data, loose=False):
    """Whether the bytes are a picture of the right shape for the slot; without Pillow only the format is checked."""
    if data[:8] != b"\x89PNG\r\n\x1a\n" and data[:3] != b"\xff\xd8\xff" and data[:4] != b"RIFF":
        return False
    try:
        from PIL import Image
        import io
        img = Image.open(io.BytesIO(data))
        img.load()
    except ImportError:
        return True
    except Exception:  # noqa: BLE001
        return False
    return fits(kind, *img.size, loose=loose)


# ---------------------------------------------------------------- looking a game up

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
    """One run's view of the sources: it remembers which ones are unreachable or turned it away, so a missing
    network or an exhausted quota costs one request, not one per game."""

    def __init__(self, conf=None, offline=False):
        self.conf = read_config() if conf is None else conf
        self.offline = offline
        self.sources = [s(self.conf) for s in SOURCES]

    def active(self):
        return [s for s in self.sources if s.enabled()]

    def lookup(self, source, entry):
        """{type: path} from the cache or, once, from the service."""
        folder = entry_dir(source.name, entry)
        try:
            with open(os.path.join(folder, "meta.json")) as f:
                meta = json.load(f)
            return {t: os.path.join(folder, t + ".img") for t in meta["types"]
                    if os.path.exists(os.path.join(folder, t + ".img"))}
        except (OSError, ValueError, KeyError):
            pass
        miss = folder + ".missing"
        try:
            if time.time() - os.path.getmtime(miss) < MISS_TTL:
                return {}
        except OSError:
            pass
        if self.offline or source.down:
            return {}
        try:
            got = source.fetch(entry)
        except Offline:
            source.down = True
            remember(source.name, "offline")
            return {}
        except Refused as e:
            source.down = True
            remember(source.name, e.state)
            return {}
        except NotFound:
            got = {}
        remember(source.name, "ok")
        if not got:
            os.makedirs(os.path.dirname(miss), exist_ok=True)
            open(miss, "w").close()
            return {}
        os.makedirs(folder, exist_ok=True)
        for kind, data in got.items():
            with open(os.path.join(folder, kind + ".img"), "wb") as f:
                f.write(data)
        with open(os.path.join(folder, "meta.json"), "w") as f:
            json.dump({"title": entry["title"], "system": entry.get("system"), "fetched": int(time.time()),
                       "types": sorted(got)}, f)
        return {t: os.path.join(folder, t + ".img") for t in got}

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
    from PIL import Image
    sizes = {"capsule": (A.CAPSULE, (600, 900)), "wide": (A.WIDE, (920, 430)), "hero": (A.HERO, (1920, 620))}
    out = {}
    opened = {}
    for kind, (path, _) in found.items():
        try:
            img = Image.open(path)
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


# ---------------------------------------------------------------- status and cache

def status():
    """What the settings page shows: which sources work, and how many games have scraped artwork. Never the values."""
    conf = read_config()
    sources = {s.name: s.enabled() for s in (c(conf) for c in SOURCES)}
    last = read_state()
    games = 0
    for source in sources:
        try:
            games += sum(1 for d in os.listdir(os.path.join(CACHE, source)) if not d.endswith(".missing"))
        except OSError:
            pass
    return {"sources": sources, "last": {k: v.get("state") for k, v in last.items()}, "games": games,
            "has": {k: bool(conf.get(k)) for k in KEYS}, "needs_developer_id": bool(
                conf.get("screenscraperuser") and conf.get("screenscraperpass") and not (
                    conf.get("screenscraperdevid") and conf.get("screenscraperdevpass")))}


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
