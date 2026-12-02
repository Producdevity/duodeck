# SPDX-License-Identifier: GPL-3.0-or-later
# Settings reset and HTTPS-only downloads adapted from Armada decky/armada-emulation/py_modules/armada_emulation/setup.py
# and decky/shared/armada-apps/py_modules/armada_apps/installers.py (armada-os/armada, GPL-2.0-or-later).
"""Emulators for DuoDeck: which builds are installed, where they come from, how they start and where the games are.

Used by duodeck-emulators (install, update, roll back), duodeck-emu (starts an emulator or a game) and
duodeck-ports-sync (Steam shortcuts). Everything a user installs lives in ~/.local/share/duodeck/emulators of the
steam user; builds that come with DuoDeck are the system packages or /usr/lib/duodeck/emulators. docs/emulators.md."""
import contextlib
import datetime
import errno
import fcntl
import hashlib
import json
import os
import re
import shutil
import signal
import struct
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.error
import urllib.request
import zipfile

SCHEMA = 1
CATALOG = os.environ.get("DUODECK_EMULATORS_CATALOG", "/usr/share/duodeck/emulators/catalog.json")
TEMPLATES = os.environ.get("DUODECK_EMULATORS_TEMPLATES", "/usr/share/duodeck/emulators/templates")
HOME = os.environ.get("HOME") or "/home/steam"
ROOT = os.environ.get("DUODECK_EMULATORS_DIR", os.path.join(HOME, ".local/share/duodeck/emulators"))
SYSTEM_ROOT = os.environ.get("DUODECK_EMULATORS_SYSTEM_DIR", "/usr/lib/duodeck/emulators")
EMULATION = os.environ.get("DUODECK_EMULATION_DIR", os.path.join(HOME, "Emulation"))
ROMS = os.path.join(EMULATION, "roms")
BIOS = os.path.join(EMULATION, "bios")
PACMAN_DB = "/var/lib/pacman/local"
LIBRETRO = "/usr/lib/libretro"
SECOND_DISPLAY = os.environ.get("DUODECK_SECOND_DISPLAY_SO", "/usr/lib/duodeck/duodeck-sdl-second-display.so")
DRASTIC_SCREENS = os.environ.get("DUODECK_DRASTIC_SO", "/usr/lib/duodeck/duodeck-drastic.so")
DRASTIC_HOME = os.path.join(HOME, ".config/drastic")
EDEN_DATA = os.path.join(HOME, ".local/share/eden")
SWITCH_BIOS = os.path.join(BIOS, "switch")
GPU_CLOCK = os.environ.get("DUODECK_GPU_CLOCK_DIR", "/run/duodeck-gpu-clock")
SYSTEM_LIB = os.environ.get("DUODECK_SYSTEM_LIB", "/usr/lib")
HOST_VULKAN = os.path.join(ROOT, "host-vulkan")
RESERVE = 512 << 20
GITHUB_TTL = 6 * 3600
USER_AGENT = "duodeck-emulators/1"
# A freshly unpacked 300 MB build is read from storage on its first start
SMOKE_TIMEOUT = 90
BUILD_ROOT = os.path.join(ROOT, "build")
BUILD_TOOLS = {"cmake": "cmake", "ninja": "ninja", "gcc": "gcc", "g++": "gcc", "git": "git", "pkg-config": "pkgconf",
               "make": "make"}


class Failure(Exception):
    def __init__(self, code, message, **extra):
        super().__init__(message)
        self.code, self.message, self.extra = code, message, extra


def read_json(path, default=None):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = "%s.tmp-%d" % (path, os.getpid())
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=1, sort_keys=True)
        f.write("\n")
    os.replace(tmp, path)


def remove_tree(path):
    if os.path.islink(path) or os.path.isfile(path):
        os.unlink(path)
    elif os.path.isdir(path):
        shutil.rmtree(path)


def tree_size(path):
    total = 0
    for base, _, files in os.walk(path):
        for name in files:
            try:
                total += os.lstat(os.path.join(base, name)).st_size
            except OSError:
                pass
    return total


def free_bytes(path):
    while not os.path.exists(path):
        path = os.path.dirname(path)
    st = os.statvfs(path)
    return st.f_bavail * st.f_frsize


def version_key(text):
    """Orders 1.9 < 1.10 and Dolphin's 2609 < 2609a < 2609b."""
    return [(1, int(p)) if p.isdigit() else (0, p) for p in re.findall(r"[0-9]+|[a-z]+", (text or "").lower())]


def iso_epoch(text):
    try:
        return int(datetime.datetime.fromisoformat((text or "").replace("Z", "+00:00")).timestamp())
    except ValueError:
        return 0


def rank(upstream, published=None):
    """Orders releases; a nightly has no version number, so it is ordered by the day it was published."""
    if (upstream or "").startswith("nightly-"):
        # A nightly always outranks a stable.
        return [(2, iso_epoch(published))]
    return version_key(upstream)


class Lock:
    """One change at a time across this CLI, the bottom screen and the update timer."""

    def __init__(self, name=".lock", wait=0):
        self.path, self.wait = os.path.join(ROOT, name), wait

    def __enter__(self):
        os.makedirs(ROOT, exist_ok=True)
        self.fd = os.open(self.path, os.O_RDWR | os.O_CREAT, 0o644)
        deadline = time.time() + self.wait
        while True:
            try:
                fcntl.flock(self.fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                return self
            except OSError:
                if time.time() >= deadline:
                    os.close(self.fd)
                    raise Failure("busy", "another emulator install or removal is running")
                time.sleep(0.2)

    def __exit__(self, *exc):
        os.close(self.fd)


# ---------------------------------------------------------------- catalogue and state

_catalog = None


def catalog():
    global _catalog
    if _catalog is None:
        data = read_json(CATALOG)
        if not data or data.get("schema") != SCHEMA:
            raise Failure("no_catalog", "missing or unsupported catalog %s" % CATALOG)
        _catalog = data
    return _catalog


def emulator(emu):
    emus = catalog()["emulators"]
    if emu not in emus:
        raise Failure("bad_emulator", "unknown emulator %r (known: %s)" % (emu, ", ".join(sorted(emus))))
    return emus[emu]


def systems():
    return catalog()["systems"]


def state():
    data = read_json(os.path.join(ROOT, "state.json"), {}) or {}
    data.setdefault("current", {})
    data.setdefault("previous", {})
    return data


def save_state(data):
    write_json(os.path.join(ROOT, "state.json"), data)


def settings():
    data = read_json(os.path.join(ROOT, "settings.json"), {}) or {}
    data.setdefault("auto_update", {})
    data.setdefault("channel", {})
    data.setdefault("system_emulator", {})
    data.setdefault("game_emulator", {})
    return data


# ---------------------------------------------------------------- builds

def pacman_version(package):
    try:
        for name in os.listdir(PACMAN_DB):
            if name.startswith(package + "-"):
                with open(os.path.join(PACMAN_DB, name, "desc"), encoding="utf-8") as f:
                    lines = f.read().split("\n")
                if lines[lines.index("%NAME%") + 1] == package:
                    return lines[lines.index("%VERSION%") + 1]
    except (OSError, ValueError, IndexError):
        pass
    return None


def builtin_build(emu):
    spec = emulator(emu)
    b = spec.get("builtin") or {}
    if b.get("package"):
        version = pacman_version(b["package"])
        if version and os.access(b["exe"], os.X_OK):
            return {"emulator": emu, "version": "builtin", "upstream_version": version.split("-")[0].split(":")[-1],
                    "package_version": version, "builtin": True, "exe": b["exe"], "path": None,
                    "source": "Arch Linux ARM package %s" % b["package"]}
    if b.get("path"):
        info = read_json(os.path.join(b["path"], "build.json"))
        if info:
            path = os.path.join(b["path"], info["version"])
            exe = os.path.join(path, spec.get("exe", "AppRun"))
            if os.access(exe, os.X_OK):
                return dict(info, emulator=emu, version="builtin", upstream_version=info["version"], builtin=True,
                            exe=exe, path=path)
    return None


def store_builds(emu):
    folder = os.path.join(ROOT, emu)
    out = []
    try:
        names = os.listdir(folder)
    except OSError:
        return out
    spec = emulator(emu)
    for name in names:
        if name.startswith("."):
            continue
        info = read_json(os.path.join(folder, name, "build.json"))
        if not info:
            continue
        path = os.path.join(folder, name, "app")
        out.append(dict(info, emulator=emu, builtin=False, path=path, exe=os.path.join(path, spec.get("exe", "AppRun"))))
    out.sort(key=lambda b: rank(b["upstream_version"], b.get("published")), reverse=True)
    return out


def builds(emu):
    out = store_builds(emu)
    b = builtin_build(emu)
    return ([b] if b else []) + out


def find_build(emu, version):
    for b in builds(emu):
        if b["version"] == version:
            return b
    return None


def current_build(emu):
    """The build duodeck-emu starts: the one chosen with install/use/rollback, else the built-in one, else the
    newest installed. None when the emulator is not installed at all."""
    chosen = state()["current"].get(emu)
    if chosen:
        b = find_build(emu, chosen)
        if b:
            return b
    all_ = builds(emu)
    return all_[0] if all_ else None


# ---------------------------------------------------------------- upstream releases

def http_get(url, accept=None, timeout=30):
    """HTTPS only, redirects included (as Armada's installers.download_to)."""
    if not url.startswith("https://"):
        raise Failure("insecure_url", "refusing a non-HTTPS download: %s" % url)
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": accept or "*/*"})
    r = urllib.request.urlopen(req, timeout=timeout)
    if not (r.geturl() or url).startswith("https://"):
        r.close()
        raise Failure("insecure_url", "refusing a redirect to a non-HTTPS address: %s" % r.geturl())
    return r


def github_releases(repo, refresh=False, host=None, body=False):
    """Releases of a GitHub repository, or of a Forgejo one on host; body keeps the release notes."""
    cache = os.path.join(ROOT, "cache", "%s-%s.json" % ("forgejo-" + host if host else "github", repo.replace("/", "_")))
    data = read_json(cache)
    if data and not refresh and time.time() - data.get("fetched", 0) < GITHUB_TTL:
        return data["releases"]
    url = "https://%s/api/v1/repos/%s/releases?limit=20" % (host, repo) if host else \
        "https://api.github.com/repos/%s/releases?per_page=20" % repo
    try:
        with http_get(url, "application/json" if host else "application/vnd.github+json") as r:
            releases = json.load(r)
    except (urllib.error.URLError, OSError, ValueError) as e:
        if data:
            return data["releases"]
        raise Failure("network", "cannot read the releases of %s: %s" % (repo, e))
    keep = []
    for rel in releases:
        if rel.get("draft"):
            continue
        keep.append({"tag": rel["tag_name"], "published": rel.get("published_at"), "prerelease": rel.get("prerelease"),
                     "assets": [{"name": a["name"], "size": a["size"], "url": a["browser_download_url"],
                                 "digest": a.get("digest")} for a in rel.get("assets", [])]})
        if body:
            keep[-1]["body"] = rel.get("body") or ""
    write_json(cache, {"fetched": time.time(), "releases": keep})
    return keep


def github_tags(repo, refresh=False):
    """Release tags and the commit each one names. Projects like Dolphin tag releases without GitHub releases."""
    cache = os.path.join(ROOT, "cache", "tags-%s.json" % repo.replace("/", "_"))
    data = read_json(cache)
    if data and not refresh and time.time() - data.get("fetched", 0) < GITHUB_TTL:
        return data["tags"]
    try:
        with http_get("https://api.github.com/repos/%s/tags?per_page=50" % repo, "application/vnd.github+json") as r:
            tags = [{"tag": t["name"], "commit": t["commit"]["sha"]} for t in json.load(r)]
    except (urllib.error.URLError, OSError, ValueError, KeyError) as e:
        if data:
            return data["tags"]
        raise Failure("network", "cannot read the tags of %s: %s" % (repo, e))
    write_json(cache, {"fetched": time.time(), "tags": tags})
    return tags


def available(emu=None, refresh=False):
    emus = [emu] if emu else list(catalog()["emulators"])
    out = []
    for e in emus:
        spec = emulator(e)
        have = {b["version"] for b in store_builds(e)}
        builtin = builtin_build(e)
        for src in spec.get("sources", []):
            if src["type"] == "git-tag":
                out += tag_entries(e, src, have, builtin, refresh)
                continue
            if src["type"] == "forgejo-nightly":
                out += nightly_entries(e, src, have, builtin, refresh)
                continue
            if src["type"] not in ("github", "forgejo"):
                continue
            pattern = re.compile(src["asset"])
            for rel in github_releases(src["repo"], refresh, src.get("host")):
                if rel["prerelease"]:
                    continue
                for asset in rel["assets"]:
                    m = pattern.match(asset["name"])
                    if not m:
                        continue
                    upstream = m.group(1)
                    if src.get("min") and version_key(upstream) < version_key(src["min"]):
                        break
                    digest = asset.get("digest") or ""
                    sha = src.get("sha256", {}).get(upstream) or (digest[7:] if digest.startswith("sha256:") else None)
                    out.append({"emulator": e, "version": upstream, "upstream_version": upstream, "source": src["id"],
                                "name": "%s %s" % (src["name"], upstream), "url": asset["url"], "size": asset["size"],
                                "sha256": sha, "verified": "sha256" if sha else None, "format": src["format"],
                                "folder": src.get("folder"), "channel": "stable",
                                "published": rel["published"], "tag": rel["tag"], "repo": src["repo"],
                                "installed": upstream in have,
                                "builtin": bool(builtin and builtin["upstream_version"] == upstream),
                                "build": src["format"] == "source"})
                    break
    out.sort(key=lambda x: (x["emulator"], rank(x["upstream_version"], x.get("published"))), reverse=True)
    return out


def nightly_entries(emu, src, have, builtin, refresh):
    """Nightlies of a CI repository whose releases carry no files; the link is in each release's notes. The catalogue's
    tested build installs even when the listing is unreachable."""
    pattern, out, seen = re.compile(src["link"]), [], set()

    def entry(commit, url, published, tag, tested=None):
        version = "nightly-" + commit
        zsync = url.rsplit("/", 1)[0] + "/" + src["zsync"]
        item = {"emulator": emu, "version": version, "upstream_version": version, "source": src["id"],
                "name": "%s %s" % (src["name"], commit), "url": url, "size": 0, "sha256": None, "zsync": zsync,
                "verified": "upstream sha1", "format": src["format"], "folder": src.get("folder"), "channel": "nightly",
                "published": published, "tag": tag, "repo": src["repo"], "installed": version in have,
                "builtin": False, "build": False, "tested": False}
        if tested:
            item.update(sha256=tested["sha256"], size=tested.get("size", 0), verified="pinned sha256", tested=True)
        return item
    pin = src.get("tested")
    if pin:
        out.append(entry(pin["version"], pin["url"], pin["published"], pin.get("tag"), pin))
        seen.add(pin["version"])
    try:
        releases = github_releases(src["repo"], refresh, src.get("host"), body=True)
    except Failure:
        if not pin:
            raise
        releases = []
    for rel in releases:
        m = pattern.search(rel.get("body") or "")
        if not m or m.group(2) in seen:
            continue
        seen.add(m.group(2))
        out.append(entry(m.group(2), m.group(1), rel["published"], rel["tag"]))
    return out


def tag_entries(emu, src, have, builtin, refresh):
    """Source releases from git tags. A pinned commit is checked against the tag; a newer tag is fetched by the
    commit GitHub reports for it, and the clone must check out exactly that commit."""
    pattern, pins, out = re.compile(src["tag"]), src.get("commits", {}), []
    for t in github_tags(src["repo"], refresh):
        m = pattern.match(t["tag"])
        if not m:
            continue
        upstream = m.group(1)
        if src.get("min") and version_key(upstream) < version_key(src["min"]):
            continue
        if upstream in pins and pins[upstream] != t["commit"]:
            continue
        out.append({"emulator": emu, "version": upstream, "upstream_version": upstream, "source": src["id"],
                    "name": "%s %s" % (src["name"], upstream), "url": "https://github.com/%s.git" % src["repo"],
                    "size": src.get("size", 0), "commit": t["commit"], "sha256": None,
                    "verified": "pinned commit" if upstream in pins else "tag commit", "format": "source-git",
                    "published": None, "tag": t["tag"], "repo": src["repo"], "installed": upstream in have,
                    "builtin": bool(builtin and builtin["upstream_version"] == upstream), "build": True})
    return out


def verified(entry):
    return bool(entry.get("sha256") or entry.get("commit") or entry.get("zsync"))


def channels(emu):
    found = {s.get("channel", "stable") for s in emulator(emu).get("sources", [])}
    return ["stable"] + (["nightly"] if "nightly" in found else [])


def channel(emu):
    """User's choice, else the catalogue's, else stable."""
    chosen = settings()["channel"].get(emu) or emulator(emu).get("channel")
    return chosen if chosen in channels(emu) else "stable"


def pick_entry(emu, version, entries):
    """stable and nightly pick that channel's recommended build; latest picks the one the user follows. A nightly
    channel's recommended build is the one DuoDeck tested."""
    entries = [e for e in entries if e["emulator"] == emu]
    if version in ("stable", "latest", "nightly"):
        want = channel(emu) if version == "latest" else version
        ok = [e for e in entries if verified(e) and e.get("channel", "stable") == want]
        ok = [e for e in ok if e.get("tested")] or ok
        if not ok:
            raise Failure("not_available", "no verified %s release of %s is available" % (want, emu))
        return ok[0]
    for e in entries:
        if e["version"] == version:
            return e
    raise Failure("not_available", "%s %s is not available (see: available %s)" % (emu, version, emu))


def pinned_entry(emu):
    """The release the image ships, from the catalogue alone (no GitHub API: image builds must be reproducible)."""
    for src in emulator(emu).get("sources", []):
        version = src.get("image")
        if version:
            name = re.sub(r"\(.*\)", version, src["asset"].strip("^$")).replace("\\", "")
            return {"emulator": emu, "version": version, "upstream_version": version, "source": src["id"],
                    "name": "%s %s" % (src["name"], version), "format": src["format"], "repo": src["repo"],
                    "url": "https://github.com/%s/releases/download/%s/%s" % (src["repo"], version, name),
                    "sha256": src["sha256"][version], "size": 0}
    raise Failure("not_available", "%s has no build pinned for the image" % emu)


# ---------------------------------------------------------------- install

class Progress:
    """Reports to stdout as JSON lines (--progress), to a job file (--background), or not at all."""

    def __init__(self, mode=None, job=None):
        self.mode, self.job, self.last = mode, job, 0.0
        self.state = {"job": job, "state": "running", "phase": "start", "done": 0, "total": 0, "pid": os.getpid(),
                      "started": time.time()}

    def update(self, phase, done=0, total=0, force=False):
        self.state.update(phase=phase, done=done, total=total)
        now = time.time()
        if not force and now - self.last < 0.5:
            return
        self.last = now
        if self.mode == "stream":
            sys.stdout.write(json.dumps({"event": "progress", "phase": phase, "done": done, "total": total}) + "\n")
            sys.stdout.flush()
        elif self.mode == "job":
            write_json(job_path(self.job), self.state)

    def finish(self, result=None, error=None):
        self.state.update(state="done" if error is None else "failed", finished=time.time(), result=result,
                          error=error, phase="done")
        if self.mode == "job":
            write_json(job_path(self.job), self.state)


def job_path(job):
    return os.path.join(ROOT, "jobs", "%s.json" % job)


def download(entry, folder, progress):
    os.makedirs(folder, exist_ok=True)
    name = os.path.basename(entry["url"].split("?")[0])
    path = os.path.join(folder, name)
    part = path + ".part"
    h, h1 = hashlib.sha256(), hashlib.sha1(usedforsecurity=False)
    total, done = entry.get("size") or 0, 0
    try:
        with http_get(entry["url"], timeout=60) as r, open(part, "wb") as f:
            total = int(r.headers.get("Content-Length") or total or 0)
            while True:
                chunk = r.read(1 << 16)
                if not chunk:
                    break
                f.write(chunk)
                h.update(chunk)
                h1.update(chunk)
                done += len(chunk)
                progress.update("download", done, total)
    except (urllib.error.URLError, OSError) as e:
        try:
            os.unlink(part)
        except OSError:
            pass
        raise Failure("network", "download of %s failed: %s" % (entry["url"], e))
    progress.update("download", done, total, force=True)
    if entry.get("sha256"):
        good = h.hexdigest() == entry["sha256"]
    else:
        good = bool(entry.get("sha1")) and h1.hexdigest() == entry["sha1"] and (not entry.get("size") or done == entry["size"])
    if not good:
        os.unlink(part)
        raise Failure("checksum", "%s does not match its published checksum" % name)
    os.replace(part, path)
    return path


def read_zsync(entry):
    """A nightly with no pinned sha256 is checked against the SHA-1 and length in the .zsync file beside it on
    the same host: it catches a damaged or truncated download, it does not prove who built it."""
    try:
        with http_get(entry["zsync"], timeout=30) as r:
            head = r.read(4096).split(b"\n\n", 1)[0].decode("latin-1")
    except (urllib.error.URLError, OSError) as e:
        raise Failure("unverified", "cannot read the checksum of %s: %s" % (entry["name"], e))
    fields = dict(l.split(": ", 1) for l in head.splitlines() if ": " in l)
    sha1, length = fields.get("SHA-1", ""), fields.get("Length", "")
    if fields.get("Filename") != os.path.basename(entry["url"]) or not re.fullmatch(r"[0-9a-f]{40}", sha1) or \
            not length.isdigit():
        raise Failure("unverified", "the checksum file of %s does not describe it" % entry["name"])
    return dict(entry, sha1=sha1, size=int(length))


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def clean_env(extra=None):
    """The environment of a program started outside Steam's runtime: no Steam library paths or preloads."""
    env = {k: v for k, v in os.environ.items() if k not in ("LD_LIBRARY_PATH", "LD_PRELOAD")}
    env.update(extra or {})
    return env


def unpack(archive, fmt, staging, progress, folder=None):
    """Unpacks a release into staging/app. AppImages are unpacked with their own runtime, so no FUSE is needed
    at start and the emulator starts without mounting anything. A plain zip gives the folder named in the catalogue."""
    progress.update("unpack", force=True)
    work = os.path.join(staging, "work")
    os.makedirs(work)
    if fmt == "zip":
        prefix = (folder or "").strip("/") + "/"
        app = os.path.join(staging, "app")
        with zipfile.ZipFile(archive) as z:
            members = [m for m in z.infolist() if m.filename.startswith(prefix) and m.filename != prefix]
            if prefix == "/" or not members:
                raise Failure("bad_archive", "no %s folder in %s" % (prefix, os.path.basename(archive)))
            for m in members:
                rel = os.path.normpath(m.filename[len(prefix):])
                if rel.startswith("..") or os.path.isabs(rel):
                    raise Failure("bad_archive", "%s has a path outside its folder" % os.path.basename(archive))
                dst = os.path.join(app, rel)
                if m.is_dir():
                    os.makedirs(dst, exist_ok=True)
                    continue
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                with z.open(m) as src, open(dst, "wb") as out:
                    shutil.copyfileobj(src, out)
                mode = (m.external_attr >> 16) & 0o777
                os.chmod(dst, 0o755 if mode & 0o111 else 0o644)
        remove_tree(work)
        return
    if fmt == "zip-appimage":
        with zipfile.ZipFile(archive) as z:
            members = [m for m in z.infolist() if m.filename.endswith(".AppImage") and "/" not in m.filename.strip("/")]
            if len(members) != 1:
                raise Failure("bad_archive", "expected one AppImage in %s" % os.path.basename(archive))
            image = os.path.join(work, "app.AppImage")
            with z.open(members[0]) as src, open(image, "wb") as dst:
                shutil.copyfileobj(src, dst)
    elif fmt == "appimage":
        image = os.path.join(work, "app.AppImage")
        shutil.copyfile(archive, image)
    elif fmt == "tar":
        # a build made by `duodeck-emulators pack`: one app/ folder, built for the same install path
        with tarfile.open(archive) as t:
            if any(not (m.name == "app" or m.name.startswith("app/")) for m in t.getmembers()):
                raise Failure("bad_archive", "%s is not a DuoDeck emulator build" % os.path.basename(archive))
            t.extractall(staging, filter="data")
        remove_tree(work)
        return
    else:
        raise Failure("bad_archive", "unknown format %s" % fmt)
    os.chmod(image, 0o755)
    p = subprocess.run([image, "--appimage-extract"], cwd=work, env=clean_env({"APPIMAGE_EXTRACT_AND_RUN": ""}),
                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=600)
    # newer AppImage runtimes extract to AppDir and leave squashfs-root as a link to it
    root = os.path.realpath(os.path.join(work, "squashfs-root"))
    if p.returncode != 0 or not os.path.isdir(root):
        raise Failure("bad_archive", "cannot unpack the AppImage: %s" % p.stderr.decode(errors="replace")[-300:])
    os.rename(root, os.path.join(staging, "app"))
    remove_tree(work)


def smoke(emu, app):
    """Checks a new build before switching to it, without a display: its programs find all their libraries on this
    system, and a command that needs no window (like --version) works."""
    spec = emulator(emu).get("smoke") or {}
    for rel in spec.get("libraries", []):
        path = os.path.join(app, rel)
        p = subprocess.run(["ldd", path], env=clean_env(), stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           timeout=SMOKE_TIMEOUT)
        missing = sorted({l.split()[0] for l in p.stdout.decode(errors="replace").splitlines() if "not found" in l})
        if p.returncode != 0 or missing:
            raise Failure("does_not_work", "%s cannot start here; missing libraries: %s" % (rel, ", ".join(missing) or "?"))
    if not spec.get("args"):
        return None
    exe = os.path.join(app, emulator(emu).get("exe", "AppRun"))
    env = clean_env({"QT_QPA_PLATFORM": "offscreen", "SDL_VIDEODRIVER": "offscreen", "DISPLAY": "",
                     "WAYLAND_DISPLAY": "", "HOME": tempfile.mkdtemp(prefix="duodeck-emu-smoke-")})
    try:
        p = subprocess.run([exe] + spec["args"], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           timeout=SMOKE_TIMEOUT)
        out = p.stdout.decode(errors="replace")
    except (OSError, subprocess.TimeoutExpired) as e:
        raise Failure("does_not_work", "%s did not start: %s" % (exe, e))
    finally:
        shutil.rmtree(env["HOME"], ignore_errors=True)
    if p.returncode != 0:
        raise Failure("does_not_work", "%s exited with %d: %s" % (os.path.basename(exe), p.returncode, out[-300:]))
    return out.strip().splitlines()[0][:120] if out.strip() else ""


def running(emu, path=None):
    """PIDs of the user's processes of this emulator (any build, or only the one under path)."""
    names = set(emulator(emu).get("process", []))
    uid = os.getuid()
    pids = []
    for d in os.listdir("/proc"):
        if not d.isdigit():
            continue
        try:
            if os.stat("/proc/" + d).st_uid != uid:
                continue
            exe = os.readlink("/proc/%s/exe" % d)
            with open("/proc/%s/comm" % d) as f:
                comm = f.read().strip()
        except OSError:
            continue
        if path:
            if exe.startswith(path.rstrip("/") + "/"):
                pids.append(int(d))
        elif comm in names or os.path.basename(exe) in names:
            pids.append(int(d))
    return pids


def install(emu, version="stable", file=None, sha256=None, progress=None, system=False):
    """Installs a release and makes it the current build; the build it replaces stays as the rollback."""
    progress = progress or Progress()
    if system:
        entry = pinned_entry(emu)
        if version not in ("stable", "image", entry["version"]):
            raise Failure("usage", "the image only takes the pinned %s %s" % (emu, entry["version"]))
        if file and sha256_file(file) != entry["sha256"]:
            raise Failure("checksum", "%s is not the pinned %s %s" % (file, emu, entry["version"]))
        base = os.path.join(SYSTEM_ROOT, emu)
    else:
        base = os.path.join(ROOT, emu)
        if file:
            if not sha256 or sha256_file(file) != sha256:
                raise Failure("checksum", "--file needs --sha256 with the file's sha256")
            src = (emulator(emu).get("sources") or [{}])[0]
            m = re.match(src.get("asset", "^$"), os.path.basename(file))
            if not m:
                raise Failure("bad_archive", "%s does not look like a %s release" % (os.path.basename(file), emu))
            entry = {"emulator": emu, "version": m.group(1), "upstream_version": m.group(1), "source": "file",
                     "format": src["format"], "folder": src.get("folder"), "sha256": sha256,
                     "name": "%s %s" % (src["name"], m.group(1))}
        else:
            entry = pick_entry(emu, version, available(emu))
            if version in ("stable", "nightly") and len(channels(emu)) > 1:
                configure("channel." + emu, version)
        if not verified(entry):
            raise Failure("unverified", "%s has no published sha256; refusing it" % entry["name"])
        if entry.get("zsync") and not entry.get("sha256"):
            entry = read_zsync(entry)
        if entry["format"] in ("source", "source-git"):
            return build_install(emu, entry, progress, file)
    with (contextlib.nullcontext() if system else Lock()):
        target = os.path.join(base, entry["version"])
        if not system and os.path.isdir(target) and read_json(os.path.join(target, "build.json")):
            return use(emu, entry["version"])
        need = (entry.get("size") or 0) * 3 + RESERVE
        if free_bytes(base) < need:
            raise Failure("no_space", "%s needs about %d MB free" % (entry["name"], need >> 20))
        staging = tempfile.mkdtemp(prefix=".tmp-", dir=_mkdirs(base))
        try:
            archive = file or download(entry, os.path.join(staging, "download"), progress)
            progress.update("check", force=True)
            digest = entry.get("sha256") or sha256_file(archive)
            unpack(archive, entry["format"], staging, progress, entry.get("folder"))
            remove_tree(os.path.join(staging, "download"))
            progress.update("test", force=True)
            smoke_out = None if system else smoke(emu, os.path.join(staging, "app"))
            info = {"version": entry["version"], "upstream_version": entry["upstream_version"], "source": entry["source"],
                    "name": entry["name"], "sha256": digest, "installed": time.time(),
                    "url": entry.get("url"), "smoke": smoke_out, "size": tree_size(staging),
                    "channel": entry.get("channel", "stable"), "published": entry.get("published")}
            if system:
                write_json(os.path.join(staging, "build.json"), info)
                remove_tree(target)
                os.rename(os.path.join(staging, "app"), target)
                write_json(os.path.join(base, "build.json"), info)
                remove_tree(staging)
                return {"emulator": emu, "installed": info, "path": target}
            write_json(os.path.join(staging, "build.json"), info)
            remove_tree(target)
            os.rename(staging, target)
        except BaseException:
            remove_tree(staging)
            raise
    result = use(emu, entry["version"])
    result["installed"] = info
    return result


# ---------------------------------------------------------------- builds from source

def build_spec(emu):
    spec = emulator(emu).get("build")
    if not spec:
        raise Failure("not_available", "%s has no source build recipe" % emu)
    return spec


def missing_tools(emu):
    """pacman packages a source build of this emulator needs that are not installed."""
    spec = build_spec(emu)
    need = {pkg for tool, pkg in BUILD_TOOLS.items() if not shutil.which(tool)}
    need |= {pkg for pkg in spec.get("packages", []) if not pacman_version(pkg)}
    return sorted(need)


def install_build_tools(emu):
    """Root only: installs what a source build needs from the Arch Linux ARM repositories."""
    need = missing_tools(emu)
    if need:
        p = subprocess.run(["pacman", "-S", "--needed", "--noconfirm"] + need)
        if p.returncode != 0:
            raise Failure("pacman", "pacman could not install %s" % " ".join(need))
    return {"emulator": emu, "installed": need}


def build_jobs(per_job_mb):
    """Parallel compilers that fit next to a running Steam: what MemAvailable leaves after 600 MB of headroom."""
    avail = 0
    try:
        with open("/proc/meminfo") as f:
            for line in f:
                if line.startswith("MemAvailable:"):
                    avail = int(line.split()[1]) >> 10
    except OSError:
        pass
    cores = max(1, (os.cpu_count() or 2) - 1)
    want = settings().get("build_jobs")
    if want:
        return max(1, min(int(want), cores))
    return max(1, min(cores, (avail - 600) // per_job_mb))


def _quiet():
    os.nice(19)
    try:
        with open("/proc/self/oom_score_adj", "w") as f:
            f.write("1000")
    except OSError:
        pass


def run_logged(argv, log, progress=None, cwd=None, env=None):
    """Runs one build step at the lowest CPU and IO priority, its output appended to the log. Ninja's [n/m]
    lines drive the progress. A SIGTERM stops the whole step; the work tree stays, so the next run resumes."""
    if shutil.which("ionice"):
        argv = ["ionice", "-c", "3"] + argv
    with open(log, "a") as out:
        out.write("$ %s\n" % " ".join(argv))
        out.flush()
        p = subprocess.Popen(argv, cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                             preexec_fn=_quiet, start_new_session=True)

        def stop(signum, frame):
            try:
                os.killpg(p.pid, signal.SIGTERM)
            except OSError:
                pass
            raise Failure("interrupted", "the build was stopped; running the install again resumes it")
        old = signal.signal(signal.SIGTERM, stop)
        tail = []
        try:
            for raw in p.stdout:
                line = raw.decode(errors="replace")
                out.write(line)
                tail = (tail + [line])[-30:]
                m = re.match(r"\[(\d+)/(\d+)\]", line)
                if m and progress:
                    progress.update("build", int(m.group(1)), int(m.group(2)))
            p.wait()
        finally:
            signal.signal(signal.SIGTERM, old)
    if p.returncode != 0:
        raise Failure("build_failed", "%s failed (log: %s): %s" % (os.path.basename(argv[-1] if argv[0] == "ionice" else argv[0]),
                                                                  log, "".join(tail)[-600:]))


def fetch_source(entry, work, progress, file=None):
    """The source tree in work/src: a release tarball checked against its sha256, or a git tag checked out at
    exactly the expected commit with the submodules a Linux build uses."""
    src = os.path.join(work, "src")
    if os.path.isfile(os.path.join(work, "src.ok")):
        return src
    remove_tree(src)
    log = os.path.join(work, "build.log")
    if entry["format"] == "source":
        archive = file or download(entry, os.path.join(work, "download"), progress)
        if file and sha256_file(file) != entry["sha256"]:
            raise Failure("checksum", "%s does not match the release's sha256" % file)
        progress.update("unpack", force=True)
        tmp = os.path.join(work, "unpack")
        remove_tree(tmp)
        with tarfile.open(archive) as t:
            t.extractall(tmp, filter="data")
        tops = os.listdir(tmp)
        os.rename(os.path.join(tmp, tops[0]) if len(tops) == 1 else tmp, src)
        remove_tree(tmp)
        remove_tree(os.path.join(work, "download"))
    else:
        progress.update("download", force=True)
        skip = set(entry.get("skip_submodules") or [])
        run_logged(["git", "clone", "--depth", "1", "--branch", entry["tag"], "--no-recurse-submodules",
                    entry["url"], src], log)
        head = subprocess.run(["git", "-C", src, "rev-parse", "HEAD"], stdout=subprocess.PIPE).stdout.decode().strip()
        if head != entry["commit"]:
            remove_tree(src)
            raise Failure("checksum", "tag %s is commit %s, expected %s" % (entry["tag"], head, entry["commit"]))
        p = subprocess.run(["git", "-C", src, "config", "-f", ".gitmodules", "--get-regexp", r"\.path$"],
                           stdout=subprocess.PIPE)
        paths = [l.split(None, 1)[1] for l in p.stdout.decode().splitlines() if l.split(None, 1)[1] not in skip]
        if paths:
            # recursive: some submodules have their own (Dolphin's cubeb needs sanitizers-cmake)
            run_logged(["git", "-C", src, "submodule", "update", "--init", "--recursive", "--depth", "1", "--jobs", "4",
                        "--"] + paths, log)
    with open(os.path.join(work, "src.ok"), "w") as f:
        f.write(entry.get("commit") or entry.get("sha256") or "")
    return src


def apply_patches(src, folder, work, log):
    """DuoDeck's patches for this emulator, in name order. A patch that does not apply to this release, because
    upstream took it or the code moved, is left out; build.json lists both."""
    if not folder or not os.path.isdir(folder):
        return None
    done = os.path.join(work, "patched.json")
    result = read_json(done)
    if result:
        return result
    result = {"applied": [], "skipped": []}
    for name in sorted(n for n in os.listdir(folder) if n.endswith(".patch")):
        cmd = ["patch", "-p1", "-N", "-s", "-d", src, "-i", os.path.join(folder, name)]
        if subprocess.run(cmd + ["--dry-run"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
            result["skipped"].append(name)
            continue
        run_logged(cmd, log)
        result["applied"].append(name)
    write_json(done, result)
    return result


def build_install(emu, entry, progress, file=None):
    """Builds a release from source on this device, tests it and makes it current. The work tree under
    build/ survives an interruption so the next run continues where this one stopped."""
    spec = build_spec(emu)
    need = missing_tools(emu)
    if need:
        raise Failure("needs_build_tools", "building %s needs: %s (as root: duodeck-emulators build-tools %s)"
                      % (emu, " ".join(need), emu), packages=need)
    base = _mkdirs(os.path.join(ROOT, emu))
    if free_bytes(base) < (spec.get("disk_mb", 4096) << 20) + RESERVE:
        raise Failure("no_space", "building %s needs about %d MB free" % (emu, spec.get("disk_mb", 4096)))
    target = os.path.join(base, entry["version"])
    prefix = os.path.join(target, "app")
    with Lock():
        if os.path.isdir(target) and read_json(os.path.join(target, "build.json")):
            return use(emu, entry["version"])
        work = _mkdirs(os.path.join(BUILD_ROOT, "%s-%s" % (emu, entry["version"])))
        log = os.path.join(work, "build.log")
        started = time.time()
        src = fetch_source(dict(entry, skip_submodules=spec.get("skip_submodules")), work, progress, file)
        patches = apply_patches(src, spec.get("patches"), work, log)
        build = os.path.join(work, "build")
        env = clean_env({"LC_ALL": "C"})
        if not os.path.isfile(os.path.join(build, "build.ninja")):
            progress.update("configure", force=True)
            run_logged(["cmake", "-S", os.path.join(src, spec.get("subdir", "")), "-B", build, "-G", "Ninja",
                        "-DCMAKE_BUILD_TYPE=Release", "-DCMAKE_INSTALL_PREFIX=" + prefix] + spec.get("cmake", []),
                       log, env=env)
        jobs = build_jobs(spec.get("mem_per_job_mb", 900))
        progress.update("build", force=True)
        run_logged(["ninja", "-C", build, "-j", str(jobs), "-l", str(os.cpu_count() or 4)], log, progress, env=env)
        staging = tempfile.mkdtemp(prefix=".tmp-", dir=base)
        try:
            progress.update("test", force=True)
            run_logged(["cmake", "--install", build], log, env=dict(env, DESTDIR=staging))
            os.rename(staging + prefix, os.path.join(staging, "app"))
            for top in os.listdir(staging):
                if top != "app":
                    remove_tree(os.path.join(staging, top))
            smoke_out = smoke(emu, os.path.join(staging, "app"))
            info = {"version": entry["version"], "upstream_version": entry["upstream_version"],
                    "source": entry["source"], "name": entry["name"], "sha256": entry.get("sha256"),
                    "commit": entry.get("commit"), "installed": time.time(), "url": entry.get("url"),
                    "smoke": smoke_out, "built_here": True, "build_seconds": round(time.time() - started),
                    "size": tree_size(staging), "patches": patches}
            write_json(os.path.join(staging, "build.json"), info)
            remove_tree(target)
            os.rename(staging, target)
        except BaseException:
            remove_tree(staging)
            raise
        remove_tree(work)
    result = use(emu, entry["version"])
    result["installed"] = info
    return result


def pack(emu, version, folder):
    """A store build as a release asset for other DuoDeck devices: app/ in a .tar.xz plus its sha256.
    Publishing it is a separate, manual step."""
    b = find_build(emu, version)
    if not b or b["builtin"]:
        raise Failure("not_installed", "%s %s is not an installed store build" % (emu, version))
    os.makedirs(folder, exist_ok=True)
    name = "%s-%s-duodeck-aarch64.tar.xz" % (emu, version)
    path = os.path.join(folder, name)
    with tarfile.open(path + ".part", "w:xz") as t:
        t.add(b["path"], arcname="app")
    os.replace(path + ".part", path)
    digest = sha256_file(path)
    with open(path + ".sha256", "w") as f:
        f.write("%s  %s\n" % (digest, name))
    return {"emulator": emu, "version": version, "file": path, "sha256": digest, "size": os.path.getsize(path)}


def _mkdirs(path):
    os.makedirs(path, exist_ok=True)
    return path


def use(emu, version):
    """Makes a build current. The rollback target is always older than the current build: the build this replaces
    when it is older, else the one kept from before. A newer build comes back through the update. Other store builds
    go."""
    b = find_build(emu, version)
    if not b:
        raise Failure("not_installed", "%s %s is not installed" % (emu, version))

    def older(other):
        return rank(other["upstream_version"], other.get("published")) < rank(b["upstream_version"], b.get("published"))

    with Lock(".select.lock", wait=10):
        st = state()
        old = current_build(emu)
        if old and old["version"] != version and older(old):
            st["previous"][emu] = old["version"]
        prev = st["previous"].get(emu) and find_build(emu, st["previous"][emu])
        if not (prev and older(prev)):
            st["previous"].pop(emu, None)
        st["current"][emu] = version
        save_state(st)
    pruned = prune(emu)
    return {"emulator": emu, "current": version, "previous": state()["previous"].get(emu), "pruned": pruned,
            "exe": b["exe"]}


def prune(emu):
    """Keeps the current and the previous store build, removes older ones that are not running."""
    st = state()
    keep = {st["current"].get(emu), st["previous"].get(emu)}
    gone = []
    for b in store_builds(emu):
        if b["version"] in keep or running(emu, b["path"]):
            continue
        remove_tree(os.path.dirname(b["path"]))
        gone.append(b["version"])
    return gone


def rollback(emu):
    prev = state()["previous"].get(emu)
    if not prev or not find_build(emu, prev):
        raise Failure("not_installed", "%s has no previous build to go back to" % emu)
    return use(emu, prev)


def remove(emu, version, force=False):
    b = find_build(emu, version)
    if not b:
        raise Failure("not_installed", "%s %s is not installed" % (emu, version))
    if b["builtin"]:
        raise Failure("builtin", "%s's built-in build comes with DuoDeck and cannot be removed" % emu)
    if running(emu, b["path"]):
        raise Failure("in_use", "%s %s is running" % (emu, version))
    st = state()
    if st["current"].get(emu) == version and not force:
        raise Failure("in_use", "%s %s is the current build; pass --force to fall back to the previous one" % (emu, version))
    with Lock():
        remove_tree(os.path.dirname(b["path"]))
        with Lock(".select.lock", wait=10):
            st = state()
            for table in ("current", "previous"):
                if st[table].get(emu) == version:
                    del st[table][emu]
            save_state(st)
    return {"emulator": emu, "removed": version, "current": (current_build(emu) or {}).get("version")}


def is_newer(entry, cur):
    """An entry is an update when it is newer than the current build, or when the user follows another channel."""
    if not cur:
        return True
    if cur.get("channel", "stable") != entry.get("channel", "stable") and not cur.get("builtin"):
        return True
    return rank(entry["upstream_version"], entry.get("published")) > rank(cur["upstream_version"], cur.get("published"))


def updates(auto=False):
    out = []
    conf = settings()
    for emu, spec in catalog()["emulators"].items():
        if not spec.get("sources") or (auto and not conf["auto_update"].get(emu)):
            continue
        try:
            newest = pick_entry(emu, "latest", available(emu))
        except Failure:
            continue
        cur = current_build(emu)
        if not is_newer(newest, cur):
            continue
        item = {"emulator": emu, "version": newest["version"], "name": newest["name"],
                "current": cur and cur["version"], "build": bool(newest.get("build"))}
        if auto:
            if newest.get("build"):
                item["error"] = {"code": "needs_build",
                                 "message": "%s %s builds from source; start it from the Emulators tab" % (
                                     spec["name"], newest["version"])}
            elif running(emu):
                item["error"] = {"code": "in_use", "message": "%s is running; trying again next time" % emu}
            else:
                try:
                    item["result"] = install(emu, newest["version"])
                except Failure as e:
                    item["error"] = {"code": e.code, "message": e.message}
        out.append(item)
    return out


def configure(key=None, value=None):
    conf = settings()
    if key is None:
        return conf
    if key == "build_jobs":
        if value != "auto" and not (value or "").isdigit():
            raise Failure("bad_value", "build_jobs is a number or auto")
        if value == "auto":
            conf.pop("build_jobs", None)
        else:
            conf["build_jobs"] = int(value)
        with Lock(".select.lock", wait=10):
            write_json(os.path.join(ROOT, "settings.json"), conf)
        return conf
    m = re.match(r"(auto_update)\.([a-z0-9]+)$", key) or re.match(r"(channel)\.([a-z0-9]+)$", key) or \
        re.match(r"(system_emulator)\.([a-z0-9]+)$", key) or re.match(r"(game_emulator)\.(.+)$", key)
    if not m:
        raise Failure("bad_key", "keys: auto_update.EMULATOR, channel.EMULATOR, system_emulator.SYSTEM, "
                                 "game_emulator.GAME, build_jobs")
    table, name = m.groups()
    if table == "game_emulator":
        # GAME is the file's path under ~/Emulation/roms, or a full path to it
        path = name if os.path.isabs(name) else os.path.join(ROMS, name)
        system = system_of(path)
        if not system:
            raise Failure("bad_key", "%s is not in a system folder under %s" % (name, ROMS))
        if value == "default":
            conf["game_emulator"].pop(game_key(path), None)
        else:
            emulator(value)
            if value not in system_emulators(system):
                raise Failure("bad_value", "%s games play in %s" % (systems()[system]["name"],
                                                                   ", ".join(system_emulators(system))))
            conf["game_emulator"][game_key(path)] = value
    elif table == "channel":
        emulator(name)
        if value == "default":
            conf["channel"].pop(name, None)
        elif value in channels(name):
            conf["channel"][name] = value
        else:
            raise Failure("bad_value", "%s has the channels: %s" % (name, ", ".join(channels(name))))
    elif table == "auto_update":
        emulator(name)
        if value not in ("on", "off"):
            raise Failure("bad_value", "auto_update is on or off")
        conf["auto_update"][name] = value == "on"
    else:
        if name not in systems():
            raise Failure("bad_key", "unknown system %s" % name)
        if value == "default":
            conf["system_emulator"].pop(name, None)
        else:
            emulator(value)
            conf["system_emulator"][name] = value
    with Lock(".select.lock", wait=10):
        write_json(os.path.join(ROOT, "settings.json"), conf)
    return conf


def jobs():
    out = []
    folder = os.path.join(ROOT, "jobs")
    try:
        names = sorted(os.listdir(folder))
    except OSError:
        return out
    for name in names:
        data = read_json(os.path.join(folder, name))
        if not data:
            continue
        if data.get("state") == "running" and not pid_alive(data.get("pid")):
            data.update(state="failed", error={"code": "died", "message": "the job stopped without finishing"})
        if data.get("state") != "running" and time.time() - (data.get("finished") or data.get("started") or 0) > 86400:
            try:
                os.unlink(os.path.join(folder, name))
            except OSError:
                pass
            continue
        out.append(data)
    return out


def cancel_job(job):
    """Stops a running job. A source build keeps what it compiled; installing again continues from there."""
    data = read_json(job_path(job))
    if data is None:
        raise Failure("not_found", "no job %s" % job)
    if data.get("state") != "running" or not pid_alive(data.get("pid")):
        raise Failure("not_running", "job %s is not running" % job)
    os.kill(int(data["pid"]), signal.SIGTERM)
    return {"job": job, "cancelled": True}


def pid_alive(pid):
    try:
        os.kill(int(pid), 0)
        return True
    except (OSError, TypeError, ValueError):
        return False


def public(b):
    return b and {k: b.get(k) for k in ("version", "upstream_version", "builtin", "source", "name", "installed", "size",
                                        "channel")}


def overview(refresh=False):
    """Everything an emulator page on the bottom screen shows, in one call."""
    conf, st = settings(), state()
    out = []
    for emu, spec in catalog()["emulators"].items():
        cur = current_build(emu)
        item = {"emulator": emu, "name": spec["name"], "description": spec.get("description", ""),
                "installed": [public(b) for b in builds(emu)], "current": cur and cur["version"],
                "current_version": cur and cur["upstream_version"], "previous": st["previous"].get(emu),
                "builtin": public(builtin_build(emu)), "auto_update": bool(conf["auto_update"].get(emu)),
                "channel": channel(emu), "channels": channels(emu),
                "updatable": bool(spec.get("sources")),
                "optional": bool(spec.get("optional")), "has_settings": os.path.isdir(os.path.join(TEMPLATES, emu)),
                "builds_from_source": any(s.get("format") in ("source", "source-git") or s["type"] == "git-tag"
                                          for s in spec.get("sources", [])),
                "build_minutes": (spec.get("build") or {}).get("minutes"),
                "systems": [s for s, v in systems().items() if system_emulator(s) == emu], "latest": None}
        if spec.get("sources"):
            try:
                e = pick_entry(emu, "latest", available(emu, refresh))
                item["latest"] = {"version": e["version"], "name": e["name"], "size": e.get("size"),
                                  "installed": e["installed"] or e["builtin"], "newer": is_newer(e, cur)}
            except Failure as e:
                item["error"] = {"code": e.code, "message": e.message}
        out.append(item)
    return {"emulators": out, "free_bytes": free_bytes(ROOT), "jobs": jobs(), "roms": ROMS}


# ---------------------------------------------------------------- systems and games

def system_emulator(system):
    return settings()["system_emulator"].get(system) or systems()[system]["emulator"]


def game_key(path):
    """A game's name in settings: its path under ~/Emulation/roms."""
    return os.path.relpath(os.path.abspath(path), ROMS)


def game_emulator(game):
    """The emulator a game starts in. An emulator the user picked for the game comes first, then one picked for its
    system. A DS game with a Game Boy Advance game beside it under the same name (for the DS's Slot-2) starts in
    the system's "slot2" emulator (melonDS), a DS game that reads an SD card in the system's "dldi_emulator"
    (melonDS, which gives it one), and a file type can have an emulator of its own (DSiWare, .dsi, in melonDS).
    A system can name a two-screen emulator for the games that emulator has a second screen for (GBA DS for some
    Game Boy Advance games); the others use the system's emulator."""
    system = game["system"]
    spec = systems()[system]
    conf = settings()
    picked = conf["game_emulator"].get(game_key(game["path"])) or conf["system_emulator"].get(system)
    if picked:
        return picked
    by_ext = spec.get("ext_emulator", {}).get(os.path.splitext(game["path"])[1].lower())
    if by_ext and current_build(by_ext):
        return by_ext
    slot2 = spec.get("slot2")
    if slot2 and current_build(slot2) and os.path.isfile(os.path.splitext(game["path"])[0] + ".gba"):
        return slot2
    sd = spec.get("dldi_emulator")
    if sd and current_build(sd) and wants_sd_card(game["path"]):
        return sd
    dual = spec.get("two_screens")
    if dual and current_build(dual) and supports(dual, game["path"]):
        return dual
    return spec["emulator"]


def wants_sd_card(path):
    """A DS game with DLDI's driver stub in its ARM9 code reads its files from an SD card."""
    try:
        with open(path, "rb") as f:
            header = f.read(0x30)
            offset, size = struct.unpack_from("<I", header, 0x20)[0], struct.unpack_from("<I", header, 0x2C)[0]
            f.seek(offset)
            return b"\xed\xa5\x8d\xbf Chishm\x00" in f.read(min(size, 8 << 20))
    except (OSError, struct.error):
        return False


def system_emulators(system):
    spec = systems()[system]
    return [e for e in [spec["emulator"]] + spec.get("also", []) + [spec.get("slot2"), spec.get("two_screens")] if e]


def supports(emu, path):
    check = emulator(emu).get("supports")
    b = current_build(emu)
    if not check or not b:
        return False
    try:
        p = subprocess.run([b["exe"]] + check + [path], env=clean_env(), stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, timeout=10)
    except (OSError, subprocess.TimeoutExpired):
        return False
    return p.returncode == 0


def system_of(path):
    """The system a game belongs to: the folder under ~/Emulation/roms it is in."""
    rel = os.path.relpath(os.path.abspath(path), ROMS)
    first = rel.split(os.sep)[0]
    if rel.startswith("..") or first not in systems():
        return None
    return first


def ensure_folders():
    """~/Emulation/roms/<system> for every system, each with a note on the files it takes. Systems of an optional
    emulator (Dolphin, Eden) get their folders once it is installed."""
    made = []
    for name, spec in systems().items():
        emu = system_emulator(name)
        if emulator(emu).get("optional") and not current_build(emu):
            continue
        folder = os.path.join(ROMS, name)
        if not os.path.isdir(folder):
            os.makedirs(folder)
            made.append(folder)
        note = os.path.join(folder, "_readme.txt")
        text = "%s games go here (%s).\n" % (spec["full"], ", ".join(spec["ext"]))
        if spec.get("bios"):
            text += spec["bios"] + "\n"
        text += "They show up in Steam in the \"%s\" collection after Steam restarts.\n" % spec["name"]
        try:
            with open(note, encoding="utf-8") as f:
                if f.read() == text:
                    continue
        except OSError:
            pass
        with open(note, "w", encoding="utf-8") as f:
            f.write(text)
    os.makedirs(BIOS, exist_ok=True)
    if current_build("eden"):
        os.makedirs(os.path.join(SWITCH_BIOS, "firmware"), exist_ok=True)
    return made


def scan_games():
    """[{system, path}] for every game file under ~/Emulation/roms whose system's emulator is installed."""
    out = []
    for system, spec in systems().items():
        folder = os.path.join(ROMS, system)
        if not os.path.isdir(folder) or not current_build(system_emulator(system)):
            continue
        exts = tuple(spec["ext"])
        found = []
        for base, dirs, files in os.walk(folder):
            dirs[:] = sorted(d for d in dirs if not d.startswith("."))
            if base.count(os.sep) - folder.count(os.sep) >= 3:
                dirs[:] = []
            for name in sorted(files):
                if name.startswith(".") or not name.lower().endswith(exts):
                    continue
                # PSP homebrew sits in a folder of its own with other PBP files next to EBOOT.PBP
                if name.lower().endswith(".pbp") and system == "psp" and base != folder and name.upper() != "EBOOT.PBP":
                    continue
                found.append(os.path.join(base, name))
        listed = set()
        for path in found:
            if path.lower().endswith(".m3u"):
                listed |= m3u_entries(path)
        for path in found:
            if path.lower().endswith(".cue") and path in listed:
                continue
            out.append({"system": system, "path": path})
    return out


def m3u_entries(path):
    out = set()
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                line = line.strip()
                if line and not line.startswith("#"):
                    out.add(os.path.normpath(os.path.join(os.path.dirname(path), line)))
    except OSError:
        pass
    return out


def clean_title(path):
    name = os.path.basename(path)
    if name.upper() == "EBOOT.PBP":
        name = os.path.basename(os.path.dirname(path))
    return display_title(os.path.splitext(name)[0]) or os.path.basename(path)


def display_title(name):
    """A No-Intro or Redump style name as people say it: no tags, and "Example Quest, The - X" as
    "The Example Quest - X"."""
    name = re.sub(r"\s*[\(\[][^\)\]]*[\)\]]", "", name).replace("_", " ").strip()
    head, sep, tail = name.partition(" - ")
    m = re.match(r"(.+), (The|A|An)$", head)
    if m:
        head = "%s %s" % (m.group(2), m.group(1))
    return head + sep + tail


# ---------------------------------------------------------------- starting

def seed(emu, reset=False):
    """Copies the emulator's DuoDeck settings into its config folder the first time, never over a user's file.
    With reset, DuoDeck's settings replace the user's, which stay next to them as .bak (as Armada's Reset
    Configuration does); the file is never missing in between."""
    folder = os.path.join(TEMPLATES, emu)
    if not os.path.isdir(folder):
        return []
    done = []
    for base, _, files in os.walk(folder):
        for name in files:
            src = os.path.join(base, name)
            rel = os.path.relpath(src, folder)
            dst = os.path.join(HOME, rel)
            present = os.path.lexists(dst)
            if present and not reset:
                continue
            if present and not os.path.isfile(dst):
                raise Failure("not_a_file", "%s is not a regular file; leaving it alone" % dst)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            with open(src, encoding="utf-8") as f:
                text = f.read().replace("@HOME@", HOME).replace("@EMULATION@", EMULATION)
            with open(dst + ".duodeck-tmp", "w", encoding="utf-8") as f:
                f.write(text)
            if present:
                shutil.copy2(dst, dst + ".bak")
            os.replace(dst + ".duodeck-tmp", dst)
            done.append(dst)
    return done


def toml_set(text, section, key, value):
    """Sets key = value in [section] of a flat TOML file (one key per line), adding the key or the section if
    missing. Every other line is kept as it is."""
    lines = text.split("\n")
    head = "[%s]" % section
    start = next((i for i, l in enumerate(lines) if l.strip() == head), None)
    if start is None:
        while lines and lines[-1] == "":
            lines.pop()
        return "\n".join(lines + ["", head, "%s = %s" % (key, value), ""])
    end = next((i for i in range(start + 1, len(lines)) if lines[i].lstrip().startswith("[")), len(lines))
    for i in range(start + 1, end):
        if re.match(r"\s*%s\s*=" % re.escape(key), lines[i]):
            lines[i] = "%s = %s" % (key, value)
            return "\n".join(lines)
    lines.insert(start + 1, "%s = %s" % (key, value))
    return "\n".join(lines)


def migrate_eden():
    """Eden made its settings with player 1 on the keyboard before DuoDeck had a gamepad mapping for it. If player 1
    is still on Eden's keyboard default, DuoDeck's gamepad mapping replaces it once; a mapping the user made stays."""
    path = os.path.join(HOME, ".config/eden/qt-config.ini")
    stamp = os.path.join(HOME, ".config/eden/.duodeck-gamepad")
    template = os.path.join(TEMPLATES, "eden/.config/eden/qt-config.ini")
    if os.path.exists(stamp) or not os.path.isfile(path) or not os.path.isfile(template):
        return
    with open(path, encoding="utf-8") as f:
        text = f.read()
    if re.search(r'^player_0_button_a="engine:keyboard,code:67,toggle:0"$', text, re.M):
        with open(template, encoding="utf-8") as f:
            ours = dict(line.rstrip("\n").split("=", 1) for line in f if line.startswith("player_0_"))
        new = text
        for key, value in ours.items():
            new = re.sub(r"^%s=.*$" % re.escape(key), lambda m, line="%s=%s" % (key, value): line, new, flags=re.M)
        if new != text:
            shutil.copy2(path, path + ".bak")
            with open(path + ".duodeck-tmp", "w", encoding="utf-8") as f:
                f.write(new)
            os.replace(path + ".duodeck-tmp", path)
    open(stamp, "w").close()


EDEN_DISPLAY = (("use_docked_mode", "0"), ("resolution_setup", "1"))


def migrate_eden_display():
    """Eden defaults to docked at 1x, 1920x1080 for a 640x360 picture. DuoDeck's settings run handheld at 0.5x,
    640x360. A setting the user changed in Eden stays; this happens once."""
    path = os.path.join(HOME, ".config/eden/qt-config.ini")
    stamp = os.path.join(HOME, ".config/eden/.duodeck-handheld-half")
    if os.path.exists(stamp) or not os.path.isfile(path):
        return
    with open(path, encoding="utf-8") as f:
        text = f.read()
    new = text
    for key, value in EDEN_DISPLAY:
        flag = r"^%s\\default=true$" % re.escape(key)
        if re.search(flag, new, re.M):
            new = re.sub(flag, lambda m, key=key: "%s\\default=false" % key, new, flags=re.M)
            new = re.sub(r"^%s=.*$" % re.escape(key), lambda m, line="%s=%s" % (key, value): line, new, flags=re.M)
    if new != text:
        shutil.copy2(path, path + ".bak")
        with open(path + ".duodeck-tmp", "w", encoding="utf-8") as f:
            f.write(new)
        os.replace(path + ".duodeck-tmp", path)
    open(stamp, "w").close()


def migrate_drastic():
    """DuoDeck's settings had DraStic's threaded 3D on. It shows each frame's 3D a frame late, so a game that draws 3D
    on both screens (it swaps the screens every frame) shows them the wrong way round. Turned off once; a user who
    turns it back on keeps it."""
    path = os.path.join(DRASTIC_HOME, "config/drastic.cfg")
    stamp = os.path.join(DRASTIC_HOME, "config/.duodeck-threaded-3d-off")
    if os.path.exists(stamp) or not os.path.isfile(path):
        return
    with open(path, encoding="utf-8") as f:
        text = f.read()
    new = re.sub(r"^threaded_3d = 1$", "threaded_3d = 0", text, flags=re.M)
    if new != text:
        shutil.copy2(path, path + ".bak")
        with open(path + ".duodeck-tmp", "w", encoding="utf-8") as f:
            f.write(new)
        os.replace(path + ".duodeck-tmp", path)
    open(stamp, "w").close()


def migrate(emu):
    """One-time changes to a user's existing settings that DuoDeck's own settings have moved past."""
    if emu == "eden":
        migrate_eden()
        migrate_eden_display()
        return
    if emu == "drastic":
        migrate_drastic()
        return
    if emu != "melonds":
        return
    # melonDS 1.1 switched itself to its CPU renderer for good when it could not get an OpenGL context, and
    # DuoDeck's settings before the GPU renderer used it too. The user's other settings stay.
    path = os.path.join(HOME, ".config/melonDS/melonDS.toml")
    stamp = os.path.join(HOME, ".config/melonDS/.duodeck-gpu-renderer")
    if os.path.exists(stamp) or not os.path.isfile(path):
        return
    with open(path, encoding="utf-8") as f:
        text = f.read()
    new = toml_set(toml_set(text, "3D", "Renderer", "1"), "Screen", "UseGL", "true")
    if not re.search(r"^\[3D\.GL\]\s*$(?:\n(?!\[).*)*\n\s*ScaleFactor\s*=", new, re.M):
        new = toml_set(new, "3D.GL", "ScaleFactor", "2")
    if new != text:
        shutil.copy2(path, path + ".bak")
        with open(path + ".duodeck-tmp", "w", encoding="utf-8") as f:
            f.write(new)
        os.replace(path + ".duodeck-tmp", path)
    open(stamp, "w").close()


def reset_settings(emu):
    emulator(emu)
    if running(emu):
        raise Failure("in_use", "%s is running; close it first" % emulator(emu)["name"])
    files = seed(emu, reset=True)
    if not files:
        raise Failure("no_settings", "DuoDeck has no settings for %s" % emulator(emu)["name"])
    return {"emulator": emu, "files": files, "backups": [f + ".bak" for f in files if os.path.exists(f + ".bak")]}


PS1_BIOS = re.compile(r"(scph\d+\w*|psxonpsp660|ps1_rom|openbios)\.bin", re.I)


def ps1_bios():
    """A PlayStation BIOS in ~/Emulation/bios, as SwanStation finds them: by name and size."""
    try:
        names = sorted(os.listdir(BIOS))
    except OSError:
        return None
    for name in names:
        path = os.path.join(BIOS, name)
        if PS1_BIOS.fullmatch(name) and os.path.isfile(path) and \
                os.path.getsize(path) in (512 * 1024, 4 * 1024 * 1024, 0x3E66F0):
            return path
    return None


def retroarch_core(game):
    """The libretro core for a game. A core that needs a BIOS (core_with_bios), such as SwanStation, which draws
    PlayStation games on the GPU, is used when that BIOS is there and the core is installed. SwanStation does not
    read CloneCD (.ccd) images."""
    system = game["system"]
    spec = systems()[system]
    better = spec.get("core_with_bios")
    if better and system == "psx" and not game["path"].lower().endswith(".ccd") and ps1_bios() and \
            os.path.exists(os.path.join(LIBRETRO, "%s_libretro.so" % better)):
        return better
    return spec["core"]


def command(emu, game=None):
    """argv and extra environment that start an emulator, or a game in it."""
    b = current_build(emu)
    if not b:
        raise Failure("not_installed", "%s is not installed (duodeck-emulators install %s latest)" % (emu, emu))
    exe = b["exe"]
    env = {}
    if emu == "retroarch":
        argv = [exe, "--fullscreen"]
        if game:
            name = retroarch_core(game)
            core = os.path.join(LIBRETRO, "%s_libretro.so" % name)
            if not os.path.exists(core):
                raise Failure("not_installed", "the %s core is not installed" % name)
            argv += ["-L", core, game["path"]]
    elif emu == "melonds":
        argv = [exe, "-f"]
        # Qt removes -stylesheet before melonDS reads its arguments; it hides the menu bars, so the bottom
        # screen's window is only the touch screen
        argv += ["-stylesheet", os.path.join(TEMPLATES, "melonds.qss")]
        if game:
            argv.append(game["path"])
            # a GBA game beside the DS game, under the same name, goes in the DS's Slot-2
            slot2 = os.path.splitext(game["path"])[0] + ".gba"
            if os.path.isfile(slot2):
                argv.append(slot2)
        env["QT_QPA_PLATFORM"] = "xcb"
        # melonDS asks for an OpenGL 3.2 core context and otherwise falls back to its CPU renderer. Panfrost
        # reports 3.1 here (no geometry shaders); melonDS's shaders are GLSL 1.40 and need no geometry shaders.
        env["MESA_GL_VERSION_OVERRIDE"] = "3.2"
    elif emu == "drastic":
        argv = [exe] + ([game["path"]] if game else [])
        env["SDL_VIDEODRIVER"] = "x11"
        if os.path.exists(DRASTIC_SCREENS):
            env["LD_PRELOAD"] = DRASTIC_SCREENS
    elif emu == "ppsspp":
        argv = [exe, "--fullscreen"]
        if game:
            argv.append(game["path"])
        env["SDL_VIDEODRIVER"] = "x11"
    elif emu == "azahar":
        argv = [exe]
        if game:
            argv += ["-f", game["path"]]
        env["QT_QPA_PLATFORM"] = "xcb"
        # Panfrost's OpenGL stops at 3.1 and Azahar needs 4.3; Mesa lists PanVK on Bifrost only with this flag
        env["PAN_I_WANT_A_BROKEN_VULKAN_DRIVER"] = "1"
    elif emu == "gbads":
        argv = [exe] + ([game["path"]] if game else [])
        env["SDL_VIDEODRIVER"] = "x11"
        # one settings file outside the build folder, so updates keep it (GBA DS reads no other file with this)
        env["GBADS_CONFIG"] = os.path.join(HOME, ".config/gba-ds/gba-ds.cfg")
        if os.path.exists(SECOND_DISPLAY):
            env["LD_PRELOAD"] = SECOND_DISPLAY
    elif emu == "dolphin":
        # -b quits Dolphin when the game stops, so Steam's "exit game" ends at the library
        argv = [exe] + (["-b", "-e", game["path"]] if game else [])
        env["QT_QPA_PLATFORM"] = "xcb"
        env["PAN_I_WANT_A_BROKEN_VULKAN_DRIVER"] = "1"
    elif emu == "eden":
        # -f: without it Eden leaves fullscreen when it is started with a game
        argv = [exe] + (["-f", "-g", game["path"]] if game else [])
        env["QT_QPA_PLATFORM"] = "xcb"
        env["PAN_I_WANT_A_BROKEN_VULKAN_DRIVER"] = "1"
    else:
        argv = [exe] + ([game["path"]] if game else [])
    return argv, env


def link(target, path):
    """path becomes a symbolic link to target, unless a file of the user's is there."""
    if os.path.islink(path):
        if os.readlink(path) == target:
            return
        os.unlink(path)
    elif os.path.lexists(path):
        return
    os.symlink(target, path)


def drastic_home(exe, game=None):
    """DraStic works in its current folder: settings in config/, states in savestates/, its BIOS in system/. DuoDeck
    gives it ~/.config/drastic with links to the files that come with it, to the Nintendo BIOS and firmware files in
    ~/Emulation/bios when they are there, and to the game's in-game save: DraStic's backup/<game>.dsv is the
    <game>.sav beside the game that melonDS also uses (both are the raw save memory)."""
    src = os.path.dirname(exe)
    for sub in ("system", "backup", "config"):
        os.makedirs(os.path.join(DRASTIC_HOME, sub), exist_ok=True)
    for name in ("game_database.xml", "usrcheat.dat", "drastic_logo_0.raw", "drastic_logo_1.raw",
                 "system/drastic_bios_arm7.bin", "system/drastic_bios_arm9.bin"):
        if os.path.exists(os.path.join(src, name)):
            link(os.path.join(src, name), os.path.join(DRASTIC_HOME, name))
    for name in ("nds_bios_arm7.bin", "nds_bios_arm9.bin", "nds_firmware.bin"):
        path = os.path.join(DRASTIC_HOME, "system", name)
        if os.path.isfile(os.path.join(BIOS, name)):
            link(os.path.join(BIOS, name), path)
        elif os.path.islink(path):
            os.unlink(path)
    if game:
        base = os.path.splitext(os.path.basename(game["path"]))[0]
        link(os.path.splitext(game["path"])[0] + ".sav", os.path.join(DRASTIC_HOME, "backup", base + ".dsv"))


def unpack_firmware():
    """With no .nca in firmware/, a .zip of only .nca files beside the keys is unpacked into it; the zip stays. The
    files are unpacked beside firmware/ and moved in at the end, so a failed unpack leaves nothing behind."""
    folder = os.path.join(SWITCH_BIOS, "firmware")
    if any(f.lower().endswith(".nca") for f in os.listdir(folder)):
        return
    tmp = folder + ".unpacking"
    shutil.rmtree(tmp, ignore_errors=True)
    for name in sorted(os.listdir(SWITCH_BIOS)):
        path = os.path.join(SWITCH_BIOS, name)
        if not name.lower().endswith(".zip") or not os.path.isfile(path):
            continue
        moved = []
        try:
            with zipfile.ZipFile(path) as z:
                files = [i for i in z.infolist() if not i.is_dir()]
                if not files or not all(i.filename.lower().endswith(".nca") for i in files):
                    continue
                if free_bytes(folder) < sum(i.file_size for i in files) + RESERVE:
                    print("duodeck-emu: not enough space to unpack %s" % name, file=sys.stderr)
                    return
                os.makedirs(tmp)
                for i in files:
                    with z.open(i) as src, open(os.path.join(tmp, os.path.basename(i.filename)), "wb") as dst:
                        shutil.copyfileobj(src, dst)
            for f in os.listdir(tmp):
                os.rename(os.path.join(tmp, f), os.path.join(folder, f))
                moved.append(f)
            return
        except Exception as e:
            print("duodeck-emu: cannot unpack %s: %s" % (name, e), file=sys.stderr)
            for f in moved:
                os.unlink(os.path.join(folder, f))
        finally:
            shutil.rmtree(tmp, ignore_errors=True)


def eden_home():
    """Eden's keys folder and its registered firmware contents are links into ~/Emulation/bios/switch; an empty folder
    Eden made there first is replaced."""
    os.makedirs(os.path.join(SWITCH_BIOS, "firmware"), exist_ok=True)
    unpack_firmware()
    for rel, target in (("keys", SWITCH_BIOS),
                        ("nand/system/Contents/registered", os.path.join(SWITCH_BIOS, "firmware"))):
        path = os.path.join(EDEN_DATA, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        if os.path.isdir(path) and not os.path.islink(path) and not os.listdir(path):
            os.rmdir(path)
        if os.path.lexists(path) and not os.path.islink(path):
            print("duodeck-emu: %s holds Eden's own files; leaving it, so %s is not used there" % (path, target),
                  file=sys.stderr)
        link(target, path)


def workdir(emu, game=None):
    if emu == "drastic":
        return DRASTIC_HOME
    return os.path.dirname(game["path"]) if game else HOME


def request_gpu_clock(emu):
    """duodeck-gpu-clock keeps the GPU at its highest clock while this process, the emulator after exec, runs."""
    if emulator(emu).get("gpu_clock") != "high":
        return
    try:
        open(os.path.join(GPU_CLOCK, str(os.getpid())), "w").close()
    except OSError:
        pass


def host_vulkan(exe):
    """sharun AppImages load their bundled Mesa, which lacks the Panfrost fixes and offers only Vulkan 1.0 here. Its
    ICD files give no driver path, so a folder of links to the system drivers on SHARUN_EXTRA_LIBRARY_PATH makes it
    use them."""
    if not os.path.exists(os.path.join(os.path.dirname(exe), "sharun")):
        return {}
    os.makedirs(HOST_VULKAN, exist_ok=True)
    for name in os.listdir(SYSTEM_LIB):
        if name.startswith("libvulkan_") and name.endswith(".so"):
            link(os.path.join(SYSTEM_LIB, name), os.path.join(HOST_VULKAN, name))
    return {"SHARUN_EXTRA_LIBRARY_PATH": HOST_VULKAN}


def exec_emulator(emu, game=None):
    seed(emu)
    migrate(emu)
    argv, env = command(emu, game)
    env.update(host_vulkan(argv[0]))
    if emu == "drastic":
        drastic_home(argv[0], game)
    elif emu == "eden":
        eden_home()
    request_gpu_clock(emu)
    os.environ.pop("LD_PRELOAD", None)
    os.environ.pop("LD_LIBRARY_PATH", None)
    os.environ.update(env)
    try:
        os.chdir(workdir(emu, game))
    except OSError:
        pass
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)
    os.execv(argv[0], argv)


def as_steam_user():
    """Files belong to the steam user; root is switched to it so the store never gets root-owned files."""
    if os.getuid() != 0 or os.environ.get("DUODECK_EMULATORS_AS_ROOT"):
        return
    import pwd
    try:
        pw = pwd.getpwnam("steam")
    except KeyError:
        return
    os.environ.update(HOME=pw.pw_dir, USER="steam", LOGNAME="steam")
    os.initgroups("steam", pw.pw_gid)
    os.setgid(pw.pw_gid)
    os.setuid(pw.pw_uid)
    os.execv(sys.executable, [sys.executable, "-I"] + sys.argv)


def error_code(e):
    return "no_space" if getattr(e, "errno", None) == errno.ENOSPC else "io"
