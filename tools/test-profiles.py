#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Tests duodeck_profiles.py and the profile commands of duodeck-components with fixture files; needs no device.

  python3 -I tools/test-profiles.py
"""
import importlib.machinery
import importlib.util
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
OVERLAY = os.path.join(HERE, "..", "rootfs", "overlay")
failures = []


def check(cond, what):
    print(("ok    " if cond else "FAIL  ") + what)
    if not cond:
        failures.append(what)


tmp = tempfile.mkdtemp(prefix="profiles-test.")
home = os.path.join(tmp, "home")
steam = os.path.join(home, ".local/share/Steam")
shipped = os.path.join(tmp, "shipped")
user = os.path.join(home, ".local/share/duodeck/profiles")
conf = os.path.join(tmp, "session.conf")
for d in (shipped, os.path.join(shipped, "files"), user, steam):
    os.makedirs(d)
os.environ.update(HOME=home, DUODECK_PROFILES_SHIPPED=shipped, DUODECK_PROFILES_DIR=user, DUODECK_SESSION_CONF=conf,
                  STEAM_COMPAT_CLIENT_INSTALL_PATH=steam, DUODECK_COMPONENTS_DIR=os.path.join(home, "c"),
                  DUODECK_LAUNCHES_DIR=os.path.join(home, "c/launches"))
sys.path.insert(0, os.path.join(OVERLAY, "usr/lib/duodeck/python"))
import duodeck_profiles as P  # noqa: E402

with open(conf, "w") as f:
    f.write('# comment\nMAIN_OUTPUT=DSI-2\nPROTON_USE_WINED3D=1\nSTEAM_UI_SCALE="0.8"\nX=a # trailing\n')
check(P.session_conf() == {"MAIN_OUTPUT": "DSI-2", "PROTON_USE_WINED3D": "1", "STEAM_UI_SCALE": "0.8", "X": "a"},
      "session.conf: assignments, quotes, comments")

PORTAL = {"schema": 1, "appid": 400, "name": "Portal", "revision": 1,
          "route": {"steam_tool": "duodeck-linux-scout", "kind": "linux-runtime"}, "components": {},
          "fex": {"tso": False, "gl_thunks": True, "glthread": True, "multiblock": True},
          "env": {}, "args": {"exe": "hl2_linux", "add": ["-novid", "+exec", "duodeck.cfg"]},
          "files": [{"path": "portal/cfg/duodeck.cfg", "source": "400/duodeck.cfg"}], "resolution": None, "notes": "x"}


def write(path, data):
    with open(path, "w") as f:
        json.dump(data, f)


write(os.path.join(shipped, "400.json"), PORTAL)
os.makedirs(os.path.join(shipped, "files", "400"))
CFG = b"mat_vsync 0\necho DUODECK_CFG_APPLIED\n"
with open(os.path.join(shipped, "files/400/duodeck.cfg"), "wb") as f:
    f.write(CFG)

# ---- layers
check(P.merge({"a": {"b": 1, "c": 2}}, {"a": {"b": None, "d": 3}}) == {"a": {"c": 2, "d": 3}},
      "merge: null removes a key, objects merge")
check(P.merge({"l": [1, 2]}, {"l": [3]}) == {"l": [3]}, "merge: a list replaces")
loaded = P.load(400)
check(loaded["profile"]["fex"]["tso"] is False and [l["from"] for l in loaded["layers"]] == ["shipped"], "load shipped")
write(os.path.join(user, "400.json"), {"fex": {"tso": True, "glthread": None}, "args": {"add": None}, "base_revision": 1})
loaded = P.load(400)
fexp = loaded["profile"]["fex"]
check(fexp["tso"] is True and "glthread" not in fexp and fexp["gl_thunks"] is True, "user override: change and remove")
check("add" not in loaded["profile"]["args"] and "base_revision" not in loaded["profile"], "user override: removes args.add")
check([l["from"] for l in loaded["layers"]] == ["shipped", "user"], "two layers")
with open(os.path.join(user, "70.json"), "w") as f:
    f.write("{not json")
bad = P.load(70)
check(bad["profile"] is None and bad["errors"], "unreadable profile is reported, not raised")
os.unlink(os.path.join(user, "70.json"))
check(P.profiled_appids() == ["400"], "profiled app IDs")
try:
    P.load("../x")
    check(False, "bad app ID")
except P.ProfileError:
    check(True, "bad app ID")
os.unlink(os.path.join(user, "400.json"))

# ---- checks
check(P.check(PORTAL) == ([], []), "check: the shipped Portal profile is clean")
broken = json.loads(json.dumps(PORTAL))
broken["fex"]["tso"] = "no"
broken["fex"]["bogus"] = True
broken["env"] = {"PATH": "/x", "1BAD": "a", "OK": "multi\nline"}
broken["files"] = [{"path": "../x", "source": "a"}, {"path": "portal/save/a.dat", "source": "a"},
                   {"path": "userdata/1/2", "source": "a"}, {"path": "a/b.SAV", "source": "a"}]
broken["resolution"] = "big"
broken["route"]["kind"] = "wine"
errs, warns = P.check(broken)
for what in ("fex.tso", "fex key 'bogus'", "env.PATH", "'1BAD'", "env.OK", "../x", "portal/save/a.dat",
             "userdata/1/2", "a/b.SAV", "resolution", "route.kind"):
    check(any(what in e for e in errs), "check rejects " + what)
long_args = json.loads(json.dumps(PORTAL))
long_args["args"]["add"] = ["+x" * 60] * 5
check(any("512" in w for w in P.check(long_args)[1]), "check warns on a long command line")
under = json.loads(json.dumps(PORTAL))
under["route"]["kind"] = "proton"
check(any("Proton" in w for w in P.check(under)[1]), "check warns that gl_thunks is ignored under Proton")

# ---- what it renders
plan = P.fex_plan(PORTAL["fex"], "linux-runtime")
check(plan["env"] == {"FEX_TSOENABLED": "0", "FEX_THUNKHOSTLIBS": P.HOST_THUNKS, "mesa_glthread": "true"} and
      plan["app_config"] == {"Config": {"Multiblock": "1"}, "ThunksDB": {"GL": "1"}}, "fex plan, runtime route")
plan = P.fex_plan(PORTAL["fex"], "native")
check(plan["env"] == {"FEX_TSOENABLED": "0", "DUODECK_FEX_GL": "1", "DUODECK_FEX_GLTHREAD": "1", "FEX_MULTIBLOCK": "1"},
      "fex plan, native route")
plan = P.fex_plan(PORTAL["fex"], "proton")
check("DUODECK_FEX_GL" not in plan["env"] and plan["ignored"] and plan["env"]["mesa_glthread"] == "true",
      "fex plan, Proton: pass-through ignored")

# ---- precedence: unset or session value -> profile; otherwise the launch option wins
profile = json.loads(json.dumps(PORTAL))
profile["env"] = {"PROTON_USE_XALIA": "0", "PROTON_USE_WINED3D": "0"}
r = P.resolve(profile, "linux-runtime", {"FEX_TSOENABLED": "1", "PROTON_USE_WINED3D": "1"}, P.session_conf(), {})
check(r["env"]["FEX_TSOENABLED"] == {"value": "1", "from": "launch_options", "profile_value": "0"} and
      "FEX_TSOENABLED" in r["kept"], "launch option beats the profile and is logged")
check(r["env"]["PROTON_USE_WINED3D"] == {"value": "0", "from": "shipped"}, "a value equal to session.conf counts as unset")
check(r["env"]["PROTON_USE_XALIA"]["value"] == "0", "unset variable takes the profile value")
r = P.resolve(profile, "linux-runtime", {"FEX_TSOENABLED": "0"}, {}, {})
check(r["env"]["FEX_TSOENABLED"]["from"] == "shipped" and "FEX_TSOENABLED" not in r["kept"],
      "a launch option equal to the profile is not a conflict")
r = P.resolve(profile, "linux-runtime", {}, {}, {"fex": {"tso": True}, "env": {"PROTON_USE_XALIA": "0"}})
check(r["env"]["FEX_TSOENABLED"]["from"] == "user" and r["env"]["PROTON_USE_XALIA"]["from"] == "user" and
      r["env"]["mesa_glthread"]["from"] == "shipped", "origin: user layer versus shipped")
check(P.disabled_by_env({"DUODECK_PROFILE": "0"}, {}) and not P.disabled_by_env({}, {}) and
      P.disabled_by_env({}, {"DUODECK_PROFILES": "0"}), "emergency switches")
argv, done = P.insert_args(["a", "/g/hl2_linux", "-steam", "+map", "x"], "hl2_linux", ["-novid", "+exec", "c.cfg"])
check(done and argv == ["a", "/g/hl2_linux", "-novid", "+exec", "c.cfg", "-steam", "+map", "x"],
      "arguments go right after the executable")
argv, done = P.insert_args(["a", "b"], "hl2_linux", ["-novid"])
check(not done and argv == ["a", "b"], "no executable match: arguments unchanged")

# ---- files: guard and placement
game = os.path.join(steam, "steamapps/common/Portal")
os.makedirs(os.path.join(game, "portal/cfg"))
os.makedirs(os.path.join(steam, "steamapps"), exist_ok=True)
with open(os.path.join(steam, "steamapps/appmanifest_400.acf"), "w") as f:
    f.write('"AppState"\n{\n\t"appid"\t\t"400"\n\t"installdir"\t\t"Portal"\n}\n')
check(P.install_dir(400) == game, "install dir from the appmanifest")
res = P.place_files(400, PORTAL)
target = os.path.join(game, "portal/cfg/duodeck.cfg")
check(res == {"portal/cfg/duodeck.cfg": "placed"} and open(target, "rb").read() == CFG, "file placed")
check(P.place_files(400, PORTAL) == {"portal/cfg/duodeck.cfg": "unchanged"}, "second placement changes nothing")
with open(target, "w") as f:
    f.write("edited by hand\n")
check(P.place_files(400, PORTAL)["portal/cfg/duodeck.cfg"].startswith("refused"), "a changed file is not overwritten")
check(open(target).read() == "edited by hand\n", "the hand edit is still there")
os.unlink(target)
with open(target, "wb") as f:
    f.write(CFG)
check(P.place_files(400, PORTAL)["portal/cfg/duodeck.cfg"] in ("unchanged",), "a hand copy with the same bytes is adopted")
with open(target, "w") as f:
    f.write("edited again\n")
check(P.remove_placed(400)["portal/cfg/duodeck.cfg"].startswith("kept"), "remove keeps an edited file")
os.unlink(target)
P.place_files(400, PORTAL)
check(P.remove_placed(400)["portal/cfg/duodeck.cfg"] == "removed" and not os.path.exists(target), "remove deletes our file")
check(P.placed_db() == {}, "placed.json is empty again")
# guard cases
os.makedirs(os.path.join(game, "linkdir"))
outside = os.path.join(tmp, "outside")
os.makedirs(outside)
os.symlink(outside, os.path.join(game, "evil"))
os.symlink(os.path.join(tmp, "x"), os.path.join(game, "portal/cfg/linkfile"))
for rel, why in (("evil/f", "link"), ("portal/cfg/linkfile", "link"), ("a/../../b", "plain"), ("portal/save/x.cfg", "save"),
                 ("/etc/passwd", "plain"), ("userdata/1/f", "save or Steam"), ("steamapps/x", "save or Steam")):
    t, w = P.guard(400, game, rel)
    check(t is None and w, "guard refuses %s (%s)" % (rel, why))
cloud = os.path.join(steam, "userdata/1000/400")
os.makedirs(cloud)
with open(os.path.join(cloud, "remotecache.vdf"), "w") as f:
    f.write('"400"\n{\n\t"cfg/config.cfg"\n\t{\n\t\t"root"\t\t"0"\n\t}\n}\n')
t, w = P.guard(400, game, "portal/cfg/config.cfg")
check(t is None and "Cloud" in w, "guard refuses a path Steam Cloud tracks")
t, w = P.guard(400, game, "portal/cfg/duodeck.cfg")
check(t == target and w is None, "guard accepts a plain file")

# ---- rendered files for the shell hooks
native = json.loads(json.dumps(PORTAL))
native["route"]["kind"] = "native"
write(os.path.join(shipped, "400.json"), native)
path = P.render(400)
text = open(path).read()
check("set FEX_TSOENABLED 0\n" in text and "set DUODECK_FEX_GL 1\n" in text and "exe hl2_linux\n" in text and
      "arg -novid\n" in text, "rendered env file")
write(os.path.join(user, "400.json"), {"disabled": True})
check(P.render(400) is None and not os.path.exists(path), "a disabled profile renders nothing")
os.unlink(os.path.join(user, "400.json"))
write(os.path.join(user, "401.json"), {"schema": 1, "appid": 401, "fex": {"tso": "x"}})
check(P.render_all() == ["400"] and not os.path.exists(os.path.join(P.rendered_dir(), "401.env")),
      "render_all skips profiles that fail the check")
os.unlink(os.path.join(user, "401.json"))

# ---- launch records
for n in range(25):
    P.record_launch(400, {"time": "t%d" % n, "appid": "400"})
lines = open(os.path.join(P.LAUNCH_DIR, "400.history.jsonl")).read().splitlines()
check(len(lines) == 20 and json.loads(lines[-1])["time"] == "t24" and
      json.load(open(os.path.join(P.LAUNCH_DIR, "400.json")))["time"] == "t24", "launch history keeps the last 20")

# ---- the duodeck-components profile commands
DC = os.path.join(OVERLAY, "usr/local/bin/duodeck-components")
env = dict(os.environ, DUODECK_COMPONENTS_AS_ROOT="1", DUODECK_COMPONENTS_CATALOG=os.path.join(OVERLAY, "usr/share/duodeck/components/catalog.json"),
           DUODECK_PYTHON_DIR=os.path.join(OVERLAY, "usr/lib/duodeck/python"))
write(os.path.join(shipped, "400.json"), PORTAL)


def dc(*args, ok=(0,)):
    p = subprocess.run([sys.executable, DC, "--json"] + list(args), env=env, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, text=True)
    try:
        out = json.loads(p.stdout)
    except ValueError:
        out = {"raw": p.stdout}
    if p.returncode not in ok:
        print(p.stdout)
    return p.returncode, out


rc, out = dc("profile", "show", "400")
check(rc == 0 and out["profile"]["fex"]["tso"] is False and out["effective"]["fex.tso"]["from"] == "shipped",
      "profile show: values with their origin")
rc, out = dc("profile", "set", "400", "fex.tso", "on")
check(rc == 0, "profile set fex.tso on")
rc, out = dc("profile", "show", "400")
check(out["effective"]["fex.tso"] == {"value": True, "from": "user"}, "profile show: the user override wins")
rc, out = dc("profile", "set", "400", "env.PROTON_USE_XALIA", "0")
rc, out = dc("profile", "set", "400", "components.dxvk", "sarek-1.14.1")
check(rc == 0, "profile set components.dxvk")
rc, out = dc("profile", "set", "400", "fex.nonsense", "on", ok=(1,))
check(rc == 1 and not out["ok"], "profile set refuses an unknown key")
rc, out = dc("profile", "set", "400", "env.PATH", "/x", ok=(1,))
check(rc == 1, "profile set refuses a blocked variable")
rc, out = dc("profile", "unset", "400", "fex.tso")
rc, out = dc("profile", "show", "400")
check(out["effective"]["fex.tso"]["from"] == "shipped", "profile unset goes back to the shipped value")
rc, out = dc("profile", "off", "400")
check(rc == 0 and P.load(400)["disabled"], "profile off")
rc, out = dc("profile", "on", "400")
check(rc == 0 and not P.load(400)["disabled"], "profile on")
rc, out = dc("profile", "list")
check(rc == 0 and [g["appid"] for g in out["profiles"]] == ["400"], "profile list")
rc, out = dc("profile", "check")
check(rc == 0 and out["problems"] == 0, "profile check is clean")
rc, out = dc("profile", "reset", "400")
check(rc == 0 and not os.path.exists(os.path.join(user, "400.json")) and
      any(n.startswith("400.") for n in os.listdir(os.path.join(user, ".trash"))), "profile reset keeps the old file in .trash")

# ---- the launch option migration
cfg = os.path.join(steam, "userdata/1000/config")
os.makedirs(cfg)
with open(os.path.join(cfg, "localconfig.vdf"), "w") as f:
    f.write('"UserLocalConfigStore"\n{\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n\t\t\t\t"apps"\n\t\t\t\t{\n'
            '\t\t\t\t\t"400"\n\t\t\t\t\t{\n\t\t\t\t\t\t"LaunchOptions"\t\t"FEX_TSOENABLED=0 PROTON_USE_XALIA=0 %command% -novid +mat_antialias 0"\n\t\t\t\t\t}\n'
            '\t\t\t\t\t"370360"\n\t\t\t\t\t{\n\t\t\t\t\t\t"LaunchOptions"\t\t"duodeck-sarek %command%"\n\t\t\t\t\t}\n'
            '\t\t\t\t\t"9"\n\t\t\t\t\t{\n\t\t\t\t\t\t"LaunchOptions"\t\t"somethingelse --flag %command%"\n\t\t\t\t\t}\n'
            '\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n')
rc, out = dc("profile", "migrate")
by = {p["appid"]: p for p in out["plans"]}
check(rc == 0 and by["400"]["profile"]["fex"] == {"tso": False} and by["400"]["profile"]["env"] == {"PROTON_USE_XALIA": "0"}
      and by["400"]["profile"]["args"]["add"] == ["-novid", "+mat_antialias", "0"] and by["400"]["clear"],
      "migrate: variables, fex keys and arguments are sorted")
check(by["370360"]["profile"]["components"] == {"dxvk": "sarek-1.14.1"}, "migrate: duodeck-sarek becomes a component")
check(by["9"]["unknown"] and not by["9"].get("clear"), "migrate: unknown options stay and are reported")
check(not os.path.exists(os.path.join(user, "400.json")), "migrate without --apply writes nothing")
rc, one = dc("profile", "migrate", "370360")
check(rc == 0 and [p["appid"] for p in one["plans"]] == ["370360"], "migrate: an APPID limits the plan to that game")

# ---- the Linux tool's chain and its launch
common = os.path.join(steam, "steamapps/common")
for name, line in (("FEX-Emu", "/fex-compat-tool %verb% --"), ("SteamLinuxRuntime_soldier", "/_v2-entry-point --verb=%verb% --"),
                   ("SteamLinuxRuntime", "/scout-on-soldier-entry-point-v2 --")):
    os.makedirs(os.path.join(common, name))
    with open(os.path.join(common, name, "toolmanifest.vdf"), "w") as f:
        f.write('"manifest"\n{\n\t"commandline" "%s"\n}\n' % line)
loader = importlib.machinery.SourceFileLoader("dcmod", os.path.join(OVERLAY, "usr/local/bin/duodeck-components"))
dcmod = importlib.util.module_from_spec(importlib.util.spec_from_loader("dcmod", loader))
loader.exec_module(dcmod)
dirs, argv = dcmod.linux_chain(dcmod.LINUX_TOOLS["duodeck-linux-scout"]["layers"], "waitforexitandrun", ["/g/hl.sh", "-steam"])
check(argv == [common + "/FEX-Emu/fex-compat-tool", "waitforexitandrun", "--", common + "/SteamLinuxRuntime_soldier/_v2-entry-point",
               "--verb=waitforexitandrun", "--", common + "/SteamLinuxRuntime/scout-on-soldier-entry-point-v2", "--",
               "/g/hl.sh", "-steam"], "linux chain: FEX tool, soldier, scout, then the game")
check(dirs == [common + "/FEX-Emu", common + "/SteamLinuxRuntime_soldier", common + "/SteamLinuxRuntime"],
      "linux chain: directories outermost first")
tools_dir = os.path.join(tmp, "tools")
dcmod.TOOLS_DIR = tools_dir
os.makedirs(tools_dir)
check(dcmod.write_linux_tool("duodeck-linux-scout", dcmod.LINUX_TOOLS["duodeck-linux-scout"]) and
      not dcmod.write_linux_tool("duodeck-linux-scout", dcmod.LINUX_TOOLS["duodeck-linux-scout"]) and
      os.access(os.path.join(tools_dir, "duodeck-linux-scout", "run"), os.X_OK), "linux tool is written once and executable")
check('"from_oslist" "linux"' in open(os.path.join(tools_dir, "duodeck-linux-scout/compatibilitytool.vdf")).read(),
      "linux tool maps linux to linux")

fake = os.path.join(common, "FEX-Emu", "fex-compat-tool")
with open(fake, "w") as f:
    f.write('#!/bin/sh\necho "ARGV: $*"\necho "APPCFG: $FEX_APP_CONFIG"\necho "THUNK: $FEX_THUNKHOSTLIBS $FEX_TSOENABLED $mesa_glthread"\n'
            'echo "TOOLS: $STEAM_COMPAT_TOOL_PATHS"\ncat "$FEX_APP_CONFIG" 2>/dev/null\n')
os.chmod(fake, 0o755)
compat = os.path.join(tmp, "compat400")
env = dict(os.environ, DUODECK_PYTHON_DIR=os.path.join(OVERLAY, "usr/lib/duodeck/python"), SteamAppId="400", STEAM_COMPAT_DATA_PATH=compat, STEAM_COMPAT_LIBRARY_PATHS=os.path.join(steam, "steamapps"))
env.pop("STEAM_COMPAT_FEX_CONFIG", None)
res = subprocess.run([sys.executable, "-I", os.path.join(OVERLAY, "usr/local/bin/duodeck-components"), "launch-linux", "--tool",
                      os.path.join(tools_dir, "duodeck-linux-scout"), "--", "waitforexitandrun", "--", "/g/hl2.sh", "/g/hl2_linux", "-game", "portal"],
                     env=env, capture_output=True, text=True)
check("-novid +exec duodeck.cfg -game portal" in res.stdout and "/g/hl2_linux -novid" in res.stdout,
      "launch-linux: the profile's arguments follow the game's executable")
check("APPCFG: %s" % os.path.join(compat, "fex-emu/duodeck-app-config.json") in res.stdout and '"Multiblock": "1"' in res.stdout and
      '"GL": "1"' in res.stdout, "launch-linux: FEX app config written in the compat data folder")
check("THUNK: /usr/lib/duodeck/fex/HostThunks 0 true" in res.stdout, "launch-linux: thunk libraries, TSO off, glthread")
check("TOOLS: %s/SteamLinuxRuntime:%s/SteamLinuxRuntime_soldier:%s/FEX-Emu" % (common, common, common) in res.stdout,
      "launch-linux: tool paths as Steam names them")
env2 = dict(env, STEAM_COMPAT_FEX_CONFIG="Multiblock:0", DUODECK_PROFILE="0")
res = subprocess.run([sys.executable, "-I", os.path.join(OVERLAY, "usr/local/bin/duodeck-components"), "launch-linux", "--tool",
                      os.path.join(tools_dir, "duodeck-linux-scout"), "--", "waitforexitandrun", "--", "/g/hl2_linux"],
                     env=env2, capture_output=True, text=True)
check("-novid" not in res.stdout and "APPCFG: \n" in res.stdout, "launch-linux: DUODECK_PROFILE=0 leaves the launch as it was")

resdir = os.path.join(tmp, "res")
os.makedirs(resdir)
fakeres = os.path.join(resdir, "duodeck-res")
with open(fakeres, "w") as f:
    f.write('#!/bin/sh\necho "RES: $1"\nshift\nexec "$@"\n')
os.chmod(fakeres, 0o755)
resprofile = dict(PORTAL, appid=401, resolution="480x360")
write(os.path.join(shipped, "401.json"), resprofile)
res = subprocess.run([sys.executable, "-I", os.path.join(OVERLAY, "usr/local/bin/duodeck-components"), "launch-linux", "--tool",
                      os.path.join(tools_dir, "duodeck-linux-scout"), "--", "waitforexitandrun", "--", "/g/hl2_linux"],
                     env=dict(env, SteamAppId="401", DUODECK_RES_TOOL=fakeres), capture_output=True, text=True)
check("RES: 480x360" in res.stdout and "ARGV: waitforexitandrun" in res.stdout,
      "launch-linux: the profile's resolution goes through duodeck-res")
os.unlink(os.path.join(shipped, "401.json"))

write(os.path.join(shipped, "500.json"), {"schema": 1, "appid": 500, "name": "T", "revision": 1,
                                          "route": {"kind": "proton"}, "fex": {"tso": False, "gl_thunks": True},
                                          "env": {"DUODECK_TEST_VAR": "1"}, "args": {"exe": "game.exe", "add": ["-windowed"]}})
os.environ.update(SteamAppId="500", STEAM_COMPAT_DATA_PATH=os.path.join(tmp, "compat500"))
os.environ.pop("DUODECK_PROFILE_APPLIED", None)
done = dcmod.proton_profile_hook("/nonexistent", ["waitforexitandrun", "C:\\\\Games\\\\Game.EXE", "-x"])
check(done is not None and done[1] == ["waitforexitandrun", "C:\\\\Games\\\\Game.EXE", "-windowed", "-x"],
      "proton hook: arguments follow the executable (case and backslashes ignored)")
check(os.environ.get("FEX_TSOENABLED") == "0" and os.environ.get("DUODECK_TEST_VAR") == "1" and
      os.environ.get("DUODECK_PROFILE_APPLIED") == "500", "proton hook: environment set, marker set")
check(dcmod.proton_profile_hook("/nonexistent", ["waitforexitandrun", "x.exe"]) is None, "proton hook: the second hook of a launch does nothing")
rec = json.load(open(os.path.join(home, "c/launches/500.json")))
check(rec["route"] == "proton" and rec["hook"] == "user_settings" and any("gl_thunks" in w for w in rec["warnings"]),
      "proton hook: launch record names the hook and the ignored key")
for k in ("SteamAppId", "STEAM_COMPAT_DATA_PATH", "FEX_TSOENABLED", "DUODECK_TEST_VAR", "DUODECK_PROFILE_APPLIED"):
    os.environ.pop(k, None)

os.environ.update(DUODECK_DEVICE="fake-device", DUODECK_SOC="fake-soc")
env.update(DUODECK_DEVICE="fake-device", DUODECK_SOC="fake-soc")
for scope in ("", "fake-soc", "fake-device"):
    os.makedirs(os.path.join(shipped, scope, "files", "600"))
write(os.path.join(shipped, "600.json"), {"schema": 1, "appid": 600, "name": "L", "revision": 1,
                                          "route": {"kind": "proton"}, "fex": {"tso": False, "multiblock": True},
                                          "args": {"exe": "g.exe", "add": ["-a", "-b"]},
                                          "files": [{"path": "cfg/x.cfg", "source": "600/x.cfg"}]})
write(os.path.join(shipped, "fake-soc", "600.json"), {"fex": {"tso": True, "glthread": True}, "env": {"V": "soc"}})
write(os.path.join(shipped, "fake-device", "600.json"), {"revision": 2, "fex": {"glthread": None}, "env": {"V": "device"},
                                                         "args": {"add": ["-c"]}})
write(os.path.join(shipped, "fake-soc", "700.json"), {"schema": 1, "appid": 700, "route": {"kind": "proton"}})
for scope, text in (("", b"common"), ("fake-soc", b"soc")):
    with open(os.path.join(shipped, scope, "files/600/x.cfg"), "wb") as f:
        f.write(text)
loaded = P.load(600)
prof = loaded["profile"]
check([(l["from"], l.get("scope")) for l in loaded["layers"]] ==
      [("shipped", "common"), ("shipped", "soc"), ("shipped", "device")], "layers: common, soc, device, all from shipped")
check(prof["fex"] == {"tso": True, "multiblock": True} and prof["env"]["V"] == "device" and prof["revision"] == 2,
      "layers: each one overrides the one below, null removes a key")
check(prof["args"] == {"exe": "g.exe", "add": ["-c"]}, "layers: a list is replaced, not appended")
check(P.profiled_appids() == ["400", "500", "600", "700"], "profiled app IDs take the union of the layer folders")
with open(P.source_file("600/x.cfg"), "rb") as f:
    check(f.read() == b"soc", "file source: the soc folder wins over common")
with open(os.path.join(shipped, "fake-device/files/600/x.cfg"), "wb") as f:
    f.write(b"device")
with open(P.source_file("600/x.cfg"), "rb") as f:
    check(f.read() == b"device", "file source: the device folder wins over soc")
check(P.shipped_data(600)["fex"] == prof["fex"] and P.shipped_data(999) == {}, "shipped_data is the merged shipped layers")
rc, out = dc("profile", "set", "600", "fex.tso", "off")
saved = json.load(open(os.path.join(user, "600.json")))
check(rc == 0 and saved["base_revision"] == 2 and saved["fex"] == {"tso": False} and "env" not in saved,
      "profile set keeps only the difference from the merged shipped data")
rc, out = dc("profile", "unset", "600", "fex.tso")
check(not os.path.exists(os.path.join(user, "600.json")), "profile unset of the last override leaves no user file")
rc, out = dc("profile", "show", "600")
check(out["effective"]["env.V"] == {"value": "device", "from": "shipped"}, "profile show: a device value counts as shipped")
P.render(600)
check(open(os.path.join(user, ".rendered/600.env")).read().startswith("device fake-device\n"),
      "the rendered file records the device")
for k in ("DUODECK_DEVICE", "DUODECK_SOC"):
    os.environ.pop(k, None)
    env.pop(k, None)
check(P.load(600)["profile"]["fex"] == {"tso": False, "multiblock": True}, "no device identity: the common layer only")

print("\n%d failed" % len(failures) if failures else "\nall passed")
sys.exit(1 if failures else 0)
