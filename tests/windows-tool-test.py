# SPDX-License-Identifier: GPL-3.0-or-later
"""duodeck-components maps DuoDeck's Proton to installed Windows-only games, and nothing else, before Steam starts."""
import importlib.machinery
import importlib.util
import os
import struct
import sys
import tempfile

sys.dont_write_bytecode = True
here = os.path.dirname(os.path.abspath(__file__))
overlay = os.path.join(here, "..", "rootfs/overlay")
pydir = os.path.join(overlay, "usr/lib/duodeck/python")
sys.path.insert(0, pydir)
import duodeck_steam_appinfo as A  # noqa: E402

failures = []


def check(got, want, what):
    if got != want:
        failures.append("%s: got %r, want %r" % (what, got, want))


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


def kv(strings, tree):
    out = b""
    for key, value in tree.items():
        if key not in strings:
            strings.append(key)
        index = struct.pack("<I", strings.index(key))
        out += (b"\x00" + index + kv(strings, value)) if isinstance(value, dict) else \
            (b"\x01" + index + value.encode() + b"\0")
    return out + b"\x08"


def appinfo(path, apps, v29=True):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    strings, body = [], b""
    for appid, common in apps.items():
        tree = {"appinfo": {"appid": str(appid), "common": common}}
        if v29:
            data = b"\0" * 60 + kv(strings, tree)
        else:
            data = b"\0" * 60 + b"\x00appinfo\0\x00common\0" + b"".join(
                b"\x01%s\0%s\0" % (k.encode(), v.encode()) for k, v in common.items()) + b"\x08\x08\x08"
        body += struct.pack("<II", appid, len(data)) + data
    body += struct.pack("<I", 0)
    if not v29:
        with open(path, "wb") as f:
            f.write(struct.pack("<II", 0x07564428, 1) + body)
        return
    table = b"".join(s.encode() + b"\0" for s in strings)
    offset = 16 + len(body)
    with open(path, "wb") as f:
        f.write(struct.pack("<IIq", 0x07564429, 1, offset) + body + struct.pack("<I", len(strings)) + table)


tmp = tempfile.mkdtemp()
steam = os.path.join(tmp, "Steam")
apps = {
    10: {"type": "Game", "oslist": "windows", "name": "Windows only"},
    11: {"type": "game", "oslist": "windows,macos", "name": "Windows and Mac"},
    12: {"type": "Game", "oslist": "windows,macos,linux", "name": "Linux build"},
    13: {"type": "Game", "oslist": "windows", "name": "Windows only, mapped"},
    14: {"type": "Tool", "oslist": "windows", "name": "Windows tool"},
    15: {"type": "Game", "oslist": "windows", "name": "Windows only, not installed"},
    16: {"type": "Game", "oslist": "windows", "name": "Windows only, mapped to nothing"},
    17: {"type": "Game", "oslist": "", "name": "No list"},
    18: {"type": "Game", "oslist": "windows", "name": "Windows only, other library"},
    19: {"type": "Game", "oslist": "linux", "name": "Linux only"},
}
appinfo(os.path.join(steam, "appcache/appinfo.vdf"), apps)
for appid, flags in {10: 4, 11: 4, 12: 4, 13: 4, 14: 4, 15: 1026, 16: 4, 17: 4}.items():
    write(os.path.join(steam, "steamapps/appmanifest_%d.acf" % appid),
          '"AppState"\n{\n\t"appid"\t\t"%d"\n\t"StateFlags"\t\t"%d"\n}\n' % (appid, flags))
other = os.path.join(tmp, "Library")
write(os.path.join(steam, "steamapps/libraryfolders.vdf"), '"libraryfolders"\n{\n "1"\n {\n  "path" "%s"\n }\n}\n' % other)
write(os.path.join(other, "steamapps/appmanifest_18.acf"), '"AppState"\n{\n\t"appid"\t\t"18"\n\t"StateFlags"\t\t"4"\n}\n')
write(os.path.join(steam, "config/config.vdf"),
      '"InstallConfigStore"\n{\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n'
      '\t\t\t\t"CompatToolMapping"\n\t\t\t\t{\n'
      '\t\t\t\t\t"13"\n\t\t\t\t\t{\n\t\t\t\t\t\t"name"\t\t"proton_11-arm64"\n\t\t\t\t\t\t"config"\t\t""\n'
      '\t\t\t\t\t\t"priority"\t\t"250"\n\t\t\t\t\t}\n'
      '\t\t\t\t\t"16"\n\t\t\t\t\t{\n\t\t\t\t\t\t"name"\t\t""\n\t\t\t\t\t}\n'
      '\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n')
tools = os.path.join(tmp, "tools")
os.environ.update(HOME=tmp, STEAM_COMPAT_CLIENT_INSTALL_PATH=steam, DUODECK_PYTHON_DIR=pydir,
                  DUODECK_COMPONENTS_DIR=os.path.join(tmp, "components"), DUODECK_SYSTEM_TOOLS_DIR=tools,
                  DUODECK_PROFILES_DIR=os.path.join(tmp, "profiles"), DUODECK_SESSION_CONF=os.path.join(tmp, "none"))
loader = importlib.machinery.SourceFileLoader("dc", os.path.join(overlay, "usr/local/bin/duodeck-components"))
dc = importlib.util.module_from_spec(importlib.util.spec_from_loader("dc", loader))
loader.exec_module(dc)
dc.steam_started = lambda: None

# the parser: both formats, only the asked-for apps
want = {"10": {"type": "Game", "oslist": "windows", "name": "Windows only"}}
check(A.common(os.path.join(steam, "appcache/appinfo.vdf"), [10]), want, "appinfo v29")
appinfo(os.path.join(tmp, "v28.vdf"), {10: apps[10], 12: apps[12]}, v29=False)
check(A.common(os.path.join(tmp, "v28.vdf"), ["10"]), want, "appinfo v28")
check(A.common(os.path.join(tmp, "missing.vdf"), [10]), None, "no appinfo")
write(os.path.join(tmp, "junk.vdf"), "not appinfo")
check(A.common(os.path.join(tmp, "junk.vdf"), [10]), None, "unknown format")

# no DuoDeck Proton installed: nothing is mapped
check(dc.windows_only_games(), [], "no tool, no mapping")
write(os.path.join(tools, dc.WINDOWS_TOOL, "compatibilitytool.vdf"), "{}")

# Windows-only, installed, no entry of any kind; Linux builds, tools, uninstalled and mapped apps stay out
check(dc.windows_only_games(), ["10", "11", "18"], "selection")
check(dc.windows_only_games(skip=["11"]), ["10", "18"], "queued apps are skipped")

done = dc.profile_pending()["done"]
check(sorted(done), sorted("compat tool of %s: duodeck-proton" % a for a in ("10", "11", "18")), "applied")
mapped = dc.mapped_tools()
check({a: t for t, apps_ in mapped.items() for a in apps_},
      {"10": "duodeck-proton", "11": "duodeck-proton", "18": "duodeck-proton", "13": "proton_11-arm64"},
      "config.vdf after")
check(dc.profile_pending()["done"], [], "second start: nothing left to do")
check(os.path.exists(os.path.join(tmp, "profiles/.pending.json")), False, "no queue left")

# DuoDeck's Proton is the base of the main DuoDeck tool, ahead of Valve's
def proton_folder(path, vdf=None):
    os.makedirs(os.path.join(path, "files", "bin-arm64"))
    write(os.path.join(path, "proton"), "")
    write(os.path.join(path, "toolmanifest.vdf"), "")
    if vdf:
        write(os.path.join(path, "compatibilitytool.vdf"), vdf)


os.environ["DUODECK_COMPONENTS_CATALOG"] = os.path.join(overlay, "usr/share/duodeck/components/catalog.json")
os.remove(os.path.join(tools, dc.WINDOWS_TOOL, "compatibilitytool.vdf"))
proton_folder(os.path.join(tools, dc.WINDOWS_TOOL), '"compatibilitytools" { "compat_tools" { "duodeck-proton" {'
              ' "install_path" "." "display_name" "Proton 11.0-3 (DuoDeck)" } } }')
proton_folder(os.path.join(steam, "steamapps/common/Proton 11.0 (ARM64)"))
dc.CATALOG = os.environ["DUODECK_COMPONENTS_CATALOG"]
check([p["name"] for p in dc.proton_installs()], ["Proton 11.0-3 (DuoDeck)", "Proton 11.0 (ARM64)"], "Proton bases")
check(dc.default_proton()["path"], os.path.join(tools, dc.WINDOWS_TOOL), "default base")

# the user takes one of them over: the entry stays
dc.steam_state(lambda q, r: dc.queue_tool(q, r, "10", "other-tool"))
dc.profile_pending()
check(dc.tool_for_app("10"), "other-tool", "a user's tool is kept")

os.system("rm -rf '%s'" % tmp)
if failures:
    print("\n".join(failures))
    sys.exit(1)
