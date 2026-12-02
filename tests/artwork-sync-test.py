# SPDX-License-Identifier: GPL-3.0-or-later
"""duodeck-ports-sync --art with scraped pictures in the cache: the generated art is written first, the scraped pictures
replace it per type afterwards, and a file somebody else changed is left alone."""
import importlib.machinery
import importlib.util
import io
import json
import os
import sys
import tempfile
import time
import zlib

here = os.path.dirname(os.path.abspath(__file__))
try:
    from PIL import Image
except ImportError:
    print("skip  artwork-sync: no Pillow here")
    sys.exit(0)
sys.path.insert(0, os.path.join(here, "..", "rootfs/overlay/usr/lib/duodeck/python"))
import duodeck_art_scrape as S  # noqa: E402

path = os.path.join(here, "..", "rootfs/overlay/usr/local/bin/duodeck-ports-sync")
loader = importlib.machinery.SourceFileLoader("ports_sync", path)
spec = importlib.util.spec_from_loader("ports_sync", loader)
M = importlib.util.module_from_spec(spec)
loader.exec_module(M)

failures = []


def check(got, want, what):
    if got != want:
        failures.append("%s: got %r, want %r" % (what, got, want))


def pic(w, h, color):
    out = io.BytesIO()
    Image.new("RGB", (w, h), color).save(out, "PNG")
    return out.getvalue()


tmp = tempfile.mkdtemp()
M.STEAM = M.Path(tmp) / "Steam"
M.DATA = M.Path(tmp) / "data"
M.STATE = M.DATA / "ports-sync.json"
M.WEB_STATE = M.DATA / "ports-sync-web.json"
M.FILES_STATE = M.DATA / "ports-sync-files.json"
S.CACHE = os.path.join(tmp, "cache")
S.CONF = os.path.join(tmp, "artwork.conf")
cfg = M.STEAM / "userdata/1000/config"
cfg.mkdir(parents=True)
(M.STEAM / "config").mkdir()
(M.STEAM / "config/loginusers.vdf").write_text('"users"\n{\n"76561197960266728"\n{\n"timestamp" "1"\n}\n}\n')
appid = 0x80001234
root = [[0, b"shortcuts", [[0, b"0", M.new_shortcut(appid, "Some Game", M.PORT_EXE, "/roms", '"/roms/some.sh"')]]]]
(cfg / "shortcuts.vdf").write_bytes(M.vdf_dump(root))

generated = {M.CAPSULE: pic(600, 900, (1, 1, 1)), M.WIDE: pic(920, 430, (1, 1, 1)), M.HERO: pic(1920, 620, (1, 1, 1)),
             M.LOGO: pic(400, 100, (1, 1, 1)), "icon": pic(256, 256, (1, 1, 1))}
entry = {"name": "Some Game", "exe": M.PORT_EXE, "args": '"/roms/some.sh"', "start": "/roms", "collection": "PortMaster",
         "fingerprint": "fp", "needs_art": True, "make_art": lambda: dict(generated),
         "scrape": {"title": "Some Game", "system": "ports"}}
M.find_ports = lambda: [entry]
M.find_emulation = lambda **kw: []

conf = {"steamgriddbkey": "k"}
M.scraper = lambda: (S, S.Scraper(conf, offline=True))


def corner(file):
    return Image.open(cfg / "grid" / file).convert("RGB").getpixel((5, 5))


def grid(name):
    return cfg / "grid" / name


M.art_main()
check(corner("%dp.png" % appid), (1, 1, 1), "no scraped pictures: the generated ones are written")
check(json.loads(M.STATE.read_text())[str(appid)], "fp", "the fingerprint is the generated one")

folder = S.entry_dir("steamgriddb", entry["scrape"])


def scraped(shade):
    os.makedirs(folder, exist_ok=True)
    for kind, size in (("capsule", (600, 900)), ("hero", (1920, 620))):
        open(os.path.join(folder, kind + ".img"), "wb").write(pic(size[0] + shade % 7, size[1], (shade, 0, 0)))
    json.dump({"types": ["capsule", "hero"], "fetched": int(time.time())}, open(os.path.join(folder, "meta.json"), "w"))


scraped(200)
M.art_main()
check(corner("%dp.png" % appid), (200, 0, 0), "a scraped grid replaces the generated one")
check(corner("%d_hero.png" % appid), (200, 0, 0), "and a scraped hero")
check(corner("%d.png" % appid), (1, 1, 1), "a type no source had stays generated")
check(corner("%d_logo.png" % appid), (1, 1, 1), "also the logo")
check(json.loads(M.STATE.read_text())[str(appid)], "fp", "the fingerprint stays the generated one")
check(str(appid) in json.loads(M.WEB_STATE.read_text()), True, "what was scraped is recorded apart")
before = grid("%dp.png" % appid).stat().st_mtime_ns
M.art_main()
check(grid("%dp.png" % appid).stat().st_mtime_ns, before, "nothing is redone when nothing changed")

# a picture set in Steam under the same name survives, the rest is still updated
mine = pic(600, 900, (0, 200, 0))
grid("%dp.png" % appid).write_bytes(mine)
scraped(150)
M.art_main()
check(grid("%dp.png" % appid).read_bytes(), mine, "a hand-set capsule is kept")
check(corner("%d_hero.png" % appid), (150, 0, 0), "a hero nobody touched is updated")
entry["fingerprint"] = "fp2"
M.art_main()
check(grid("%dp.png" % appid).read_bytes(), mine, "also when the generated art changes")
check(corner("%d_hero.png" % appid), (150, 0, 0), "and the scraped hero comes back over the generated one")
entry["make_art"] = lambda: {**generated, M.CAPSULE: pic(600, 900, (9, 9, 9))}
entry["fingerprint"] = "fp3"
M.art_main()
check(grid("%dp.png" % appid).read_bytes(), mine, "a changed generated capsule does not replace it either")

# no cache and no network: the scraped art stays and the generated art is not put over it
import shutil
shutil.rmtree(S.CACHE)
before = grid("%d_hero.png" % appid).read_bytes()
M.art_main()
check(grid("%d_hero.png" % appid).read_bytes(), before, "scraped art stays without a cache")
entry["fingerprint"] = "fp4"
M.art_main()
check(corner("%d_hero.png" % appid), (1, 1, 1), "a new generated image replaces it, as it did before scraping")
check(json.loads(M.STATE.read_text())[str(appid)], "fp4", "and the fingerprint follows")

# an error in the scraper keeps the generated art
class Broken:
    def for_entry(self, entry):
        raise RuntimeError("boom")


M.scraper = lambda: (S, Broken())
entry["fingerprint"] = "fp5"
entry["make_art"] = lambda: dict(generated)
M.art_main()
check(corner("%d_hero.png" % appid), (1, 1, 1), "a scraper that fails leaves the generated art")
check(json.loads(M.STATE.read_text())[str(appid)], "fp5", "and the fingerprint is written")
M.scraper = lambda: (_ for _ in ()).throw(RuntimeError("no module"))
entry["fingerprint"] = "fp6"
M.art_main()
check(json.loads(M.STATE.read_text())[str(appid)], "fp6", "so does a scraper that cannot be created")
M.scraper = lambda: (S, S.Scraper(conf, offline=True))

# art that was there before this job knew the shortcut is not ours
for f in (M.STATE, M.WEB_STATE, M.FILES_STATE):
    f.unlink()
grid("%dp.png" % appid).write_bytes(mine)
entry["fingerprint"] = "fp7"
M.art_main()
check(grid("%dp.png" % appid).read_bytes(), mine, "a file with no record is left alone")
check(corner("%d_logo.png" % appid), (1, 1, 1), "the others are written")

if failures:
    print("\n".join(failures))
    sys.exit(1)
print("artwork sync: ok")
