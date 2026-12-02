# SPDX-License-Identifier: GPL-3.0-or-later
"""duodeck-ports-sync --art with scraped pictures in the cache: they replace the generated ones, per type, and the
fingerprint follows them."""
import importlib.machinery
import importlib.util
import io
import json
import os
import sys
import tempfile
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


M.art_main()
check(corner("%dp.png" % appid), (1, 1, 1), "no scraped pictures: the generated ones are written")
state = json.loads(M.STATE.read_text())
check(state[str(appid)], "fp", "the fingerprint is the generated one")

folder = S.entry_dir("steamgriddb", entry["scrape"])
os.makedirs(folder)
for kind, size in (("capsule", (600, 900)), ("hero", (1920, 620))):
    open(os.path.join(folder, kind + ".img"), "wb").write(pic(*size, (200, 0, 0)))
json.dump({"types": ["capsule", "hero"]}, open(os.path.join(folder, "meta.json"), "w"))
M.art_main()
check(corner("%dp.png" % appid), (200, 0, 0), "a scraped grid replaces the generated one")
check(corner("%d_hero.png" % appid), (200, 0, 0), "and a scraped hero")
check(corner("%d.png" % appid), (1, 1, 1), "a type no source had stays generated")
check(corner("%d_logo.png" % appid), (1, 1, 1), "also the logo")
state = json.loads(M.STATE.read_text())
check(state[str(appid)].startswith("fp:capsule=steamgriddb:"), True, "the fingerprint names what was scraped")
before = (cfg / "grid" / ("%dp.png" % appid)).stat().st_mtime_ns
M.art_main()
check((cfg / "grid" / ("%dp.png" % appid)).stat().st_mtime_ns, before, "nothing is redone when nothing changed")

if failures:
    print("\n".join(failures))
    sys.exit(1)
print("artwork sync: ok")
