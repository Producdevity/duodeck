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

print("\n%d failed" % len(failures) if failures else "\nall passed")
sys.exit(1 if failures else 0)
