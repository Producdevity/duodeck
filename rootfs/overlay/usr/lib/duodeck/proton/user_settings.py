# SPDX-License-Identifier: GPL-3.0-or-later
# duodeck-proton-user-settings
# duodeck-steam copies this file into each Proton install as user_settings.py, which Proton imports at start-up,
# before it sets up the game's prefix. It does six things.
#
# 1. Direct3D 10 and 11 through DXVK-Sarek, unless DUODECK_D3D11=wined3d (docs/games.md). WineD3D runs Direct3D 9 on
# this GPU but offers Direct3D 10 and 11 only at feature level 9_3 (shader model 4 needs GLSL 1.50, Panfrost has 1.40),
# which games reject; Sarek runs 10 and 11 but its Direct3D 9 is slower than WineD3D's. Proton picks one layer for the
# whole prefix, so this starts Proton again from a copy of its folder made of symlinks whose DXVK folder holds Sarek's
# d3d11, d3d10core and dxgi: Proton then sets the prefix up for DXVK as usual, d3d9 is switched back to Wine's own, and
# a game gets Sarek or WineD3D by the Direct3D version it loads. Only when PROTON_USE_WINED3D=1 (the session's
# default) is set: duodeck-sarek and DuoDeck tools that pick a layer win. The session sets PROTON_USE_WINED3D=1 for
# every game, so the same value as a launch option changes nothing; DUODECK_D3D11 picks the layer.
#
# 2. The game's DuoDeck profile (docs/profiles.md), applied by duodeck-components' proton_profile_hook.
#
# 3. Before every launch of a Windows game that has install scripts (for example the Visual C++ redistributable),
# Steam runs `proton run iscriptevaluator.exe legacycompat\evaluatorscript_<appid>.vdf`. The evaluator boots Wine,
# finds each step's "has run" registry value already set and exits; on the RG DS that took 15-30 s of each launch.
# This skips that run when every step is a "run process" step whose value is already set in the prefix's
# system.reg. Anything else (a first launch, a new or changed step, another kind of step, a parse error) runs the
# evaluator as before. PROTON_SKIP_DONE_INSTALLSCRIPTS=0 in the environment turns the skip off. duodeck-steam also
# runs this file as a script with Proton's arguments from the runtime's entry point, before the container is set up
# (6-13 s of the run here): exit status 0 means skip, and nothing else in the file runs.
#
# 4. At every start Proton copies Steam's client DLLs and its Direct3D DLLs into the prefix again, about 115 MB. The
# SD card takes 15-25 s to write that back, right while the game starts, and any file write by the game in that time
# waits for an ext4 journal commit stuck behind it: stalls of 1.5-14 s. A copy whose size and modification time match
# its source is left in place, and new copies get the source's modification time.
#
# 5. GE-Proton replaces links in the prefix to builtin DLLs outside its own folder with copies. Started from the copy
# made of symlinks in 1, every link resolves outside it: about 700 MB of copies per prefix. Its original folder counts
# as its own.
#
# 6. While a game runs, Wine saves the registry every 30 s through a fixed temporary file, pfx/savereg.tmp, created
# with O_EXCL and renamed over system.reg or user.reg. A save cut short (the process killed, the power gone) leaves
# that file behind, and from then on every save in that prefix fails: registry changes, such as settings a game keeps
# in user.reg, reach the disk only when wineserver exits cleanly. Such a file older than 5 minutes is removed.
import glob
import os
import shutil
import stat
import sys
import time

user_settings = {}


def _tokens(text):
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c.isspace():
            i += 1
        elif text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif c in "{}":
            yield c
            i += 1
        elif c == '"':
            out, i = [], i + 1
            while i < n and text[i] != '"':
                if text[i] == "\\" and i + 1 < n:
                    i += 1
                    out.append({"n": "\n", "t": "\t"}.get(text[i], text[i]))
                else:
                    out.append(text[i])
                i += 1
            yield ("s", "".join(out))
            i += 1
        else:
            j = i
            while j < n and not text[j].isspace() and text[j] not in '{}"':
                j += 1
            yield ("s", text[i:j])
            i = j


def _parse(text):
    """KeyValues text as nested lists of (lower-case key, value or list)."""
    stack, cur, key = [], [], None
    for tok in _tokens(text):
        if tok == "{":
            if key is None:
                raise ValueError("block without key")
            child = []
            cur.append((key, child))
            stack.append(cur)
            cur, key = child, None
        elif tok == "}":
            if key is not None or not stack:
                raise ValueError("unbalanced")
            cur = stack.pop()
        elif key is None:
            key = tok[1].lower()
        else:
            cur.append((key, tok[1]))
            key = None
    if stack or key is not None:
        raise ValueError("truncated")
    return cur


def _reg_value(reg, key, name):
    """dword value `name` of HKLM `key` in system.reg text (lower-cased), or None."""
    head = "\n[" + key.lower().replace("\\", "\\\\") + "]"
    start = reg.find(head)
    if start < 0:
        return None
    end = reg.find("\n[", start + len(head))
    want = '"' + name.lower().replace("\\", "\\\\").replace('"', '\\"') + '"=dword:'
    for line in reg[start:end if end >= 0 else len(reg)].split("\n"):
        if line.startswith(want):
            return int(line[len(want):].strip(), 16)
    return None


def _done():
    argv = sys.argv
    if len(argv) != 4 or argv[1] != "run" or os.path.basename(argv[2]).lower() != "iscriptevaluator.exe":
        return False
    registry = os.path.join(os.environ["STEAM_COMPAT_DATA_PATH"], "pfx", "system.reg")
    if not os.path.exists(registry):
        return False
    steam = os.environ["STEAM_COMPAT_CLIENT_INSTALL_PATH"]
    script = os.path.join(steam, *argv[3].split("\\"))
    with open(script, encoding="utf-8", errors="strict") as f:
        root = _parse(f.read())
    with open(registry, encoding="utf-8", errors="replace") as f:
        reg = "\n" + f.read().lower()
    if len(root) != 1 or root[0][0] != "evaluatorscript" or not isinstance(root[0][1], list):
        return False
    steps = 0
    for _, entry in root[0][1]:
        if not isinstance(entry, list):
            return False
        fields = dict(entry)
        if fields.get("mode") != "1":
            return False
        blocks = [v for k, v in entry if k == "compat_installscript"]
        if len(blocks) != 1 or not isinstance(blocks[0], list):
            return False
        for section, items in blocks[0]:
            if section != "run process" or not isinstance(items, list):
                return False
            for name, step in items:
                if not isinstance(step, list):
                    return False
                hasrunkey = None
                for k, v in step:
                    if k == "hasrunkey" and isinstance(v, str):
                        hasrunkey = v
                    elif not (k in ("nocleanup", "requirement_os", "description") or k.startswith("process ")):
                        return False
                prefix = "hkey_local_machine\\"
                if not hasrunkey or not hasrunkey.lower().startswith(prefix):
                    return False
                key = hasrunkey[len(prefix):]
                keys = [key]
                if key.lower().startswith("software\\"):
                    keys.append("Software\\Wow6432Node\\" + key[len("software\\"):])
                if not any(_reg_value(reg, k, name) for k in keys):
                    return False
                steps += 1
    return steps > 0


if os.environ.get("PROTON_SKIP_DONE_INSTALLSCRIPTS", "1") != "0":
    try:
        skip = _done()
    except Exception as e:
        sys.stderr.write("duodeck: install script check failed, running the evaluator: %r\n" % (e,))
        skip = False
    if skip:
        sys.stderr.write("duodeck: every install script step has run in this prefix, skipping the evaluator\n")
        sys.exit(0)

if __name__ == "__main__":
    sys.exit(1)


_SAREK = ("/usr/share/duodeck/dxvk-sarek", "/run/host/usr/share/duodeck/dxvk-sarek")
# Sarek's folder -> Proton's DXVK folder of the same architecture
_ARCHES = {"arm64ec": "aarch64-windows", "x32": "i386-windows", "x64": "x86_64-windows"}
_MARK = ".duodeck-d3d11"
# The first process to need a desktop starts explorer.exe and waits at most 10 s for it (win32u get_desktop_window:
# mov w1, #10000; mov w2, wzr; bl NtUserWaitForInputIdle). When explorer misses that, the process keeps no display
# driver ("The explorer process failed to start") and so does a game started meanwhile. Explorer took up to 37 s to
# start on the RG DS with the disk busy, so the copy waits up to 60 s; the wait still ends as soon as explorer is ready.
_EXPLORER_WAIT = (bytes.fromhex("01e28452e2031f2a"), bytes.fromhex("014c9d52e2031f2a"))
# Once a process has terminated, wineserver kills its unix process with SIGKILL if it has not exited 0.5 s later
# (process_sigkill: sigkill_delay > 4999999). With the disk busy, steam.exe's exit took longer while it paged code
# back in, and Proton then exited with 247 after the game had quit normally. The copy allows 4 s (39999999).
_SIGKILL_GRACE = (bytes.fromhex("f5678952" "9509a072" "14f97fd3"), bytes.fromhex("f5478b52" "554ca072" "14f97fd3"))
# Wine looks for its libraries next to the resolved path of the running executable, so the patched win32u.so is only
# used when the loader files on that path are real copies.
_LOADER = ("files/bin-arm64/wine", "files/lib/wine/aarch64-unix/wine", "files/lib/wine/aarch64-unix/wine-preloader",
           "files/lib/wine/aarch64-unix/ntdll.so")
_WIN32U = "files/lib/wine/aarch64-unix/win32u.so"
_WINESERVER = "files/bin-arm64/wineserver"

def _populate(real, farm, tree):
    os.mkdir(farm)
    for name in sorted(set(os.listdir(real)) | set(tree)):
        node = tree.get(name)
        dest = os.path.join(farm, name)
        if node is None:
            os.symlink(os.path.join(real, name), dest)
        elif isinstance(node, dict):
            _populate(os.path.join(real, name), dest, node)
        elif isinstance(node, bytes):
            with open(dest, "wb") as f:
                f.write(node)
            os.chmod(dest, 0o755)
        else:
            # a real file: the host's /usr is not where Proton runs
            shutil.copy(node, dest)


def _patch(path, change):
    """(contents with the change applied, its offset), or (None, -1) when the old bytes are not there exactly once."""
    try:
        with open(path, "rb") as f:
            lib = f.read()
    except OSError:
        return None, -1
    old, new = change
    at = lib.find(old)
    if at < 0 or at % 4 or lib.find(old, at + 1) >= 0:
        return None, -1
    return lib[:at] + new + lib[at + len(old):], at


def _patched(real):
    """{relative path: source path or contents} of the changed files; a change with no place here is skipped."""
    files = {}
    lib, at = _patch(os.path.join(real, _WIN32U), _EXPLORER_WAIT)
    # followed by a bl
    if lib and lib[at + 11] & 0xFC == 0x94 and all(os.path.isfile(os.path.join(real, p)) for p in _LOADER):
        files.update({p: os.path.join(real, p) for p in _LOADER})
        files[_WIN32U] = lib
    server = _patch(os.path.join(real, _WINESERVER), _SIGKILL_GRACE)[0]
    if server:
        files[_WINESERVER] = server
    return files


def _remove_stale(root, keep):
    # copies whose Proton folder is gone
    for name in os.listdir(root):
        path = os.path.join(root, name)
        if not name.endswith(".d3d11") or path == keep:
            continue
        try:
            with open(os.path.join(path, _MARK)) as f:
                src = f.readline().strip()
        except OSError:
            continue
        if not os.path.isdir(src):
            shutil.rmtree(path, ignore_errors=True)


def _split_farm(real):
    sarek = next((d for d in _SAREK if os.path.isfile(os.path.join(d, "arm64ec", "dxgi.dll"))), None)
    if not sarek:
        return None
    wine = os.path.join(real, "files", "lib", "wine")
    files = {}
    for src, arch in _ARCHES.items():
        if not os.path.isdir(os.path.join(wine, "dxvk", arch)):
            continue
        for name in ("d3d11", "d3d10core", "dxgi"):
            path = os.path.join(sarek, src, name + ".dll")
            # builds without d3d10core leave Proton's own in place
            if name != "d3d10core" or os.path.isfile(path):
                files["files/lib/wine/dxvk/" + arch + "/" + name + ".dll"] = path
    if "files/lib/wine/dxvk/aarch64-windows/dxgi.dll" not in files:
        return None
    parts = [real, "explorer wait 60 s, exit grace 4 s"]
    checked = ("version", "proton", _WIN32U, _WINESERVER) + _LOADER
    for path in [os.path.join(real, p) for p in checked] + sorted(files.values()):
        try:
            st = os.stat(path)
        except OSError:
            continue
        parts.append("%s %d %d" % (path, st.st_mtime, st.st_size))
    stamp = "\n".join(parts) + "\n"
    root = os.path.join(os.environ["STEAM_COMPAT_CLIENT_INSTALL_PATH"], "duodeck-sarek")
    farm = os.path.join(root, os.path.basename(real) + ".d3d11")
    try:
        with open(os.path.join(farm, _MARK)) as f:
            if f.read() == stamp:
                return farm
    except OSError:
        pass
    files.update(_patched(real))
    tree = {}
    for rel, src in files.items():
        node = tree
        for part in rel.split("/")[:-1]:
            node = node.setdefault(part, {})
        node[os.path.basename(rel)] = src
    tmp = "%s.build.%d" % (farm, os.getpid())
    os.makedirs(root, exist_ok=True)
    shutil.rmtree(tmp, ignore_errors=True)
    try:
        _populate(real, tmp, tree)
        with open(os.path.join(tmp, _MARK), "w") as f:
            f.write(stamp)
        if os.path.isdir(farm):
            old = "%s.old.%d" % (farm, os.getpid())
            os.rename(farm, old)
            shutil.rmtree(old, ignore_errors=True)
        os.rename(tmp, farm)
        _remove_stale(root, farm)
    except OSError:
        shutil.rmtree(tmp, ignore_errors=True)
        # another start built it at the same time
        if not os.path.isfile(os.path.join(farm, _MARK)):
            raise
    return farm


def _d3d9_builtin():
    # Proton gives every DLL it copies from its DXVK folder a native-only override, and Wine refuses its own d3d9
    # under that, so d3d9 is switched to Wine's after Proton has set the prefix up.
    main = sys.modules["__main__"]
    compat, session = main.g_compatdata, main.g_session
    setup = compat.setup_prefix

    def setup_prefix(*args, **kwargs):
        result = setup(*args, **kwargs)
        session.dlloverrides["d3d9"] = "b"
        return result

    compat.setup_prefix = setup_prefix


def _proton_fits(real):
    # the names _d3d9_builtin relies on
    with open(os.path.join(real, "proton")) as f:
        text = f.read()
    return all(k in text for k in ("g_compatdata = ", "g_session = ", "def setup_prefix(", "dlloverrides[f] = \"n\""))


def _profile():
    """The game's profile, from duodeck-components (a host file, seen under /run/host in Steam's container)."""
    argv = sys.argv
    if len(argv) < 3 or argv[1] not in ("run", "waitforexitandrun") or os.environ.get("DUODECK_PROFILE_APPLIED"):
        return
    appid = next((os.environ[k] for k in ("SteamAppId", "STEAM_COMPAT_APP_ID", "SteamGameId")
                  if os.environ.get(k, "").isdigit() and os.environ[k] != "0"), "")
    # most games have no profile: do not load the module for them
    home = os.environ.get("HOME", "")
    folders = ("/usr/share/duodeck/profiles", "/run/host/usr/share/duodeck/profiles",
               os.path.join(home, ".local/share/duodeck/profiles"))
    if not appid or not any(glob.glob(os.path.join(d, pattern)) for d in folders
                            for pattern in (appid + ".json", "*/" + appid + ".json")):
        return
    from importlib.machinery import SourceFileLoader
    from importlib.util import module_from_spec, spec_from_loader
    for path in ("/usr/local/bin/duodeck-components", "/run/host/usr/local/bin/duodeck-components"):
        if os.path.isfile(path):
            break
    else:
        return
    loader = SourceFileLoader("duodeck_components", path)
    module = module_from_spec(spec_from_loader("duodeck_components", loader))
    loader.exec_module(module)
    real = os.path.dirname(os.path.abspath(argv[0]))
    done = module.proton_profile_hook(real, argv[1:])
    if not done:
        return
    target, new = done
    if target and os.path.abspath(target) != os.path.abspath(argv[0]):
        sys.stdout.flush()
        sys.stderr.flush()
        os.execv(target, [target] + list(new))
    argv[1:] = list(new)


def _d3d11_split():
    argv = sys.argv
    real = os.path.dirname(os.path.abspath(argv[0]))
    if len(argv) < 3 or argv[1] not in ("run", "waitforexitandrun"):
        return
    if os.path.exists(os.path.join(real, _MARK)):
        _d3d9_builtin()
        return
    if not _proton_fits(real):
        return
    if os.environ.get("DUODECK_D3D11", "sarek") != "sarek" or os.environ.get("PROTON_USE_WINED3D") != "1":
        return
    farm = _split_farm(real)
    if not farm:
        return
    os.environ["PROTON_USE_WINED3D"] = "0"
    # PROTON_LOG=1 would turn it on; DREDGE crashed in Sarek's dxgi with it (docs/games.md)
    os.environ.setdefault("DXVK_LOG_LEVEL", "none")
    sys.stderr.write("duodeck: Direct3D 10 and 11 through DXVK-Sarek, 8 and 9 through WineD3D (%s)\n" % farm)
    sys.stdout.flush()
    sys.stderr.flush()
    server = os.path.join(farm, _WINESERVER)
    # Wine starts the wineserver this names instead of looking for one
    if "WINESERVER" not in os.environ and not os.path.islink(server) and os.path.isfile(server):
        os.environ["WINESERVER"] = server
    target = os.path.join(farm, "proton")
    os.execv(target, [target] + argv[1:])


def _stale_registry_temp():
    argv = sys.argv
    if len(argv) < 3 or argv[1] not in ("run", "waitforexitandrun"):
        return
    data = os.environ.get("STEAM_COMPAT_DATA_PATH")
    if not data:
        return
    path = os.path.join(data, "pfx", "savereg.tmp")
    try:
        if time.time() - os.lstat(path).st_mtime > 300:
            os.unlink(path)
            sys.stderr.write("duodeck: removed %s, left by an interrupted registry save\n" % path)
    except FileNotFoundError:
        pass


def _keep_same_copies():
    main = sys.modules["__main__"]
    copy = getattr(main, "try_copy", None)
    if not callable(copy) or getattr(copy, "duodeck_keeps_same", False):
        return

    # any signature: Proton builds differ in try_copy's parameters
    def try_copy(src, dst, *args, **kwargs):
        prefix = kwargs.get("prefix", args[0] if args else None)
        follow_symlinks = kwargs.get("follow_symlinks", True)
        path = os.path.join(prefix, dst) if prefix is not None else dst
        if os.path.isdir(path):
            path = os.path.join(path, os.path.basename(src))
        try:
            source = os.stat(src) if follow_symlinks or not os.path.islink(src) else None
        except OSError:
            source = None
        try:
            copied = os.lstat(path)
        except OSError:
            copied = None
        if source and copied and stat.S_ISREG(copied.st_mode) and (copied.st_size, copied.st_mtime_ns) == (
                source.st_size, source.st_mtime_ns):
            return
        copy(src, dst, *args, **kwargs)
        if source and os.path.isfile(path) and not os.path.islink(path):
            try:
                os.utime(path, ns=(source.st_atime_ns, source.st_mtime_ns))
            except OSError:
                pass

    try_copy.duodeck_keeps_same = True
    main.try_copy = try_copy


def _farm_builtins_own():
    main = sys.modules["__main__"]
    proton, compat = getattr(main, "g_proton", None), getattr(main, "g_compatdata", None)
    replace = getattr(compat, "replace_foreign_builtin_links", None)
    lib = getattr(proton, "lib_dir", None)
    if not callable(replace) or not lib:
        return
    source = os.path.dirname(os.path.dirname(os.path.realpath(os.path.join(lib, "wine", "aarch64-windows"))))
    if source == os.path.realpath(lib):
        return

    def replace_foreign_builtin_links(*args, **kwargs):
        proton.lib_dir = source + "/"
        try:
            return replace(*args, **kwargs)
        finally:
            proton.lib_dir = lib

    compat.replace_foreign_builtin_links = replace_foreign_builtin_links


try:
    _stale_registry_temp()
except Exception as e:
    sys.stderr.write("duodeck: registry saves may fail in this prefix: %r\n" % (e,))

try:
    _keep_same_copies()
except Exception as e:
    sys.stderr.write("duodeck: Proton copies its files into the prefix at every start: %r\n" % (e,))

try:
    _farm_builtins_own()
except Exception as e:
    sys.stderr.write("duodeck: GE-Proton may copy its builtin DLLs into the prefix: %r\n" % (e,))

try:
    _profile()
except Exception as e:
    sys.stderr.write("duodeck: the game's profile was not applied: %r\n" % (e,))

try:
    _d3d11_split()
except Exception as e:
    sys.stderr.write("duodeck: Direct3D 10 and 11 stay on WineD3D: %r\n" % (e,))
