# SPDX-License-Identifier: GPL-3.0-or-later
"""duodeck_art_scrape against a local server standing in for SteamGridDB, ScreenScraper and the Steam store."""
import http.server
import json
import os
import socket
import stat
import sys
import tempfile
import threading
import time
import urllib.parse
import zlib

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "rootfs/overlay/usr/lib/duodeck/python"))
import duodeck_art_scrape as S  # noqa: E402

failures = []


def check(got, want, what):
    if got != want:
        failures.append("%s: got %r, want %r" % (what, got, want))


def png(w, h, shade=90):
    def chunk(tag, data):
        return len(data).to_bytes(4, "big") + tag + data + zlib.crc32(tag + data).to_bytes(4, "big")
    rows = b"".join(b"\0" + bytes([shade, 40, 160]) * w for _ in range(h))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", w.to_bytes(4, "big") + h.to_bytes(4, "big") + b"\x08\x02\0\0\0") + \
        chunk(b"IDAT", zlib.compress(rows, 1)) + chunk(b"IEND", b"")


def bomb():
    def chunk(tag, data):
        return len(data).to_bytes(4, "big") + tag + data + zlib.crc32(tag + data).to_bytes(4, "big")
    w, h = 5000, 5000
    rows = zlib.compress(b"\0" * (h * (1 + 3 * w)), 9)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", w.to_bytes(4, "big") + h.to_bytes(4, "big") + b"\x08\x02\0\0\0") + \
        chunk(b"IDAT", rows) + chunk(b"IEND", b"")


class Fake(http.server.BaseHTTPRequestHandler):
    log = []
    media = []
    mode = "ok"

    def log_message(self, *args):
        pass

    def reply(self, code, body, kind="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        query = dict(urllib.parse.parse_qsl(url.query))
        Fake.log.append((url.path, query, self.headers.get("Authorization")))
        host = "http://127.0.0.1:%d" % self.server.server_port
        path = url.path
        if Fake.mode == "denied":
            return self.reply(401, {"error": "no"})
        if path.startswith("/sgdb/search/autocomplete/"):
            name = urllib.parse.unquote(path.rsplit("/", 1)[1])
            if name.lower() == "animal well":
                return self.reply(200, {"data": [{"id": 7, "name": "Animal Well"}, {"id": 8, "name": "Animal Well 2"}]})
            return self.reply(200, {"data": [{"id": 9, "name": "Something Else"}]})
        if path.startswith("/sgdb/"):
            kind = path.split("/")[2]
            if "/game/9" in path:
                return self.reply(404, {"data": []})
            sizes = {"grids": [(600, 900), (920, 430)], "heroes": [(1920, 620)], "logos": [(800, 300)],
                     "icons": [(256, 256)]}[kind]
            want = query.get("dimensions", "")
            items = []
            for w, h in sizes:
                if want and "%dx%d" % (w, h) not in want:
                    continue
                items.append({"id": w, "score": 1, "width": w, "height": h, "url": "%s/img/%d/%d" % (host, w, h)})
            if kind == "logos":
                items.insert(0, {"id": 1, "score": 99, "width": 100, "height": 400, "url": host + "/img/100/400"})
                items.insert(0, {"id": 2, "score": 100, "width": 800, "height": 300, "url": "http://evil.example/x"})
            return self.reply(200, {"data": items})
        if path.startswith("/img/"):
            w, h = (int(v) for v in path.split("/")[2:4])
            return self.reply(200, png(w, h), "image/png")
        if path == "/steam/search":
            term = query.get("term", "").lower()
            if term == "animal well":
                return self.reply(200, {"items": [{"type": "app", "name": "ANIMAL WELL", "id": 813230},
                                                  {"type": "app", "name": "ANIMAL WELL Soundtrack", "id": 5}]})
            if term == "twin":
                return self.reply(200, {"items": [{"type": "app", "name": "Twin", "id": 21},
                                                  {"type": "app", "name": "TWIN", "id": 22}]})
            if term == "bundle":
                return self.reply(200, {"items": [{"type": "sub", "name": "Bundle", "id": 40}]})
            if term == "soundtrack":
                return self.reply(200, {"items": [{"type": "app", "name": "Soundtrack", "id": 30}]})
            if term == "forced":
                return self.reply(200, {"items": []})
            return self.reply(200, {"items": []})
        if path == "/steam/details":
            app = query.get("appids", "")
            kind = {"813230": "game", "30": "music"}.get(app, "game")
            return self.reply(200, {app: {"success": True, "data": {"type": kind}}})
        if path.startswith("/status/"):
            return self.reply(int(path.rsplit("/", 1)[1]), b"x")
        if path == "/redirect":
            self.send_response(302)
            self.send_header("Location", "http://localhost:%d/status/200" % self.server.server_port)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if path == "/slow":
            self.send_response(200)
            self.send_header("Content-Length", "100000")
            self.end_headers()
            try:
                for _ in range(100):
                    self.wfile.write(b"x" * 1000)
                    self.wfile.flush()
                    time.sleep(0.05)
            except OSError:
                pass
            return
        if path == "/bomb":
            return self.reply(200, bomb(), "image/png")
        if path == "/drop":
            self.send_response(200)
            self.send_header("Content-Length", "100")
            self.end_headers()
            self.wfile.write(b"x")
            self.wfile.flush()
            self.connection.close()
            return
        if path.startswith("/steam/apps/813230/"):
            file = path.rsplit("/", 1)[1]
            sizes = {"library_600x900.jpg": (600, 900), "header.jpg": (460, 215), "library_hero.jpg": (1920, 620),
                     "logo.png": (640, 360)}
            if file not in sizes:
                return self.reply(404, b"")
            return self.reply(200, png(*sizes[file]), "image/png")
        if path == "/ss/jeuInfos.php":
            if query.get("ssid") != "me" or query.get("devid") != "dev" or query.get("systemeid") != "15":
                return self.reply(403, b"login")
            medias = [{"type": "box-2D", "parent": "jeu", "region": "jp", "url": host + "/ss/media?m=box&r=jp"},
                      {"type": "box-2D", "parent": "jeu", "region": "us", "url": host + "/ss/media?m=box&r=us"},
                      {"type": "ss", "parent": "jeu", "region": "us", "url": host + "/ss/media?m=ss"},
                      {"type": "wheel", "parent": "jeu", "region": "us", "url": "http://evil.example/wheel"}]
            return self.reply(200, {"response": {"jeu": {"noms": [{"region": "us", "text": "Test Game"}],
                                                          "medias": medias}}})
        if path == "/ss/media":
            Fake.media.append(dict(query))
            sizes = {"box": (600, 900), "ss": (1920, 1080)}
            return self.reply(200, png(*sizes[query["m"]]), "image/png")
        self.reply(404, b"")


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fake)
threading.Thread(target=server.serve_forever, daemon=True).start()
base = "http://127.0.0.1:%d" % server.server_port
tmp = tempfile.mkdtemp()
S.CACHE = os.path.join(tmp, "cache")
S.CONF = os.path.join(tmp, "config", "artwork.conf")
S.DEVELOPER = os.path.join(tmp, "screenscraper-developer")
S.SGDB_API, S.SGDB_HOSTS = base + "/sgdb", ()
S.SS_API, S.SS_HOSTS = base + "/ss", ()
S.STEAM_SEARCH, S.STEAM_ASSETS = base + "/steam/search", base + "/steam/apps/%d/%s"
S.STEAM_DETAILS = base + "/steam/details"
S.INTERVAL = {k: 0 for k in S.INTERVAL}


def requests():
    n = len(Fake.log)
    Fake.log.clear()
    return n


# settings
check(S.read_config(), {}, "no settings file reads as empty")
S.ensure_config()
check(stat.S_IMODE(os.stat(S.CONF).st_mode), 0o600, "settings file is private")
check(S.read_config()["steamstore"], "on", "template turns the Steam store on")
S.set_value("SteamGridDBKey", "abc123")
S.set_value("screenscraperuser", "me")
S.set_value("ScreenScraperPass", ' "se cret" ')
conf = S.read_config()
check((conf["steamgriddbkey"], conf["screenscraperuser"], conf["screenscraperpass"]), ("abc123", "me", ' "se cret" '),
      "values are written and read back byte for byte")
S.set_value("ScreenScraperPass", "secret")
check(S.read_config()["screenscraperpass"], "secret", "a value is replaced")
check([n for n in os.listdir(os.path.dirname(S.CONF)) if n.endswith(".tmp")], [], "no temporary file is left behind")
check(open(S.CONF).read().count("SteamGridDBKey"), 1, "a setting stays one line")
check(stat.S_IMODE(os.stat(S.CONF).st_mode), 0o600, "settings file stays private after a write")
S.set_value("SteamAppId.Some Game", "123")
check(S.read_config()["steamappid.some game"], "123", "a store app id can be set for a title")

# DuoDeck's own ScreenScraper developer ID
check(S.status()["screenscraper_in_build"], False, "a build without the developer ID says so")
with open(S.DEVELOPER, "w") as f:
    f.write("ScreenScraperDevId=builtin\nScreenScraperDevPass=builtinpass\nSteamGridDBKey=not-taken\n")
conf = S.read_config()
check((conf["screenscraperdevid"], conf["screenscraperdevpass"], conf["steamgriddbkey"]), ("builtin", "builtinpass", "abc123"),
      "the built-in developer ID fills in, and nothing else is taken from that file")
check(S.status()["screenscraper_in_build"], True, "status sees the built-in developer ID")
check("screenscraperdevid" in S.read_config(S.CONF), False, "reading one file does not merge the built-in ID")
S.set_value("ScreenScraperDevId", "own")
check(S.read_config()["screenscraperdevid"], "own", "the user's own developer ID wins")
S.set_value("ScreenScraperDevId", "")
check(S.read_config()["screenscraperdevid"], "builtin", "an empty value falls back to the built-in ID")
os.unlink(S.DEVELOPER)
for bad in (("nothing", "x"), ("SteamAppId.", "1"), ("SteamGridDBKey", "a\nb")):
    try:
        S.set_value(*bad)
        failures.append("set_value accepted %r" % (bad,))
    except ValueError:
        pass

# names
check(S.match("The Swapper", ["Swapper, The"]), "Swapper, The", "'The' moves")
check(S.match("Terraria", ["Terraria 2", "Terrarium"]), None, "a different number is another game")
check(S.match("Animal Well (USA)", ["ANIMAL WELL"]), "ANIMAL WELL", "tags and case are ignored")
check(S.match("Street Fighter II", ["Street Fighter III"]), None, "II is not III")
check(S.match("Final Fantasy VII", ["Final Fantasy VIII"]), None, "VII is not VIII")
check(S.match("Final Fantasy VII", ["Final Fantasy VII"]), "Final Fantasy VII", "an equal title matches")
check(S.match("Some Game", ["Some Game (Director's Cut)"]), None, "an edition tag makes another game")
check(S.match("Some Game (Europe) (En,Fr)", ["Some Game [Rev 1]"]), "Some Game [Rev 1]", "region, language and revision tags do not")
check(S.match("Some Game", ["Some Game Deluxe"]), None, "no fuzzy step")
check(S.unique("Twin", [("Twin", 1), ("TWIN", 2)]), None, "two ids under one name match nothing")
check(S.unique("Twin", [("Twin", 1), ("twin", 1)]), 1, "one id under two spellings is one game")
check(S.unique("Twin", [("Other", 1)]), None, "no name, no id")

# SteamGridDB
conf = {"steamgriddbkey": "abc123"}
sc = S.Scraper(conf)
entry = {"title": "Animal Well", "system": "switch", "file": "ANIMAL WELL.nsp"}
got = sc.for_entry(entry)
check(sorted(got), ["capsule", "hero", "icon", "logo", "wide"], "SteamGridDB gives all five types")
check({v[1] for v in got.values()}, {"steamgriddb"}, "and they come from it")
check(Fake.log[0][2], "Bearer abc123", "the key is sent as a bearer token")
check(any(r[0] == "/sgdb/grids/game/7" and r[1].get("dimensions", "").startswith("600x900") for r in Fake.log), True,
      "portrait grids are asked for in Steam's size")
check(any("evil.example" in str(r) for r in Fake.log), False, "no request goes to a host the service did not name")
logo = open(got["logo"][0], "rb").read()
check(logo[16:24], (800).to_bytes(4, "big") + (300).to_bytes(4, "big"), "a logo of the wrong shape is passed over")
Fake.log.clear()
check(S.Scraper(conf).for_entry(entry).keys(), got.keys(), "second run finds the same pictures")
check(requests(), 0, "and asks nobody")
check(S.key(got).count(":"), 5, "the key names every picture")

missing = {"title": "No Such Game", "system": "switch", "file": "x.nsp"}
check(S.Scraper(conf).for_entry(missing), {}, "an unknown game has no pictures")
requests()
check(S.Scraper(conf).for_entry(missing), {}, "still none")
check(requests(), 0, "an unknown game is not asked about again within the week")

# Steam store without credentials: ports and games with no emulated system only
none = S.Scraper({"steamstore": "on"})
check([s.name for s in none.active()], ["steam"], "without credentials only the Steam store is on")
fresh = {"title": "Animal Well", "system": "ports", "file": None}
got = none.for_entry(fresh)
check(sorted(got), ["capsule", "hero", "logo", "wide"], "the store has four types")
check({v[1] for v in got.values()}, {"steam"}, "from the store")
requests()
for system in ("snes", "nds", "switch"):
    check(S.Scraper({"steamstore": "on"}).for_entry({"title": "Animal Well", "system": system}), {},
          "a %s game is not looked up in the store" % system)
check(requests(), 0, "and nothing is asked")
check(sorted(S.Scraper({"steamstore": "on"}).for_entry({"title": "Animal Well", "system": None})), ["capsule", "hero", "logo", "wide"],
      "an entry with no system is looked up")
check(S.Scraper({"steamstore": "off"}).active(), [], "the store can be turned off")
check(S.Scraper({"steamstore": "on"}).for_entry({"title": "Twin", "system": "ports"}), {}, "two apps of one name are no match")
check(S.Scraper({"steamstore": "on"}).for_entry({"title": "Bundle", "system": "ports"}), {}, "a bundle is not an app")
check(S.Scraper({"steamstore": "on"}).for_entry({"title": "Soundtrack", "system": "ports"}), {},
      "an app the store does not list as a game is passed over")
forced = {"steamstore": "on", "steamappid.forced": "813230"}
got = S.Scraper(forced).for_entry({"title": "Forced", "system": "ports"})
check(sorted(got), ["capsule", "hero", "logo", "wide"], "SteamAppId forces a match")
check(S.Scraper(forced).for_entry({"title": "Forced", "system": "nds"}) != {}, True, "also for a ROM system, the user chose it")

# order: SteamGridDB wins a type, the store fills what it lacks
S.clear_cache()
Fake.mode = "ok"
sc = S.Scraper(dict(conf, steamstore="on"))
both = sc.for_entry({"title": "Animal Well", "system": "ports", "file": None})
check(sorted({v[1] for v in both.values()}), ["steamgriddb"], "a source that has everything keeps the others quiet")

# ScreenScraper
S.clear_cache()
ss = {"screenscraperuser": "me", "screenscraperpass": "secret", "screenscraperdevid": "dev",
      "screenscraperdevpass": "devpass", "steamstore": "off"}
check([s.name for s in S.Scraper(dict(ss, screenscraperdevid="")).active()], [], "ScreenScraper needs a developer ID")
Fake.log.clear()
Fake.media.clear()
got = S.Scraper(ss).for_entry({"title": "Test Game", "system": "nds", "file": "Test Game (USA).nds"})
check(sorted(got), ["capsule", "hero"], "ScreenScraper's box art and screenshot fill capsule and hero")
check(any(r[1].get("m") == "box" and r[1].get("r") == "us" for r in Fake.log), True, "the US box wins over Japan's")
check(any("evil.example" in str(r) for r in Fake.log), False, "ScreenScraper credentials stay with ScreenScraper")
check([m for m in Fake.media if {"sspassword", "ssid", "devpassword", "devid"} & set(m)], [],
      "no credential goes with a picture download")
check(S.Scraper(ss).for_entry({"title": "Other Name", "system": "nds", "file": "o.nds"}), {},
      "a different game name from ScreenScraper is not taken")

# refused and offline
S.clear_cache()
Fake.mode = "denied"
sc = S.Scraper(conf)
check(sc.for_entry({"title": "Animal Well", "system": "switch"}), {}, "a rejected key finds nothing")
requests()
sc.for_entry({"title": "Animal Well 2", "system": "switch"})
check(requests(), 0, "and the rest of the run does not try again")
check(S.read_state()["steamgriddb"]["state"], "rejected", "the state says so")
check(S.status()["last"]["steamgriddb"], "rejected", "status reports it")
Fake.mode = "ok"

S.SGDB_API = base + "/sgdb"
S.Scraper(conf).for_entry(entry)
s2 = socket.socket()
s2.bind(("127.0.0.1", 0))
dead = "http://127.0.0.1:%d" % s2.getsockname()[1]
s2.close()
S.SGDB_API = dead + "/sgdb"
sc = S.Scraper(conf)
check(sc.for_entry({"title": "Offline Game", "system": "switch"}), {}, "offline finds nothing")
check(os.path.exists(S.entry_dir("steamgriddb", {"title": "Offline Game", "system": "switch"}) + ".missing"), False,
      "and remembers nothing about the game")
check(sc.sources[0].down, False, "one failure does not stop the source")
sc.for_entry({"title": "Offline Game 2", "system": "switch"})
sc.for_entry({"title": "Offline Game 3", "system": "switch"})
check(sc.sources[0].down, True, "the third in a row does")
check(S.read_state()["steamgriddb"]["state"], "offline", "the state says offline")
check(S.Scraper(conf, offline=True).for_entry(entry).keys() >= {"capsule"}, True, "cached pictures are used offline")

# HTTP errors
src = S.SteamGridDB({"steamgriddbkey": "k"})
src.base = base
def outcome(url, api=True):
    try:
        src.get(base + url, api=api)
        return "ok"
    except S.NotFound:
        return "notfound"
    except S.Refused as e:
        return "refused:" + e.state
    except S.Offline:
        return "offline"
check(outcome("/status/200"), "ok", "200")
check([outcome("/status/%d" % c) for c in (400, 404, 410, 418, 451)], ["notfound"] * 5, "4xx is a missing picture")
check(outcome("/status/401"), "refused:rejected", "401 on an API call")
check(outcome("/status/403"), "refused:rejected", "403 on an API call")
check(outcome("/status/403", api=False), "notfound", "403 on a download is a missing picture")
check(outcome("/status/429"), "refused:quota", "429 is the quota")
check((outcome("/status/500"), src.fails), ("offline", 1), "a 500 is a failure")
check(outcome("/status/404"), "notfound", "a missing page")
check(src.fails, 0, "that ends the run of failures")
check(outcome("/drop"), "offline", "a connection cut short is a failure, not a crash")
check(outcome("/redirect"), "notfound", "a redirect to another host is not followed")
src.fails = 0
S.TOTAL_TIMEOUT = 0.5
t = time.time()
check(outcome("/slow"), "offline", "a download that crawls is given up on")
check(time.time() - t < 3, True, "within the total time")
S.TOTAL_TIMEOUT = 30

# a picture too large to decode is not decoded
try:
    import PIL  # noqa: F401
    check(S.usable("capsule", bomb()), False, "a 25 megapixel picture is refused")
    check(S.usable("capsule", png(600, 900)), True, "a normal one is not")
except ImportError:
    pass

# a partial result is asked for again after the quiet period, a complete one never
S.SGDB_API = base + "/sgdb"
S.clear_cache()
sc = S.Scraper({"steamgriddbkey": "abc123", "steamstore": "off"})
part = {"title": "Partial", "system": "switch"}
folder = S.entry_dir("steamgriddb", part)
os.makedirs(folder)
open(os.path.join(folder, "capsule.img"), "wb").write(png(600, 900))
json.dump({"types": ["capsule"], "fetched": int(time.time()) - 15 * 86400}, open(os.path.join(folder, "meta.json"), "w"))
requests()
sc.for_entry(part)
check(requests() > 0, True, "a partial result older than 14 days is asked about again")
os.utime(folder)
json.dump({"types": ["capsule"], "fetched": int(time.time()) - 86400}, open(os.path.join(folder, "meta.json"), "w"))
S.Scraper({"steamgriddbkey": "abc123", "steamstore": "off"}).for_entry(part)
check(requests(), 0, "a recent partial one is not")
json.dump({"types": list(S.TYPES), "fetched": 1}, open(os.path.join(folder, "meta.json"), "w"))
for t_ in S.TYPES:
    open(os.path.join(folder, t_ + ".img"), "wb").write(png(10, 10))
S.Scraper({"steamgriddbkey": "abc123", "steamstore": "off"}).for_entry(part)
check(requests(), 0, "a complete one never is")
json.dump({"types": ["capsule"], "fetched": 1}, open(os.path.join(folder, "meta.json"), "w"))
dead_conf = {"steamgriddbkey": "abc123", "steamstore": "off"}
S.SGDB_API = dead + "/sgdb"
check(sorted(S.Scraper(dead_conf).for_entry(part)), ["capsule"], "offline keeps what the cache has")
S.SGDB_API = base + "/sgdb"

# a game is counted once however many sources know it
S.clear_cache()
for source in ("steamgriddb", "steam"):
    d = S.entry_dir(source, {"title": "Same Game", "system": "ports"})
    os.makedirs(d)
    open(os.path.join(d, "meta.json"), "w").write("{}")
check(S.status()["games"], 1, "status counts a game once")

# status never carries a value
S.set_value("ScreenScraperDevPass", "D3vP4ss")
text = json.dumps(S.status())
check([v for v in ("abc123", "secret", "D3vP4ss") if v in text], [], "status holds no credentials")

# the cache can be cleared
check(S.clear_cache() > 0, True, "clear_cache removes downloads")
check(S.status()["games"], 0, "and the game count falls to zero")

# pictures sized for Steam, when Pillow is there
try:
    from PIL import Image
    import io
    sys.path.insert(0, os.path.join(here, "..", "rootfs/overlay/usr/lib/duodeck/python"))
    S.SGDB_API = base + "/sgdb"
    S.Scraper(conf).for_entry(entry)
    found = S.Scraper(conf).for_entry(entry)
    out = S.images(found)
    import duodeck_emulator_art as A
    size = lambda b: Image.open(io.BytesIO(b)).size
    check([size(out[k]) for k in (A.CAPSULE, A.WIDE, A.HERO)], [(600, 900), (920, 430), (1920, 620)],
          "Steam's three picture sizes")
    check(size(out["icon"]), (256, 256), "the icon is 256 square")
    only = S.images({"capsule": found["capsule"]})
    check(sorted(map(str, only)), ["0", "icon"], "an icon is made from the grid when no source has one")
except ImportError:
    print("skip  picture sizes: no Pillow here")

if failures:
    print("\n".join(failures))
    sys.exit(1)
print("artwork scraper: ok")
