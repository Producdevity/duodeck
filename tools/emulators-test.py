# SPDX-License-Identifier: GPL-3.0-or-later
"""Run by tools/test-emulators.sh inside the test container, as root."""
import importlib.machinery
import importlib.util
import io
import json
import os
import pwd
import shutil
import struct
import subprocess
import sys

HOME = "/home/steam"
STEAM = HOME + "/.local/share/Steam"
ACCOUNT = 12345678
CFG = "%s/userdata/%d/config" % (STEAM, ACCOUNT)
ROMS = HOME + "/Emulation/roms"
failures = []


def check(cond, what):
    print(("ok    " if cond else "FAIL  ") + what)
    if not cond:
        failures.append(what)


def sh(*cmd, user=None, ok=(0,), env=None):
    full = dict(os.environ, **(env or {}))
    if user:
        cmd = ["runuser", "-u", user, "--", "env", "HOME=" + HOME] + list(cmd)
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=full)
    out = p.stdout.decode(errors="replace")
    if p.returncode not in ok:
        print(out)
        raise SystemExit("%s exited with %d" % (" ".join(cmd), p.returncode))
    return p.returncode, out


def jcall(*args):
    _, out = sh("/usr/local/bin/duodeck-emulators", "--json", *args, user="steam")
    return json.loads(out.strip().splitlines()[-1])


def install_overlay():
    for src, dst in [("usr/lib/duodeck/python", "/usr/lib/duodeck/python"),
                     ("usr/share/duodeck/emulators", "/usr/share/duodeck/emulators")]:
        shutil.copytree("/overlay/" + src, dst, dirs_exist_ok=True)
    for name in ("duodeck-emulators", "duodeck-emu", "duodeck-ports-sync"):
        shutil.copy("/overlay/usr/local/bin/" + name, "/usr/local/bin/" + name)
    try:
        pwd.getpwnam("steam")
    except KeyError:
        subprocess.run(["useradd", "-m", "steam"], check=True)
    # RetroArch as pacman would install it, without pulling its dependencies into the test image
    db = "/var/lib/pacman/local/retroarch-1.22.2-1"
    os.makedirs(db, exist_ok=True)
    with open(db + "/desc", "w") as f:
        f.write("%NAME%\nretroarch\n\n%VERSION%\n1.22.2-1\n\n")
    with open("/usr/bin/retroarch", "w") as f:
        f.write("#!/bin/sh\nexit 0\n")
    os.chmod("/usr/bin/retroarch", 0o755)
    os.makedirs("/usr/lib/libretro", exist_ok=True)
    open("/usr/lib/libretro/mgba_libretro.so", "w").close()


def nds_file(title):
    from PIL import Image
    banner = bytearray(0x840)
    banner[0:2] = b"\x01\x00"
    for i in range(512):
        banner[0x20 + i] = (i * 7) & 0xFF
    for i in range(16):
        struct.pack_into("<H", banner, 0x220 + 2 * i, (i * 2) | (31 - i * 2) << 10)
    text = title.encode("utf-16-le")
    banner[0x340:0x340 + len(text)] = text
    head = bytearray(0x200)
    head[0:12] = b"TESTGAME\0\0\0\0"
    struct.pack_into("<I", head, 0x68, 0x200)
    _ = Image
    return bytes(head + banner)


def pbp_file(title):
    from PIL import Image
    keys = b"TITLE\0\0\0"
    value = title.encode() + b"\0"
    value += b"\0" * (-len(value) % 4)
    sfo = b"\0PSF" + struct.pack("<IIII", 0x101, 20 + 16, 20 + 16 + len(keys), 1)
    sfo += struct.pack("<HHIII", 0, 0x0204, len(title) + 1, len(value), 0) + keys + value
    icon = io.BytesIO()
    Image.new("RGB", (144, 80), (200, 80, 40)).save(icon, "PNG")
    pic = io.BytesIO()
    Image.new("RGB", (480, 272), (20, 60, 160)).save(pic, "PNG")
    parts = [sfo, icon.getvalue(), b"", b"", pic.getvalue(), b"", b"DATA", b""]
    offs, pos = [], 40
    for p in parts:
        offs.append(pos)
        pos += len(p)
    return b"\0PBP" + struct.pack("<I", 0x10000) + struct.pack("<8I", *offs) + b"".join(parts)


def steam_fixture():
    os.makedirs(CFG + "/cloudstorage", exist_ok=True)
    os.makedirs(STEAM + "/config", exist_ok=True)
    with open(STEAM + "/config/loginusers.vdf", "w") as f:
        f.write('"users"\n{\n\t"%d"\n\t{\n\t\t"AccountName"\t\t"test"\n\t\t"Timestamp"\t\t"1700000000"\n\t}\n}\n'
                % (76561197960265728 + ACCOUNT))
    with open(CFG + "/localconfig.vdf", "w") as f:
        f.write('"UserLocalConfigStore"\n{\n\t"WebStorage"\n\t{\n\t}\n}\n')
    with open(CFG + "/cloudstorage/cloud-storage-namespaces.json", "w") as f:
        f.write('[[1,"7"]]')
    with open(CFG + "/cloudstorage/cloud-storage-namespace-1.json", "w") as f:
        f.write("[]")


def write_rom(rel, data):
    path = os.path.join(ROMS, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)
    return path


def sync_module():
    loader = importlib.machinery.SourceFileLoader("ports_sync", "/usr/local/bin/duodeck-ports-sync")
    spec = importlib.util.spec_from_loader("ports_sync", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


def steam_state():
    ps = sync_module()
    with open(CFG + "/shortcuts.vdf", "rb") as f:
        root, _ = ps.vdf_load(f.read())
    shortcuts = {}
    for item in root[0][2]:
        shortcuts[ps.get(item[2], "AppName").decode()] = {
            "appid": ps.get(item[2], "appid", 0), "exe": ps.unquote(ps.get(item[2], "Exe")),
            "args": ps.get(item[2], "LaunchOptions").decode(), "icon": ps.get(item[2], "icon").decode()}
    with open(CFG + "/localconfig.vdf", "rb") as f:
        local = ps.local_collections(f.read())
    with open(CFG + "/cloudstorage/cloud-storage-namespace-1.json") as f:
        names = {json.loads(e["value"])["id"]: json.loads(e["value"])["name"] for _, e in json.load(f)}
    collections = {names[cid]: c["added"] for cid, c in local.items()}
    return shortcuts, collections


def main():
    install_overlay()

    # image build: the pinned melonDS, unpacked, no user involved
    sh("/usr/local/bin/duodeck-emulators", "install", "--system", "melonds", "image")
    info = json.load(open("/usr/lib/duodeck/emulators/melonds/build.json"))
    check(info["version"] == "1.1" and os.access("/usr/lib/duodeck/emulators/melonds/1.1/AppRun", os.X_OK),
          "image install of melonDS 1.1 unpacked to /usr/lib/duodeck/emulators/melonds/1.1")
    # the user's view of the image builds
    ov = jcall("overview")
    by = {e["emulator"]: e for e in ov["emulators"]}
    check(by["melonds"]["current"] == "builtin" and by["melonds"]["builtin"]["upstream_version"] == "1.1",
          "overview: melonDS uses the built-in 1.1")
    check(by["retroarch"]["current"] == "builtin", "overview: RetroArch from its package")
    check(by["ppsspp"]["current"] is None and by["azahar"]["current"] is None, "overview: PPSSPP and Azahar not installed")
    check((by["melonds"].get("latest") or {}).get("version") == "1.1" and not by["melonds"]["latest"]["newer"],
          "overview: newest melonDS release is 1.1 and is not newer than the built-in one")

    # a downloaded build, switching, rollback, removal
    res = jcall("install", "melonds", "1.1")
    check(res["current"] == "1.1" and res["previous"] == "builtin", "install melonds 1.1 into the store, builtin kept as rollback")
    check(os.access(HOME + "/.local/share/duodeck/emulators/melonds/1.1/app/AppRun", os.X_OK), "store build unpacked")
    check(pwd.getpwuid(os.stat(HOME + "/.local/share/duodeck/emulators/melonds/1.1").st_uid).pw_name == "steam",
          "store files belong to steam")
    res = jcall("rollback", "melonds")
    check(res["current"] == "builtin" and res["previous"] == "1.1", "rollback returns to the built-in build")
    rc, out = sh("/usr/local/bin/duodeck-emulators", "--json", "remove", "melonds", "builtin", user="steam", ok=(1,))
    check(json.loads(out)["error"]["code"] == "builtin", "the built-in build cannot be removed")
    res = jcall("remove", "melonds", "1.1")
    check(res["current"] == "builtin" and not os.path.exists(HOME + "/.local/share/duodeck/emulators/melonds/1.1"),
          "remove the downloaded build")
    rc, out = sh("/usr/local/bin/duodeck-emulators", "--json", "install", "ppsspp", "9.9", user="steam", ok=(1,))
    check(json.loads(out)["error"]["code"] == "not_available", "unknown release is refused")
    res = jcall("config", "auto_update.melonds", "on")
    check(res["auto_update"]["melonds"] is True, "config auto_update")

    # library sync from a fixture Steam account
    steam_fixture()
    sh("/usr/local/bin/duodeck-emulators", "games", user="steam")
    check(os.path.isfile(ROMS + "/nds/_readme.txt") and os.path.isdir(HOME + "/Emulation/bios"),
          "game folders created with a note")
    write_rom("nds/Test Game (Europe).nds", nds_file("Test Game\nA subtitle\nSomebody"))
    write_rom("nds/Second.nds", nds_file("Second"))
    write_rom("gba/Blind Jump.gba", b"\0" * 512)
    write_rom("psp/Ocean/EBOOT.PBP", pbp_file("Ocean Pop"))
    write_rom("psp/Ocean/PARAM.PBP", b"\0" * 64)
    write_rom("n3ds/Hex.3dsx", b"3DSX")
    write_rom("nds/notes.txt", b"not a game")
    sh("chown", "-R", "steam:steam", HOME)
    rc, out = sh("/usr/local/bin/duodeck-ports-sync", user="steam")
    print(out)
    shortcuts, collections = steam_state()
    check({"melonDS", "RetroArch", "PortMaster", "Test Game", "Second", "Blind Jump"} <= set(shortcuts),
          "shortcuts for emulators, PortMaster and games")
    check("Hex" not in shortcuts and "Ocean Pop" not in shortcuts and "notes" not in shortcuts,
          "no shortcuts for games whose emulator is missing or for other files")
    check(shortcuts["Test Game"]["exe"] == "/usr/local/bin/duodeck-emu" and
          shortcuts["Test Game"]["args"] == 'play "%s/nds/Test Game (Europe).nds"' % ROMS, "game shortcut runs duodeck-emu play")
    check(shortcuts["melonDS"]["args"] == "open melonds", "emulator shortcut runs duodeck-emu open")
    check(sorted(collections) == sorted(["Emulators", "Game Boy Advance", "Nintendo DS", "PortMaster"]),
          "collections: Emulators, one per system with games, PortMaster")
    check(len(collections["Nintendo DS"]) == 2 and len(collections["Emulators"]) == 2, "collection members")
    sh("/usr/local/bin/duodeck-ports-sync", "--art", user="steam")
    grid = CFG + "/grid"
    for name in ("melonDS", "Test Game", "Blind Jump"):
        a = shortcuts[name]["appid"]
        check(all(os.path.getsize("%s/%d%s.png" % (grid, a, s)) > 1000 for s in ("p", "", "_hero", "_logo")),
              "artwork for %s" % name)
    rc, _ = sh("/usr/local/bin/duodeck-ports-sync", "--check", user="steam", ok=(0, 1))
    check(rc == 0, "a second sync has nothing to do")

    # install PPSSPP's state by hand: a game appears once its emulator is there
    os.remove(ROMS + "/nds/Second.nds")
    rc, _ = sh("/usr/local/bin/duodeck-ports-sync", "--check", user="steam", ok=(0, 1))
    check(rc == 1, "a removed game is noticed")
    sh("/usr/local/bin/duodeck-ports-sync", user="steam")
    shortcuts, collections = steam_state()
    check("Second" not in shortcuts and len(collections["Nintendo DS"]) == 1, "removed game leaves Steam")
    rc, out = sh("/usr/local/bin/duodeck-emu", "command", ROMS + "/gba/Blind Jump.gba", user="steam")
    check("-L /usr/lib/libretro/mgba_libretro.so" in out and "--fullscreen" in out, "GBA plays in RetroArch with mGBA")
    rc, out = sh("/usr/local/bin/duodeck-emu", "command", ROMS + "/nds/Test Game (Europe).nds", user="steam")
    check("/usr/lib/duodeck/emulators/melonds/1.1/AppRun" in out and " -f " in out, "DS game plays in melonDS")

    if os.path.isdir("/art"):
        for name, s in shortcuts.items():
            for suffix in ("p", "", "_hero", "_logo"):
                src = "%s/%d%s.png" % (grid, s["appid"], suffix)
                if os.path.exists(src):
                    shutil.copy(src, "/art/%s%s.png" % (name.replace(" ", "_"), suffix or "_wide"))
    print("\n%d failures" % len(failures))
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
