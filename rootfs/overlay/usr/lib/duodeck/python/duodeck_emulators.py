# SPDX-License-Identifier: GPL-3.0-or-later
"""Emulators for DuoDeck: which builds are installed, where they come from, how they start and where the games are.

Used by duodeck-emulators (install, update, roll back), duodeck-emu (starts an emulator or a game) and
duodeck-ports-sync (Steam shortcuts). Everything a user installs lives in ~/.local/share/duodeck/emulators of the
steam user; builds that come with DuoDeck are the system packages or /usr/lib/duodeck/emulators. docs/emulators.md."""
import contextlib
import errno
import fcntl
import hashlib
import json
import os
import re
import shutil
import signal
import subprocess
import sys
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
RESERVE = 512 << 20
GITHUB_TTL = 6 * 3600
USER_AGENT = "duodeck-emulators/1"
SMOKE_TIMEOUT = 20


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
    return [int(p) if p.isdigit() else p for p in re.split(r"[.\-+_]", text or "") if p]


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
    data.setdefault("system_emulator", {})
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
    out.sort(key=lambda b: version_key(b["upstream_version"]), reverse=True)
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
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": accept or "*/*"})
    return urllib.request.urlopen(req, timeout=timeout)


def github_releases(repo, refresh=False):
    cache = os.path.join(ROOT, "cache", "github-%s.json" % repo.replace("/", "_"))
    data = read_json(cache)
    if data and not refresh and time.time() - data.get("fetched", 0) < GITHUB_TTL:
        return data["releases"]
    try:
        with http_get("https://api.github.com/repos/%s/releases?per_page=20" % repo,
                      "application/vnd.github+json") as r:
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
    write_json(cache, {"fetched": time.time(), "releases": keep})
    return keep


def available(emu=None, refresh=False):
    emus = [emu] if emu else list(catalog()["emulators"])
    out = []
    for e in emus:
        spec = emulator(e)
        have = {b["version"] for b in store_builds(e)}
        builtin = builtin_build(e)
        for src in spec.get("sources", []):
            if src["type"] != "github":
                continue
            pattern = re.compile(src["asset"])
            for rel in github_releases(src["repo"], refresh):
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
                                "published": rel["published"], "tag": rel["tag"], "repo": src["repo"],
                                "installed": upstream in have,
                                "builtin": bool(builtin and builtin["upstream_version"] == upstream)})
                    break
    out.sort(key=lambda x: (x["emulator"], version_key(x["upstream_version"])), reverse=True)
    return out


def pick_entry(emu, version, entries):
    entries = [e for e in entries if e["emulator"] == emu]
    if version in ("stable", "latest"):
        ok = [e for e in entries if e.get("sha256")]
        if not ok:
            raise Failure("not_available", "no verified release of %s is available" % emu)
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
    h = hashlib.sha256()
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
                done += len(chunk)
                progress.update("download", done, total)
    except (urllib.error.URLError, OSError) as e:
        try:
            os.unlink(part)
        except OSError:
            pass
        raise Failure("network", "download of %s failed: %s" % (entry["url"], e))
    progress.update("download", done, total, force=True)
    if h.hexdigest() != entry["sha256"]:
        os.unlink(part)
        raise Failure("checksum", "%s does not match its published sha256" % name)
    os.replace(part, path)
    return path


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


def unpack(archive, fmt, staging, progress):
    """Unpacks a release into staging/app. AppImages are unpacked with their own runtime, so no FUSE is needed
    at start and the emulator starts without mounting anything."""
    progress.update("unpack", force=True)
    work = os.path.join(staging, "work")
    os.makedirs(work)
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
    else:
        raise Failure("bad_archive", "unknown format %s" % fmt)
    os.chmod(image, 0o755)
    p = subprocess.run([image, "--appimage-extract"], cwd=work, env=clean_env({"APPIMAGE_EXTRACT_AND_RUN": ""}),
                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=600)
    root = os.path.join(work, "squashfs-root")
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
                     "format": src["format"], "sha256": sha256, "name": "%s %s" % (src["name"], m.group(1))}
        else:
            entry = pick_entry(emu, version, available(emu))
        if not entry.get("sha256"):
            raise Failure("unverified", "%s has no published sha256; refusing it" % entry["name"])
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
            unpack(archive, entry["format"], staging, progress)
            remove_tree(os.path.join(staging, "download"))
            progress.update("test", force=True)
            smoke_out = None if system else smoke(emu, os.path.join(staging, "app"))
            info = {"version": entry["version"], "upstream_version": entry["upstream_version"], "source": entry["source"],
                    "name": entry["name"], "sha256": entry["sha256"], "installed": time.time(),
                    "url": entry.get("url"), "smoke": smoke_out, "size": tree_size(staging)}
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


def _mkdirs(path):
    os.makedirs(path, exist_ok=True)
    return path


def use(emu, version):
    """Makes a build current. The previous current build becomes the rollback target; older store builds go."""
    b = find_build(emu, version)
    if not b:
        raise Failure("not_installed", "%s %s is not installed" % (emu, version))
    with Lock(".select.lock", wait=10):
        st = state()
        old = current_build(emu)
        if old and old["version"] != version:
            st["previous"][emu] = old["version"]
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


def updates(auto=False):
    out = []
    conf = settings()
    for emu, spec in catalog()["emulators"].items():
        if not spec.get("sources") or (auto and not conf["auto_update"].get(emu)):
            continue
        try:
            newest = pick_entry(emu, "stable", available(emu))
        except Failure:
            continue
        cur = current_build(emu)
        if cur and version_key(cur["upstream_version"]) >= version_key(newest["upstream_version"]):
            continue
        item = {"emulator": emu, "version": newest["version"], "name": newest["name"],
                "current": cur and cur["version"]}
        if auto:
            if running(emu):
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
    m = re.match(r"(auto_update)\.([a-z0-9]+)$", key) or re.match(r"(system_emulator)\.([a-z0-9]+)$", key)
    if not m:
        raise Failure("bad_key", "keys: auto_update.EMULATOR, system_emulator.SYSTEM")
    table, name = m.groups()
    if table == "auto_update":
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


def pid_alive(pid):
    try:
        os.kill(int(pid), 0)
        return True
    except (OSError, TypeError, ValueError):
        return False


def public(b):
    return b and {k: b.get(k) for k in ("version", "upstream_version", "builtin", "source", "name", "installed", "size")}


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
                "experimental": bool(spec.get("experimental")), "updatable": bool(spec.get("sources")),
                "systems": [s for s, v in systems().items() if system_emulator(s) == emu], "latest": None}
        if spec.get("sources"):
            try:
                e = pick_entry(emu, "stable", available(emu, refresh))
                item["latest"] = {"version": e["version"], "name": e["name"], "size": e.get("size"),
                                  "installed": e["installed"] or e["builtin"],
                                  "newer": not cur or version_key(e["upstream_version"]) > version_key(cur["upstream_version"])}
            except Failure as e:
                item["error"] = {"code": e.code, "message": e.message}
        out.append(item)
    return {"emulators": out, "free_bytes": free_bytes(ROOT), "jobs": jobs(), "roms": ROMS}


# ---------------------------------------------------------------- systems and games

def system_emulator(system):
    return settings()["system_emulator"].get(system) or systems()[system]["emulator"]


def system_of(path):
    """The system a game belongs to: the folder under ~/Emulation/roms it is in."""
    rel = os.path.relpath(os.path.abspath(path), ROMS)
    first = rel.split(os.sep)[0]
    if rel.startswith("..") or first not in systems():
        return None
    return first


def ensure_folders():
    """~/Emulation/roms/<system> for every system, each with a note on the files it takes."""
    made = []
    for name, spec in systems().items():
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
    name = os.path.splitext(name)[0]
    name = re.sub(r"\s*[\(\[][^\)\]]*[\)\]]", "", name).replace("_", " ").strip()
    return name or os.path.basename(path)


# ---------------------------------------------------------------- starting

def seed(emu):
    """Copies the emulator's DuoDeck settings into its config folder the first time, never over a user's file."""
    folder = os.path.join(TEMPLATES, emu)
    if not os.path.isdir(folder):
        return []
    done = []
    for base, _, files in os.walk(folder):
        for name in files:
            src = os.path.join(base, name)
            rel = os.path.relpath(src, folder)
            dst = os.path.join(HOME, rel)
            if os.path.exists(dst):
                continue
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            with open(src, encoding="utf-8") as f:
                text = f.read().replace("@HOME@", HOME).replace("@EMULATION@", EMULATION)
            with open(dst + ".duodeck-tmp", "w", encoding="utf-8") as f:
                f.write(text)
            os.replace(dst + ".duodeck-tmp", dst)
            done.append(dst)
    return done


def command(emu, game=None):
    """argv and extra environment that start an emulator, or a game in it."""
    b = current_build(emu)
    if not b:
        raise Failure("not_installed", "%s is not installed (duodeck-emulators install %s stable)" % (emu, emu))
    exe = b["exe"]
    env = {}
    if emu == "retroarch":
        argv = [exe, "--fullscreen"]
        if game:
            core = os.path.join(LIBRETRO, "%s_libretro.so" % systems()[game["system"]]["core"])
            if not os.path.exists(core):
                raise Failure("not_installed", "the %s core is not installed" % systems()[game["system"]]["core"])
            argv += ["-L", core, game["path"]]
    elif emu == "melonds":
        argv = [exe, "-f"]
        # Qt removes -stylesheet before melonDS reads its arguments; it hides the menu bars, so the bottom
        # screen's window is only the touch screen
        argv += ["-stylesheet", os.path.join(TEMPLATES, "melonds.qss")]
        if game:
            argv.append(game["path"])
        env["QT_QPA_PLATFORM"] = "xcb"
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
    else:
        argv = [exe] + ([game["path"]] if game else [])
    return argv, env


def exec_emulator(emu, game=None):
    seed(emu)
    argv, env = command(emu, game)
    os.environ.pop("LD_PRELOAD", None)
    os.environ.pop("LD_LIBRARY_PATH", None)
    os.environ.update(env)
    try:
        os.chdir(os.path.dirname(game["path"]) if game else HOME)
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
