# SPDX-License-Identifier: GPL-3.0-or-later
# duodeck-proton-user-settings
# duodeck-steam copies this file into each Proton install of Steam and of duodeck-components as user_settings.py, which
# Proton imports before it sets up the game's prefix; DuoDeck's own Proton (packages/duodeck-proton) links to it.
# Environment: PROTON_SKIP_DONE_INSTALLSCRIPTS=0 turns off the install-script skip.
#
# 1. Defaults, which any launch option or profile overrides: a Proton that knows PROTON_USE_WINED3D9 (DuoDeck's) keeps
# Direct3D 8 and 9 on WineD3D (faster than Sarek's in the test programs) while its DXVK folder, which holds DXVK-Sarek's
# d3d11, d3d10core and dxgi, runs the rest; every other build gets WineD3D for all, as DXVK finds no usable GPU here
# (docs/games.md).
# 2. The game's profile, applied through duodeck-components' proton_profile_hook.
# 3. Skips Steam's `proton run iscriptevaluator.exe` (15-30 s per launch) when every step is a "run process" step whose
# "has run" value is already in the prefix's system.reg. duodeck-steam also runs this file as a script with Proton's
# arguments before the container is set up: exit status 0 means skip.
# 4. Wine saves the registry every 30 s through pfx/savereg.tmp (O_EXCL). A killed save leaves it behind and every
# later save in that prefix fails. Such a file older than 5 minutes is removed.
import glob
import os
import sys
import time


def _splits_d3d9():
    try:
        with open(os.path.realpath(sys.argv[0]), encoding="utf-8", errors="replace") as f:
            return "PROTON_USE_WINED3D9" in f.read()
    except OSError:
        return False


user_settings = {"PROTON_USE_WINED3D9": "1"} if _splits_d3d9() else {"PROTON_USE_WINED3D": "1"}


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


def _profile():
    """The game's profile, from duodeck-components (a host file, seen under /run/host in Steam's container)."""
    argv = sys.argv
    if len(argv) < 3 or argv[1] not in ("run", "waitforexitandrun") or os.environ.get("DUODECK_PROFILE_APPLIED"):
        return
    appid = next((os.environ[k] for k in ("SteamAppId", "STEAM_COMPAT_APP_ID", "SteamGameId")
                  if os.environ.get(k, "").isdigit() and os.environ[k] != "0"), "")
    # most games have no profile; skip loading the module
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
    before = dict(os.environ, DUODECK_PROFILE_APPLIED="")
    done = module.proton_profile_hook(real, argv[1:])
    target, new = done or (None, argv[1:])
    target = target or argv[0]
    # Proton copied the environment before it imported this file: a changed one needs a fresh start
    if os.path.abspath(target) != os.path.abspath(argv[0]) or dict(os.environ, DUODECK_PROFILE_APPLIED="") != before:
        sys.stdout.flush()
        sys.stderr.flush()
        os.execv(target, [target] + list(new))
    argv[1:] = list(new)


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


try:
    _stale_registry_temp()
except Exception as e:
    sys.stderr.write("duodeck: registry saves may fail in this prefix: %r\n" % (e,))

try:
    _profile()
except Exception as e:
    sys.stderr.write("duodeck: the game's profile was not applied: %r\n" % (e,))
