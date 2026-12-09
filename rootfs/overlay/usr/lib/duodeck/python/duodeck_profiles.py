# SPDX-License-Identifier: GPL-3.0-or-later
# The per-game FEX settings file that Steam's runtime route reads (FEX_APP_CONFIG, and the folder it must live in so the
# container sees it) follows armada-game-launch of armada-os/armada (GPL-2.0-or-later).
"""Per-game profiles for DuoDeck: load, merge, check and render them, and place a profile's files (docs/profiles.md).

Shipped in /usr/share/duodeck/profiles/<appid>.json and, per SoC and device, in <soc>/ and <device>/ below it; the
user's changes in ~/.local/share/duodeck/profiles/<appid>.json (null removes a shipped key). Used by duodeck-components
and the launch hooks (user_settings.py, fex-binfmt, `duodeck-components launch-linux`, `fex-compat-tool`)."""
import fcntl
import fnmatch
import hashlib
import json
import os
import re
import time

SCHEMA = 1
HOME = os.environ.get("HOME") or "/home/steam"
SHIPPED_DIR = os.environ.get("DUODECK_PROFILES_SHIPPED", "/usr/share/duodeck/profiles")
USER_DIR = os.environ.get("DUODECK_PROFILES_DIR", os.path.join(HOME, ".local/share/duodeck/profiles"))
LAUNCH_DIR = os.environ.get("DUODECK_LAUNCHES_DIR", os.path.join(HOME, ".local/share/duodeck/components/launches"))
SESSION_CONF = os.environ.get("DUODECK_SESSION_CONF", "/etc/duodeck/session.conf")
DEVICE_FILE = os.environ.get("DUODECK_DEVICE_FILE", "/etc/duodeck/device")
STEAM = os.environ.get("STEAM_COMPAT_CLIENT_INSTALL_PATH") or os.path.join(HOME, ".local/share/Steam")
COMPONENTS_BIN = os.environ.get("DUODECK_COMPONENTS_BIN", "/usr/local/bin/duodeck-components")
HISTORY = 20
TRASH_KEEP = 20
KINDS = ("proton", "linux-runtime", "native")
FEX_BOOLS = ("tso", "gl_thunks", "glthread", "multiblock", "x87_reduced_precision")
TOP_KEYS = ("schema", "appid", "name", "revision", "route", "components", "fex", "env", "args", "files",
            "resolution", "notes", "evidence", "verified", "disabled", "base_revision")
# Set by the hooks themselves; a profile value would break the launch
BLOCKED_ENV = ("PATH", "HOME", "LD_PRELOAD", "LD_LIBRARY_PATH", "FEX_APP_CONFIG", "STEAM_COMPAT_DATA_PATH",
               "STEAM_COMPAT_CLIENT_INSTALL_PATH")
HOST_THUNKS = "/usr/lib/duodeck/fex/HostThunks"
HOST_PREFIXES = ("/usr/share/duodeck/", "/usr/lib/duodeck/")
SAVE_NAMES = ("save", "saves")
SAVE_GLOBS = ("*.sav", "*.save")
NO_GO = ("userdata", "compatdata", "steamapps", ".git")
# Source games stop at 512 characters of command line; about 450 leaves room for Steam's own words
COMMAND_LIMIT = 450


class ProfileError(Exception):
    def __init__(self, code, message):
        super().__init__(message)
        self.code, self.message = code, message


# ---------------------------------------------------------------- small helpers

def read_json(path, default=None):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = "%s.%d.tmp" % (path, os.getpid())
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=1, sort_keys=True)
        f.write("\n")
    os.replace(tmp, path)


def write_bytes(path, data, mode=0o644):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = "%s.%d.tmp" % (path, os.getpid())
    with open(tmp, "wb") as f:
        f.write(data)
    os.chmod(tmp, mode)
    os.replace(tmp, path)


class file_lock:
    """flock on a file next to the data it guards; waits up to `wait` seconds, then raises ProfileError("busy")."""

    def __init__(self, path, wait=10):
        self.path, self.wait = path, wait

    def __enter__(self):
        os.makedirs(os.path.dirname(self.path), exist_ok=True)
        self.fd = os.open(self.path, os.O_RDWR | os.O_CREAT, 0o644)
        deadline = time.time() + self.wait
        while True:
            try:
                fcntl.flock(self.fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                return self
            except OSError:
                if time.time() >= deadline:
                    os.close(self.fd)
                    raise ProfileError("busy", "another profile change is running")
                time.sleep(0.1)

    def __exit__(self, *exc):
        os.close(self.fd)


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def host_path(path):
    """Steam's container shows the host's /usr at /run/host/usr."""
    if path.startswith(HOST_PREFIXES) and not os.path.exists(path) and os.path.exists("/run/host" + path):
        return "/run/host" + path
    return path


def valid_appid(appid):
    return isinstance(appid, (str, int)) and re.fullmatch(r"[0-9]{1,10}", str(appid)) is not None


def session_conf(path=None):
    """KEY=VALUE lines of session.conf (shell assignments, optionally quoted)."""
    out = {}
    try:
        with open(host_path(path or SESSION_CONF), encoding="utf-8", errors="replace") as f:
            for line in f:
                m = re.match(r"\s*([A-Za-z_][A-Za-z0-9_]*)=(.*?)\s*$", line)
                if not m:
                    continue
                value = m.group(2)
                if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
                    value = value[1:-1]
                elif " #" in value:
                    value = value.split(" #", 1)[0].rstrip()
                out[m.group(1)] = value
    except OSError:
        pass
    return out


# ---------------------------------------------------------------- layers

def device_identity():
    """{"device", "soc"} of this image (/etc/duodeck/device); DUODECK_DEVICE and DUODECK_SOC override it."""
    found = session_conf(DEVICE_FILE)
    return {"device": os.environ.get("DUODECK_DEVICE") or found.get("DEVICE", ""),
            "soc": os.environ.get("DUODECK_SOC") or found.get("SOC", "")}


def layer_dirs(shipped_dir=None):
    """[(scope, folder)] of the shipped layers, lowest first. A name that is not a plain folder name is skipped."""
    base = host_path(shipped_dir or SHIPPED_DIR)
    ident = device_identity()
    out = [("common", base)]
    for scope in ("soc", "device"):
        name = ident[scope]
        if name and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", name) and name != "files":
            out.append((scope, os.path.join(base, name)))
    return out


def user_path(appid, user_dir=None):
    return os.path.join(user_dir or USER_DIR, "%s.json" % appid)


def merge(base, over):
    """`over` on top of `base`: objects merge key by key, null removes a key, anything else replaces."""
    out = dict(base)
    for key, value in over.items():
        if value is None:
            out.pop(key, None)
        elif isinstance(value, dict) and isinstance(out.get(key), dict):
            out[key] = merge(out[key], value)
        elif isinstance(value, dict):
            out[key] = merge({}, value)
        else:
            out[key] = value
    return out


def file_layer(path, kind):
    """{"from", "revision", "sha256", "data"} of a profile file, or None when there is none."""
    try:
        with open(path, "rb") as f:
            raw = f.read()
    except OSError:
        return None
    try:
        data = json.loads(raw.decode("utf-8"))
        if not isinstance(data, dict):
            raise ValueError("not an object")
    except ValueError as e:
        return {"from": kind, "sha256": sha256_bytes(raw), "data": None, "error": "unreadable: %s" % e}
    return {"from": kind, "revision": data.get("revision"), "sha256": sha256_bytes(raw), "data": data}


def shipped_layers(appid, shipped_dir=None):
    """The shipped files of an app that exist, lowest first, each with "scope" common, soc or device."""
    out = []
    for scope, folder in layer_dirs(shipped_dir):
        layer = file_layer(os.path.join(folder, "%s.json" % appid), "shipped")
        if layer is not None:
            out.append(dict(layer, scope=scope))
    return out


def shipped_data(appid, shipped_dir=None):
    merged = {}
    for layer in shipped_layers(appid, shipped_dir):
        if layer["data"] is not None:
            merged = merge(merged, layer["data"])
    return merged


def load(appid, shipped_dir=None, user_dir=None):
    """The profile of an app: {"appid", "layers", "profile" (merged), "disabled", "errors"}.
    profile is None when no layer exists."""
    appid = str(appid)
    if not valid_appid(appid):
        raise ProfileError("bad_appid", "%r is not a Steam app ID" % appid)
    layers, errors = shipped_layers(appid, shipped_dir), []
    user = file_layer(user_path(appid, user_dir), "user")
    if user is not None:
        layers.append(user)
    for layer in layers:
        if layer["data"] is None:
            errors.append("%s profile %s" % (" ".join(filter(None, (layer["from"], layer.get("scope")))), layer["error"]))
    usable = [layer for layer in layers if layer["data"] is not None]
    if not usable:
        return {"appid": appid, "layers": layers, "profile": None, "disabled": False, "errors": errors}
    merged = {}
    for layer in usable:
        merged = merge(merged, layer["data"])
    merged.pop("base_revision", None)
    merged["appid"] = int(appid)
    return {"appid": appid, "layers": layers, "profile": merged, "disabled": bool(merged.get("disabled")),
            "errors": errors}


def layer_summary(layers):
    out = []
    for layer in layers:
        item = {"from": layer["from"], "sha256": layer["sha256"]}
        if layer.get("scope"):
            item["scope"] = layer["scope"]
        if layer.get("revision") is not None:
            item["revision"] = layer["revision"]
        out.append(item)
    return out


def user_layer(appid, user_dir=None):
    return (file_layer(user_path(appid, user_dir), "user") or {}).get("data") or {}


def profiled_appids(shipped_dir=None, user_dir=None):
    ids = set()
    for folder in [f for _, f in layer_dirs(shipped_dir)] + [user_dir or USER_DIR]:
        try:
            names = os.listdir(folder)
        except OSError:
            continue
        ids.update(n[:-5] for n in names if n.endswith(".json") and valid_appid(n[:-5]))
    return sorted(ids, key=int)


def flatten(data, prefix=""):
    out = {}
    for key, value in data.items():
        path = prefix + key
        if isinstance(value, dict) and value:
            out.update(flatten(value, path + "."))
        elif not (isinstance(value, dict) and not value):
            out[path] = value
    return out


def prune(data):
    out = {}
    for key, value in data.items():
        if isinstance(value, dict):
            value = prune(value)
            if not value:
                continue
        out[key] = value
    return out


def save_user(appid, data, user_dir=None):
    """Writes the user layer; no file at all when it holds nothing. Returns the path, or None when it was removed."""
    appid = str(appid)
    path = user_path(appid, user_dir)
    existing = file_layer(path, "user")
    if existing is not None and existing["data"] is None:
        raise ProfileError("bad_profile", "%s is %s; `profile reset %s` moves it to .trash" %
                           (path, existing["error"], appid))
    data = prune({k: v for k, v in data.items() if k not in ("schema", "appid", "base_revision")})
    if not data:
        try:
            os.unlink(path)
        except OSError:
            pass
        return None
    write_json(path, dict(data, schema=SCHEMA, appid=int(appid)))
    return path


def trash(path):
    folder = os.path.join(os.path.dirname(path), ".trash")
    os.makedirs(folder, exist_ok=True)
    name = os.path.basename(path)[:-5]
    stamp = "%s%06d" % (time.strftime("%Y%m%dT%H%M%S"), time.time_ns() // 1000 % 1000000)
    dest, n = os.path.join(folder, "%s.%s.json" % (name, stamp)), 0
    while os.path.exists(dest):
        n += 1
        dest = os.path.join(folder, "%s.%s.%d.json" % (name, stamp, n))
    os.replace(path, dest)
    for old in sorted(f for f in os.listdir(folder) if f.startswith(name + ".") and f.endswith(".json"))[:-TRASH_KEEP]:
        try:
            os.unlink(os.path.join(folder, old))
        except OSError:
            pass
    return dest


# ---------------------------------------------------------------- checks

def safe_relative(path):
    if not isinstance(path, str) or not path or "\0" in path or path.startswith("/"):
        return False
    return all(part not in ("", ".", "..") for part in path.split("/"))


def forbidden_target(rel):
    """Why a relative path may never be written, or None: saves, Steam's own folders."""
    parts = rel.split("/")
    low = [p.lower() for p in parts]
    if low[0] in NO_GO or any(p in SAVE_NAMES for p in low[:-1]) or low[-1] in SAVE_NAMES:
        return "a save or Steam folder"
    if any(fnmatch.fnmatch(low[-1], g) for g in SAVE_GLOBS):
        return "a save file"
    return None


def check(profile):
    errors, warnings = [], []
    if not isinstance(profile, dict):
        return ["profile is not an object"], warnings
    for key in profile:
        if key not in TOP_KEYS:
            warnings.append("unknown key %r" % key)
    if profile.get("schema") != SCHEMA:
        errors.append("schema must be %d" % SCHEMA)
    if not valid_appid(profile.get("appid")):
        errors.append("appid must be a number")
    route = profile.get("route") or {}
    if not isinstance(route, dict):
        errors.append("route must be an object")
    else:
        if route.get("kind") not in KINDS and route.get("kind") is not None:
            errors.append("route.kind is one of %s" % ", ".join(KINDS))
        if route.get("steam_tool") is not None and not isinstance(route.get("steam_tool"), str):
            errors.append("route.steam_tool must be a string")
    comps = profile.get("components") or {}
    if not isinstance(comps, dict) or not all(isinstance(k, str) and isinstance(v, str) for k, v in comps.items()):
        errors.append("components maps a kind to a version")
    fex = profile.get("fex") or {}
    if not isinstance(fex, dict):
        errors.append("fex must be an object")
    else:
        for key, value in fex.items():
            if key not in FEX_BOOLS:
                errors.append("unknown fex key %r (known: %s)" % (key, ", ".join(FEX_BOOLS)))
            elif value is not None and not isinstance(value, bool):
                errors.append("fex.%s must be true or false" % key)
        if fex.get("gl_thunks") and route.get("kind") == "proton":
            warnings.append("fex.gl_thunks has no effect under Proton")
    env = profile.get("env") or {}
    if not isinstance(env, dict):
        errors.append("env must be an object")
    else:
        for name, value in env.items():
            if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name):
                errors.append("env name %r is not a variable name" % (name,))
            elif name in BLOCKED_ENV:
                errors.append("env.%s cannot be set by a profile" % name)
            elif not isinstance(value, str) or any(c in value for c in "\0\n\r"):
                errors.append("env.%s must be a one-line string" % name)
    args = profile.get("args") or {}
    if not isinstance(args, dict):
        errors.append("args must be an object")
    else:
        add = args.get("add") or []
        if not isinstance(add, list) or not all(isinstance(a, str) and not any(c in a for c in "\0\n\r") for a in add):
            errors.append("args.add must be a list of one-line strings")
        elif sum(len(a) + 1 for a in add) > COMMAND_LIMIT:
            warnings.append("args.add is %d characters; Source games stop at 512 for the whole command line" %
                            sum(len(a) + 1 for a in add))
        exe = args.get("exe")
        if exe is not None and (not isinstance(exe, str) or any(c in exe for c in "\0\n\r")):
            errors.append("args.exe must be a one-line string")
    files = profile.get("files") or []
    if not isinstance(files, list):
        errors.append("files must be a list")
    else:
        for item in files:
            if not isinstance(item, dict) or not safe_relative(item.get("path")) or \
                    not safe_relative(item.get("source")):
                errors.append("files entries need relative path and source: %r" % (item,))
                continue
            why = forbidden_target(item["path"])
            if why:
                errors.append("files: %s is %s" % (item["path"], why))
    res = profile.get("resolution")
    if res is not None and not (isinstance(res, str) and re.fullmatch(r"[0-9]{3,5}x[0-9]{3,5}", res)):
        errors.append("resolution is WIDTHxHEIGHT")
    return errors, warnings


def command_chars(profile):
    add = (profile.get("args") or {}).get("add") or []
    return sum(len(a) + 1 for a in add)


# ---------------------------------------------------------------- what a profile turns into

def fex_plan(fex, route):
    """Settings of the fex block for one route: {"env": {...}, "app_config": {...}, "ignored": [...]}.
    The runtime route reads FEX's settings from a per-game app config file. Without one, the FEX tool writes its own
    from the defaults duodeck-steam gives it (OpenGL pass-through, multiblock, Mesa's GL thread)."""
    env, config, thunks, ignored = {}, {}, {}, []
    if fex.get("tso") is not None:
        env["FEX_TSOENABLED"] = "1" if fex["tso"] else "0"
    if fex.get("x87_reduced_precision") is not None:
        env["FEX_X87REDUCEDPRECISION"] = "1" if fex["x87_reduced_precision"] else "0"
    if route == "native":
        if fex.get("gl_thunks") is not None:
            env["DUODECK_FEX_GL"] = "1" if fex["gl_thunks"] else "0"
        if fex.get("glthread") is not None:
            env["DUODECK_FEX_GLTHREAD"] = "1" if fex["glthread"] else "0"
        if fex.get("multiblock") is not None:
            env["FEX_MULTIBLOCK"] = "1" if fex["multiblock"] else "0"
    elif route == "linux-runtime":
        if fex.get("multiblock") is not None:
            config["Multiblock"] = "1" if fex["multiblock"] else "0"
        if fex.get("gl_thunks") is not None:
            thunks["GL"] = "1" if fex["gl_thunks"] else "0"
        if fex.get("glthread") is not None:
            env["mesa_glthread"] = "true" if fex["glthread"] else "false"
        if config or thunks:
            # this file replaces the one the FEX tool would write, so the defaults of duodeck-steam go in it too
            config.setdefault("Multiblock", "1")
            thunks.setdefault("GL", "1")
    else:
        if fex.get("multiblock") is not None:
            env["FEX_MULTIBLOCK"] = "1" if fex["multiblock"] else "0"
        if fex.get("gl_thunks"):
            ignored.append("fex.gl_thunks (no OpenGL pass-through under Proton)")
        if fex.get("glthread"):
            env["mesa_glthread"] = "true"
    app = {}
    if config:
        app["Config"] = config
    if thunks:
        app["ThunksDB"] = thunks
    return {"env": env, "app_config": app, "ignored": ignored}


def resolve(profile, route, environ, session=None, user_data=None):
    """What the profile adds to a launch whose environment is `environ`.

    A profile variable goes in when the variable is unset or equals session.conf's value; otherwise a launch option set
    it, its value stays and the result says so. Returns {"env": {name: {"value", "from"[, "profile_value"]}},
    "app_config", "args_add", "ignored", "kept"}."""
    session = session if session is not None else {}
    user_data = user_data or {}
    wanted, origin = {}, {}
    plan = fex_plan(profile.get("fex") or {}, route)
    own_fex = fex_plan(user_data.get("fex") or {}, route)["env"]
    for name, value in plan["env"].items():
        wanted[name], origin[name] = value, "user" if name in own_fex else "shipped"
    own_env = user_data.get("env") or {}
    for name, value in (profile.get("env") or {}).items():
        wanted[name], origin[name] = value, "user" if name in own_env else "shipped"
    out, kept = {}, []
    for name, value in sorted(wanted.items()):
        have = environ.get(name)
        if have in (None, "") or (name in session and have == session[name]) or have == value:
            out[name] = {"value": value, "from": origin[name]}
        else:
            out[name] = {"value": have, "from": "launch_options", "profile_value": value}
            kept.append(name)
    args = profile.get("args") or {}
    return {"env": out, "app_config": plan["app_config"], "args_add": list(args.get("add") or []),
            "ignored": plan["ignored"], "kept": kept}


def disabled_by_env(environ, session=None):
    """The two emergency switches: DUODECK_PROFILE=0 in the launch options, DUODECK_PROFILES=0 in session.conf."""
    if environ.get("DUODECK_PROFILE") == "0":
        return "launch option DUODECK_PROFILE=0"
    sess = session if session is not None else session_conf()
    if environ.get("DUODECK_PROFILES", sess.get("DUODECK_PROFILES")) == "0":
        return "DUODECK_PROFILES=0"
    return None


def insert_args(argv, exe, add):
    """argv with `add` right after the game's executable (the first word whose base name is `exe`, any case, a
    backslash path too); at the end when the profile names no executable. Unchanged when the executable is not found."""
    if not add:
        return list(argv), False
    if not exe:
        return list(argv) + list(add), True
    want = exe.lower()
    for i, word in enumerate(argv):
        if word.replace("\\", "/").rsplit("/", 1)[-1].lower() == want:
            return list(argv[:i + 1]) + list(add) + list(argv[i + 1:]), True
    return list(argv), False


# ---------------------------------------------------------------- the FEX app config of the runtime route

def app_config_path(compat_data_path):
    """Inside the compat data folder, which Steam's container always shows: FEX skips a config it cannot see."""
    return os.path.join(compat_data_path, "fex-emu", "duodeck-app-config.json")


def write_app_config(compat_data_path, app_config):
    path = app_config_path(compat_data_path)
    write_json(path, app_config)
    return path


# ---------------------------------------------------------------- placing a profile's files

def install_dir(appid, steam=None):
    steam = steam or STEAM
    folders = [os.path.join(steam, "steamapps")]
    try:
        with open(os.path.join(steam, "steamapps", "libraryfolders.vdf"), encoding="utf-8", errors="replace") as f:
            text = f.read()
        for path in re.findall(r'"path"\s+"([^"]+)"', text):
            apps = os.path.join(path.replace("\\\\", "\\"), "steamapps")
            if apps not in folders:
                folders.append(apps)
    except OSError:
        pass
    for apps in folders:
        try:
            with open(os.path.join(apps, "appmanifest_%s.acf" % appid), encoding="utf-8", errors="replace") as f:
                m = re.search(r'"installdir"\s+"([^"]+)"', f.read())
        except OSError:
            continue
        if m:
            path = os.path.join(apps, "common", m.group(1))
            if os.path.isdir(path):
                return path
    return None


def remote_paths(appid, steam=None):
    """Names Steam Cloud tracks for the app, from userdata/*/<appid>/remotecache.vdf (lower case, '/' separators)."""
    steam = steam or STEAM
    out = set()
    base = os.path.join(steam, "userdata")
    try:
        accounts = os.listdir(base)
    except OSError:
        return out
    for account in accounts:
        try:
            with open(os.path.join(base, account, str(appid), "remotecache.vdf"), encoding="utf-8",
                      errors="replace") as f:
                text = f.read()
        except OSError:
            continue
        # file entries are blocks named by their path
        for name in re.findall(r'^\s*"([^"]+)"\s*$', text, re.M):
            if name != str(appid):
                out.add(name.replace("\\", "/").lower())
    return out


def placed_db():
    return read_json(os.path.join(USER_DIR, ".placed.json"), {}) or {}


def save_placed_db(db):
    write_json(os.path.join(USER_DIR, ".placed.json"), db)


def source_file(source):
    """A profile file's contents: the user's profiles/files first, then the shipped ones, device before SoC."""
    bases = [os.path.join(USER_DIR, "files")]
    bases += [os.path.join(folder, "files") for _, folder in reversed(layer_dirs())]
    for base in bases:
        path = os.path.join(base, source)
        if os.path.isfile(path) and not os.path.islink(path):
            return path
    return None


def guard(appid, root, rel, steam=None):
    if not safe_relative(rel):
        return None, "not a plain relative path"
    why = forbidden_target(rel)
    if why:
        return None, "is " + why
    if not root or not os.path.isdir(root):
        return None, "the game's folder was not found"
    real_root = os.path.realpath(root)
    target = os.path.join(root, *rel.split("/"))
    here = root
    for part in rel.split("/")[:-1]:
        here = os.path.join(here, part)
        if os.path.islink(here):
            return None, "a folder on the way is a link"
        if not os.path.exists(here):
            break
    if os.path.islink(target):
        return None, "the target is a link"
    real_parent = os.path.realpath(os.path.dirname(target))
    if real_parent != real_root and not real_parent.startswith(real_root + os.sep):
        return None, "leaves the game's folder"
    # Steam Cloud's remotecache.vdf only lists files it has already synced; a path it has not seen yet passes
    tracked = remote_paths(appid, steam)
    low = rel.lower()
    if any(low == t or low.endswith("/" + t) or t.endswith("/" + low) for t in tracked):
        return None, "is tracked by Steam Cloud"
    return target, None


def place_files(appid, profile, root=None, steam=None, dry_run=False):
    """Puts the profile's files into the game's folder. Returns {path: "placed"|"unchanged"|"refused: why"|"missing source"}.
    A file DuoDeck did not create is never overwritten, and one that already holds the same bytes is left alone and
    not recorded, so `remove_placed` never deletes it."""
    if dry_run:
        return _place_files(appid, profile, root, steam, True)
    with file_lock(os.path.join(USER_DIR, ".placed.lock")):
        return _place_files(appid, profile, root, steam, False)


def _place_files(appid, profile, root, steam, dry_run):
    appid = str(appid)
    root = root or install_dir(appid, steam)
    db = placed_db()
    mine = db.setdefault(appid, {})
    result = {}
    for item in profile.get("files") or []:
        rel, source = item.get("path"), item.get("source")
        target, why = guard(appid, root, rel, steam)
        if why:
            result[str(rel)] = "refused: " + why
            continue
        src = source_file(source) if safe_relative(source) else None
        if not src:
            result[rel] = "missing source %s" % source
            continue
        with open(src, "rb") as f:
            data = f.read()
        want = sha256_bytes(data)
        have = sha256_file(target) if os.path.isfile(target) else None
        if have == want:
            result[rel] = "unchanged"
            if rel in mine:
                mine[rel] = want
        elif have is not None and mine.get(rel) != have:
            result[rel] = "refused: %s has changes DuoDeck did not make" % rel
        elif dry_run:
            result[rel] = "would place"
        else:
            write_bytes(target, data)
            mine[rel] = want
            result[rel] = "placed"
    if not dry_run and mine:
        save_placed_db(db)
    return result


def remove_placed(appid, root=None, steam=None):
    appid = str(appid)
    root = root or install_dir(appid, steam)
    with file_lock(os.path.join(USER_DIR, ".placed.lock")):
        db = placed_db()
        mine = db.get(appid, {})
        result = {}
        for rel, want in sorted(mine.items()):
            target, why = guard(appid, root, rel, steam)
            if why:
                result[rel] = "kept: " + why
            elif not os.path.isfile(target):
                result[rel] = "removed"
            elif sha256_file(target) != want:
                result[rel] = "kept: changed since DuoDeck placed it"
                continue
            else:
                os.unlink(target)
                result[rel] = "removed"
            mine.pop(rel, None)
        if not mine:
            db.pop(appid, None)
        save_placed_db(db)
    return result


# ---------------------------------------------------------------- rendered files for the shell hooks

def rendered_dir():
    return os.path.join(USER_DIR, ".rendered")


def render(appid, environ=None, shipped_dir=None, user_dir=None):
    """Writes profiles/.rendered/<appid>.env (read by fex-binfmt) and .json. Returns the path written, or None."""
    appid = str(appid)
    loaded = load(appid, shipped_dir, user_dir)
    base = os.path.join(rendered_dir(), appid)
    profile = loaded["profile"]
    errors = check(profile)[0] if profile else ["no profile"]
    if not profile or loaded["disabled"] or errors:
        for ext in (".env", ".json"):
            try:
                os.unlink(base + ext)
            except OSError:
                pass
        return None
    session = session_conf()
    plan = resolve(profile, "native", environ or {}, session, user_layer(appid, user_dir))
    ident = device_identity()
    lines = ["device %s" % ident["device"]] if ident["device"] else []
    for name, item in plan["env"].items():
        if name in session:
            lines.append("session %s %s" % (name, session[name]))
        lines.append("set %s %s" % (name, item["value"]))
    if profile.get("resolution"):
        lines.append("resolution %s" % profile["resolution"])
    exe = (profile.get("args") or {}).get("exe")
    if exe and plan["args_add"]:
        lines.append("exe %s" % exe)
        lines.extend("arg %s" % a for a in plan["args_add"])
    os.makedirs(rendered_dir(), exist_ok=True)
    with open(base + ".env.tmp", "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + ("\n" if lines else ""))
    os.replace(base + ".env.tmp", base + ".env")
    write_json(base + ".json", {"profile": profile, "device": ident["device"], "layers": layer_summary(loaded["layers"])})
    return base + ".env"


def render_all():
    keep = set()
    for appid in profiled_appids():
        if render(appid):
            keep.add(appid)
    try:
        names = os.listdir(rendered_dir())
    except OSError:
        return sorted(keep, key=int)
    for name in names:
        if name.split(".")[0] not in keep and not name.endswith(".tmp"):
            try:
                os.unlink(os.path.join(rendered_dir(), name))
            except OSError:
                pass
    return sorted(keep, key=int)


# ---------------------------------------------------------------- Steam's own FEX tool

def fex_tool_profile(argv):
    """Called by `fex-compat-tool` (duodeck-steam puts the call in it) with its sys.argv. Returns its new arguments:
    a profiled game's, from duodeck-components; anything else's as they were."""
    if len(argv) < 3 or argv[1] not in ("run", "waitforexitandrun") or os.environ.get("DUODECK_PROFILE_APPLIED"):
        return argv[1:]
    appid = next((os.environ[k] for k in ("SteamAppId", "STEAM_COMPAT_APP_ID", "SteamGameId")
                  if os.environ.get(k, "").isdigit() and os.environ[k] != "0"), "")
    if appid not in profiled_appids():
        return argv[1:]
    from importlib.machinery import SourceFileLoader
    from importlib.util import module_from_spec, spec_from_loader
    loader = SourceFileLoader("duodeck_components", COMPONENTS_BIN)
    module = module_from_spec(spec_from_loader("duodeck_components", loader))
    loader.exec_module(module)
    return module.fex_tool_profile_hook(os.path.abspath(argv[0]), list(argv[1:]))


# ---------------------------------------------------------------- launch records

def record_launch(appid, record):
    appid = str(appid or "unknown")
    write_json(os.path.join(LAUNCH_DIR, "%s.json" % appid), record)
    history = os.path.join(LAUNCH_DIR, "%s.history.jsonl" % appid)
    try:
        with open(history, encoding="utf-8") as f:
            lines = f.read().splitlines()
    except OSError:
        lines = []
    lines.append(json.dumps(record, sort_keys=True))
    with open(history + ".tmp", "w", encoding="utf-8") as f:
        f.write("\n".join(lines[-HISTORY:]) + "\n")
    os.replace(history + ".tmp", history)


def now():
    return time.strftime("%Y-%m-%dT%H:%M:%S")
