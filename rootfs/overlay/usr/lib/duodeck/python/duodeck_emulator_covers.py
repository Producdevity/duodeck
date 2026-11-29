# SPDX-License-Identifier: GPL-3.0-or-later
"""Game covers from the libretro project: its database names the game (by the ROM's CRC32, a disc's serial, or
else its file name), and libretro-thumbnails has box art, a title screen and a gameplay snap for that name. Both
are fetched from the projects' GitHub repositories and cached in ~/.cache/duodeck/covers; without a network the
cache is used and games without covers keep their generated cards. docs/emulators.md."""
import concurrent.futures
import json
import os
import re
import struct
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile
import zlib

CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "duodeck", "covers")
DATABASE = "https://raw.githubusercontent.com/libretro/libretro-database/master/metadat/%s/%s.dat"
THUMBNAILS = "https://raw.githubusercontent.com/libretro-thumbnails/%s/master/%s/%s.png"
KINDS = ("Named_Boxarts", "Named_Titles", "Named_Snaps")
USER_AGENT = "duodeck-covers/1"
DAT_TTL = 30 * 86400
MISS_TTL = 14 * 86400
CRC_LIMIT = 768 << 20
REGIONS = ["USA", "World", "USA, Europe", "Europe", "Japan, USA", "Japan"]


def http(url, timeout):
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def safe_name(name):
    """libretro-thumbnails' file name for a game: these characters become underscores."""
    return re.sub(r'[&*/:`<>?\\|"]', "_", name)


def norm(title):
    t = re.sub(r"\s*[\(\[][^\)\]]*[\)\]]", "", title).lower().replace("&", " and ")
    t = re.sub(r"^the\s+|,\s*the\b", " ", t)
    return re.sub(r"[^a-z0-9]+", "", t)


# ---------------------------------------------------------------- the database

def dat_path(system):
    return os.path.join(CACHE, "dat", "%s.json" % system)


_dats = {}
_lock = threading.Lock()


def load_dat(system, spec, timeout=20, offline=False):
    """{crc: name, serial: name, norm(title): [names]} for a system, from the cache or freshly parsed; kept in
    memory after the first use."""
    with _lock:
        if system in _dats:
            return _dats[system]
        data = _load_dat(system, spec, timeout, offline)
        if data:
            _dats[system] = data
        return data


def _load_dat(system, spec, timeout, offline):
    path = dat_path(system)
    try:
        with open(path) as f:
            data = json.load(f)
        if offline or time.time() - data["fetched"] < DAT_TTL:
            return data
    except (OSError, ValueError, KeyError):
        data = None
    if offline:
        return None
    try:
        text = http(DATABASE % (spec["db"], urllib.parse.quote(spec["libretro"])), timeout).decode("utf-8", "replace")
    except (urllib.error.URLError, OSError):
        return data
    crc, serial, titles = {}, {}, {}
    for block in re.finditer(r'^game \(\n(.*?)^\)', text, re.M | re.S):
        body = block.group(1)
        m = re.search(r'^\s*name "((?:[^"\\]|\\.)*)"', body, re.M)
        if not m:
            continue
        name = m.group(1)
        for c in re.findall(r'\bcrc ([0-9A-Fa-f]{8})', body):
            crc.setdefault(c.upper(), name)
        for s in re.findall(r'\bserial "([^"]+)"', body):
            serial.setdefault(s.upper().replace("_", "-"), name)
        titles.setdefault(norm(name), [])
        if name not in titles[norm(name)]:
            titles[norm(name)].append(name)
    data = {"fetched": time.time(), "crc": crc, "serial": serial, "titles": titles}
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".tmp", "w") as f:
        json.dump(data, f)
    os.replace(path + ".tmp", path)
    return data


def rank(name, wanted_tags):
    """Lower is better: the regions the file names first, then USA/World/Europe/Japan; no betas or demos."""
    tags = re.findall(r"\(([^)]*)\)", name)
    score = 0 if any(t in wanted_tags for t in tags) else 10
    region = next((i for i, r in enumerate(REGIONS) if r in tags), len(REGIONS))
    bad = any(re.match(r"(Beta|Proto|Demo|Sample|Pirate|Rev |Alt)", t) for t in tags)
    return (score, bad, region, len(tags), name)


# ---------------------------------------------------------------- what identifies a game file

def file_crc(path):
    """CRC32 of the game data: for a zip its single game's stored CRC, for a cue sheet its first track."""
    low = path.lower()
    if low.endswith(".zip"):
        try:
            with zipfile.ZipFile(path) as z:
                infos = [i for i in z.infolist() if not i.is_dir()]
                if len(infos) == 1:
                    return "%08X" % infos[0].CRC
        except (OSError, zipfile.BadZipFile):
            pass
        return None
    if low.endswith(".cue"):
        try:
            with open(path, errors="replace") as f:
                m = re.search(r'FILE\s+"([^"]+)"', f.read())
            path = os.path.join(os.path.dirname(path), m.group(1)) if m else None
        except OSError:
            return None
        if not path:
            return None
    try:
        if os.path.getsize(path) > CRC_LIMIT:
            return None
        crc = 0
        with open(path, "rb") as f:
            for chunk in iter(lambda: f.read(1 << 20), b""):
                crc = zlib.crc32(chunk, crc)
        return "%08X" % crc
    except OSError:
        return None


def headerless_crc(system, path):
    """No-Intro lists NES games without the 16-byte iNES header and SNES games without a 512-byte copier header."""
    if system not in ("nes", "snes") or path.lower().endswith(".zip"):
        return None
    try:
        if os.path.getsize(path) > CRC_LIMIT:
            return None
        with open(path, "rb") as f:
            data = f.read()
    except OSError:
        return None
    if system == "nes" and data[:4] == b"NES\x1a":
        return "%08X" % zlib.crc32(data[16:])
    if system == "snes" and len(data) % 1024 == 512:
        return "%08X" % zlib.crc32(data[512:])
    return None


def file_serial(system, path):
    """The product code in a DS game's header or in a 3DS card image's first partition."""
    try:
        with open(path, "rb") as f:
            head = f.read(0x200)
            if system == "nds" and path.lower().endswith((".nds", ".dsi")):
                code = head[0x0C:0x10].decode("ascii", "replace")
                return [code] if code.isalnum() else []
            if system == "n3ds" and head[0x100:0x104] == b"NCSD":
                f.seek(struct.unpack_from("<I", head, 0x120)[0] * 0x200 + 0x150)
                code = f.read(0x10).split(b"\0")[0].decode("ascii", "replace")
                return [code.upper()] if code.startswith("CTR-") else []
    except (OSError, struct.error):
        pass
    return []


_known = None


def known():
    """{path: [size, mtime_ns, database fetch time, title hint, serial hint, name]}: games already identified, so their CRCs (a full read
    of files up to 768 MB) are not computed again."""
    global _known
    if _known is None:
        try:
            with open(os.path.join(CACHE, "identified.json")) as f:
                _known = json.load(f)
        except (OSError, ValueError):
            _known = {}
    return _known


def identify(system, spec, path, title_hint=None, offline=False, serial_hint=None):
    """The libretro database name for a game file, or None."""
    dat = load_dat(system, spec, offline=offline)
    if not dat:
        return None
    try:
        st = os.stat(path)
    except OSError:
        return None
    key = [st.st_size, st.st_mtime_ns, dat["fetched"], title_hint, serial_hint]
    with _lock:
        hit = known().get(path)
    if hit and hit[:5] == key:
        return hit[5]
    name = _identify(system, dat, path, title_hint, serial_hint)
    with _lock:
        known()[path] = key + [name]
        out = os.path.join(CACHE, "identified.json")
        os.makedirs(CACHE, exist_ok=True)
        with open(out + ".tmp", "w") as f:
            json.dump(_known, f)
        os.replace(out + ".tmp", out)
    return name


def _identify(system, dat, path, title_hint, serial_hint):
    for crc in (file_crc(path), headerless_crc(system, path)):
        if crc and crc in dat["crc"]:
            return dat["crc"][crc]
    for s in file_serial(system, path) + ([serial_hint] if serial_hint else []):
        if s in dat["serial"]:
            return dat["serial"][s]
    base = os.path.splitext(os.path.basename(path))[0]
    tags = set(re.findall(r"\(([^)]*)\)", base))
    for title in [base, title_hint]:
        names = dat["titles"].get(norm(title or "")) if title else None
        if names:
            return sorted(names, key=lambda n: rank(n, tags))[0]
    return None


# ---------------------------------------------------------------- thumbnails

def thumb_path(system, kind, name):
    return os.path.join(CACHE, system, kind, safe_name(name) + ".png")


def fetch_thumb(system, spec, kind, name, timeout):
    """Path of the cached image, None when libretro-thumbnails has none (remembered for two weeks), or
    "offline" when it could not be asked."""
    path = thumb_path(system, kind, name)
    if os.path.exists(path):
        return path
    miss = path[:-4] + ".missing"
    try:
        if time.time() - os.path.getmtime(miss) < MISS_TTL:
            return None
    except OSError:
        pass
    repo = spec["libretro"].replace(" ", "_")
    url = THUMBNAILS % (urllib.parse.quote(repo), kind, urllib.parse.quote(safe_name(name)))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    try:
        data = http(url, timeout)
    except urllib.error.HTTPError as e:
        if e.code == 404:
            open(miss, "w").close()
            return None
        return "offline"
    except (urllib.error.URLError, OSError):
        return "offline"
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        return "offline"
    with open(path + ".tmp", "wb") as f:
        f.write(data)
    os.replace(path + ".tmp", path)
    return path


def covers(system, spec, path, title_hint=None, offline=False, timeout=8, serial_hint=None):
    """{"name", "boxart", "title", "snap"} with cached image paths for one game, or {} when nothing matched."""
    if not spec.get("libretro"):
        return {}
    name = identify(system, spec, path, title_hint, offline, serial_hint)
    if not name:
        return {}
    out = {"name": name}
    for kind, key in zip(KINDS, ("boxart", "title", "snap")):
        if offline:
            p = thumb_path(system, kind, name)
            out[key] = p if os.path.exists(p) else None
        else:
            p = fetch_thumb(system, spec, kind, name, timeout)
            out[key] = p if p and p != "offline" else None
            if p == "offline":
                out["incomplete"] = True
    return out


def fetch_all(games, systems, budget=None, workers=6):
    """Covers for many games at once, at most `budget` seconds; {path: covers}. Games not done in time are
    looked up from the cache only."""
    deadline = time.time() + budget if budget else None
    for system in {g["system"] for g in games}:
        if systems[system].get("libretro"):
            load_dat(system, systems[system])
    out = {}
    pool = concurrent.futures.ThreadPoolExecutor(workers)
    futures = {pool.submit(covers, g["system"], systems[g["system"]], g["path"], g.get("title"),
                           serial_hint=g.get("serial")): g["path"] for g in games}
    try:
        for fut in concurrent.futures.as_completed(futures, timeout=(deadline - time.time()) if deadline else None):
            try:
                out[futures[fut]] = fut.result()
            except Exception:  # noqa: BLE001
                pass
    except concurrent.futures.TimeoutError:
        pass
    pool.shutdown(wait=not deadline, cancel_futures=True)
    for g in games:
        if g["path"] not in out:
            out[g["path"]] = covers(g["system"], systems[g["system"]], g["path"], g.get("title"), offline=True,
                                    serial_hint=g.get("serial"))
    return out
