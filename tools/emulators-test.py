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
import time
import zipfile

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
    # RetroArch, melonDS, DraStic and PPSSPP as pacman would install them, without pulling their dependencies into
    # the image
    for name, version, exe in [("retroarch", "1.22.2-1", "/usr/bin/retroarch"), ("melonds", "1.1-1", "/usr/bin/melonDS"),
                               ("drastic", "2.5.2.2-1", "/usr/lib/drastic/drastic"),
                               ("ppsspp", "1.19.3-1", "/usr/bin/PPSSPPSDL")]:
        db = "/var/lib/pacman/local/%s-%s" % (name, version)
        os.makedirs(db, exist_ok=True)
        os.makedirs(os.path.dirname(exe), exist_ok=True)
        with open(db + "/desc", "w") as f:
            f.write("%%NAME%%\n%s\n\n%%VERSION%%\n%s\n\n" % (name, version))
        with open(exe, "w") as f:
            f.write("#!/bin/sh\nexit 0\n")
        os.chmod(exe, 0o755)
    os.makedirs("/usr/lib/drastic/system", exist_ok=True)
    open("/usr/lib/drastic/system/drastic_bios_arm9.bin", "w").close()
    os.makedirs("/usr/lib/duodeck", exist_ok=True)
    open("/usr/lib/duodeck/duodeck-drastic.so", "w").close()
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


def nro_file(title, author):
    """A Switch homebrew file: a program stub, then the asset section with a JPEG icon and the NACP."""
    from PIL import Image
    icon = io.BytesIO()
    Image.new("RGB", (256, 256), (200, 40, 40)).save(icon, "JPEG")
    nacp = bytearray(0x4000)
    nacp[:len(title)] = title.encode()
    nacp[0x200:0x200 + len(author)] = author.encode()
    head = bytearray(0x100)
    head[0x10:0x14] = b"NRO0"
    struct.pack_into("<I", head, 0x18, 0x100)
    icon = icon.getvalue()
    aset = b"ASET" + struct.pack("<I", 0) + struct.pack("<4Q", 0x38, len(icon), 0x38 + len(icon), len(nacp)) + b"\0" * 16
    return bytes(head) + aset + icon + bytes(nacp)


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
        names = {json.loads(e["value"])["id"]: json.loads(e["value"])["name"] for _, e in json.load(f) if e.get("value")}
    collections = {names[cid]: c["added"] for cid, c in local.items()}
    return shortcuts, collections


def main():
    install_overlay()

    # the user's view of the image builds
    ov = jcall("overview")
    by = {e["emulator"]: e for e in ov["emulators"]}
    check(by["melonds"]["current"] == "builtin" and by["melonds"]["builtin"]["upstream_version"] == "1.1",
          "overview: melonDS uses its 1.1 package")
    check(by["retroarch"]["current"] == "builtin" and by["ppsspp"]["current"] == "builtin",
          "overview: RetroArch and PPSSPP from their packages")
    check(by["azahar"]["current"] is None, "overview: Azahar not installed")
    check((by["melonds"].get("latest") or {}).get("version") == "1.1" and not by["melonds"]["latest"]["newer"]
          and by["melonds"]["builds_from_source"], "overview: newest melonDS release is 1.1, built from source, not newer")

    # a downloaded build, switching, rollback, removal
    res = jcall("install", "ppsspp", "stable")
    version = res["current"]
    check(version not in (None, "builtin") and res["previous"] == "builtin",
          "install PPSSPP into the store, builtin kept as rollback")
    store = HOME + "/.local/share/duodeck/emulators/ppsspp/" + version
    check(os.access(store + "/app/AppRun", os.X_OK), "store build unpacked")
    check(pwd.getpwuid(os.stat(store).st_uid).pw_name == "steam", "store files belong to steam")
    res = jcall("rollback", "ppsspp")
    check(res["current"] == "builtin" and res["previous"] == version, "rollback returns to the built-in build")
    rc, out = sh("/usr/local/bin/duodeck-emulators", "--json", "remove", "ppsspp", "builtin", user="steam", ok=(1,))
    check(json.loads(out)["error"]["code"] == "builtin", "the built-in build cannot be removed")
    res = jcall("remove", "ppsspp", version)
    check(res["current"] == "builtin" and not os.path.exists(store), "remove the downloaded build")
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
    check({"melonDS", "DraStic", "RetroArch", "PPSSPP", "PortMaster", "Test Game", "Second", "Blind Jump", "Ocean Pop"}
          <= set(shortcuts), "shortcuts for emulators, PortMaster and games")
    check("Hex" not in shortcuts and "notes" not in shortcuts,
          "no shortcuts for games whose emulator is missing or for other files")
    check(shortcuts["Test Game"]["exe"] == "/usr/local/bin/duodeck-emu" and
          shortcuts["Test Game"]["args"] == 'play "%s/nds/Test Game (Europe).nds"' % ROMS, "game shortcut runs duodeck-emu play")
    check(shortcuts["melonDS"]["args"] == "open melonds", "emulator shortcut runs duodeck-emu open")
    check(sorted(collections) == sorted(["Emulators", "Game Boy Advance", "Nintendo DS", "PlayStation Portable",
                                         "PortMaster"]), "collections: Emulators, one per system with games, PortMaster")
    check(len(collections["Nintendo DS"]) == 2 and len(collections["Emulators"]) == 4, "collection members")
    sh("/usr/local/bin/duodeck-ports-sync", "--art", user="steam")
    grid = CFG + "/grid"
    for name in ("melonDS", "Test Game", "Blind Jump"):
        a = shortcuts[name]["appid"]
        check(all(os.path.getsize("%s/%d%s.png" % (grid, a, s)) > 1000 for s in ("p", "", "_hero", "_logo")),
              "artwork for %s" % name)
    rc, _ = sh("/usr/local/bin/duodeck-ports-sync", "--check", user="steam", ok=(0, 1))
    check(rc == 0, "a second sync has nothing to do")

    os.remove(ROMS + "/nds/Second.nds")
    rc, _ = sh("/usr/local/bin/duodeck-ports-sync", "--check", user="steam", ok=(0, 1))
    check(rc == 1, "a removed game is noticed")
    sh("/usr/local/bin/duodeck-ports-sync", user="steam")
    shortcuts, collections = steam_state()
    check("Second" not in shortcuts and len(collections["Nintendo DS"]) == 1, "removed game leaves Steam")
    rc, out = sh("/usr/local/bin/duodeck-emu", "command", ROMS + "/gba/Blind Jump.gba", user="steam")
    check("-L /usr/lib/libretro/mgba_libretro.so" in out and "--fullscreen" in out, "GBA plays in RetroArch with mGBA")
    rc, out = sh("/usr/local/bin/duodeck-emu", "command", ROMS + "/nds/Test Game (Europe).nds", user="steam")
    check("/usr/lib/drastic/drastic " in out and "duodeck-drastic.so" in out, "DS game plays in DraStic, on two screens")
    game = ROMS + "/nds/Test Game (Europe).nds"
    sh("/usr/local/bin/duodeck-emu", "play", game, user="steam")
    dsv = HOME + "/.config/drastic/backup/Test Game (Europe).dsv"
    check(os.readlink(dsv) == ROMS + "/nds/Test Game (Europe).sav" and
          os.readlink(HOME + "/.config/drastic/system/drastic_bios_arm9.bin") == "/usr/lib/drastic/system/drastic_bios_arm9.bin" and
          os.path.isfile(HOME + "/.config/drastic/config/drastic.cfg"),
          "DraStic's save is the .sav beside the game, its settings are DuoDeck's")
    rc, out = sh("/usr/local/bin/duodeck-emulators", "--json", "config", "game_emulator.nds/Test Game (Europe).nds", "ppsspp",
                 user="steam", ok=(1,))
    check(json.loads(out)["error"]["code"] == "bad_value", "a game's emulator must be one of its system's")
    jcall("config", "game_emulator.nds/Test Game (Europe).nds", "melonds")
    rc, out = sh("/usr/local/bin/duodeck-emu", "command", game, user="steam")
    check("/usr/bin/melonDS -f " in out, "a DS game set to melonDS plays in melonDS")
    jcall("config", "game_emulator.nds/Test Game (Europe).nds", "default")
    write_rom("nds/Test Game (Europe).gba", b"\0" * 512)
    rc, out = sh("/usr/local/bin/duodeck-emu", "command", game, user="steam")
    check("/usr/bin/melonDS -f " in out, "a DS game with a GBA game beside it plays in melonDS (Slot-2)")
    os.remove(ROMS + "/nds/Test Game (Europe).gba")
    # the stand-ins for melonDS and RetroArch exit at once; only melonDS leaves its process ID for duodeck-gpu-clock
    clock = "/tmp/gpu-clock"
    os.makedirs(clock, exist_ok=True)
    os.chmod(clock, 0o777)
    jcall("config", "game_emulator.nds/Test Game (Europe).nds", "melonds")
    sh("/usr/local/bin/duodeck-emu", "play", game, user="steam", env={"DUODECK_GPU_CLOCK_DIR": clock})
    sh("/usr/local/bin/duodeck-emu", "play", ROMS + "/gba/Blind Jump.gba", user="steam",
       env={"DUODECK_GPU_CLOCK_DIR": clock})
    check(len(os.listdir(clock)) == 1, "melonDS asks for the highest GPU clock, RetroArch does not")

    cloud = CFG + "/cloudstorage/cloud-storage-namespace-1.json"
    with open(cloud) as f:
        entries = json.load(f)
    for cid, name in (("uc-oldgc", "Nintendo GameCube (Experimental)"), ("uc-oldwii", "Nintendo Wii (Experimental)")):
        entries.append(["user-collections." + cid, {"key": "user-collections." + cid, "timestamp": 1,
                                                    "value": json.dumps({"id": cid, "name": name, "added": [], "removed": []}),
                                                    "version": "7"}])
    with open(cloud, "w") as f:
        json.dump(entries, f)
    build = HOME + "/.local/share/duodeck/emulators/dolphin/2609b"
    os.makedirs(build + "/app/bin", exist_ok=True)
    with open(build + "/app/bin/dolphin-emu", "w") as f:
        f.write("#!/bin/sh\nexit 0\n")
    os.chmod(build + "/app/bin/dolphin-emu", 0o755)
    with open(build + "/build.json", "w") as f:
        json.dump({"version": "2609b", "upstream_version": "2609b", "name": "Dolphin 2609b"}, f)
    write_rom("gc/Disc.iso", b"\0" * 512)
    sh("chown", "-R", "steam:steam", HOME)
    rc, out = sh("/usr/local/bin/duodeck-ports-sync", "--dry-run", user="steam")
    check("rename collection Nintendo GameCube (Experimental)" in out and
          "remove collection Nintendo Wii (Experimental)" in out, "old Dolphin collections are renamed or removed")
    sh("/usr/local/bin/duodeck-ports-sync", user="steam")
    shortcuts, collections = steam_state()
    check("Dolphin" in shortcuts and "Dolphin (Experimental)" not in shortcuts, "Dolphin's shortcut has no suffix")
    check("Nintendo GameCube" in collections and len(collections["Nintendo GameCube"]) == 1 and
          not [n for n in collections if "Experimental" in n], "GameCube collection renamed, none left with the old name")
    with open(cloud) as f:
        stored = {k: e for k, e in json.load(f)}
    check(stored["user-collections.uc-oldwii"].get("is_deleted") and stored["user-collections.uc-oldwii"].get("version") == "7",
          "the empty old Wii collection is deleted")
    with open(CFG + "/cloudstorage/cloud-storage-namespace-1.modified.json") as f:
        check({"user-collections.uc-oldgc", "user-collections.uc-oldwii"} <= set(json.load(f)),
              "the changes are marked as modified for Steam to upload")
    rc, _ = sh("/usr/local/bin/duodeck-ports-sync", "--check", user="steam", ok=(0, 1))
    check(rc == 0, "nothing left to sync after the rename")

    res = jcall("available", "eden")
    check(res["releases"] and res["releases"][0]["verified"] == "sha256" and res["releases"][0]["format"] == "appimage"
          and res["releases"][0]["url"].startswith("https://") and "aarch64" in res["releases"][0]["url"],
          "Eden's Linux arm64 release is listed with a pinned sha256")
    check("switch" not in os.listdir(ROMS), "no Switch folder before Eden is installed")
    build = HOME + "/.local/share/duodeck/emulators/eden/0.2.1"
    os.makedirs(build + "/app", exist_ok=True)
    with open(build + "/app/AppRun", "w") as f:
        f.write("#!/bin/sh\nexit 0\n")
    os.chmod(build + "/app/AppRun", 0o755)
    with open(build + "/build.json", "w") as f:
        json.dump({"version": "0.2.1", "upstream_version": "0.2.1", "name": "Eden 0.2.1"}, f)
    write_rom("switch/Game.nsp", b"\0" * 512)
    write_rom("switch/Tool.nro", nro_file("Dummy Tool", "Somebody"))
    sh("chown", "-R", "steam:steam", HOME)
    sh("/usr/local/bin/duodeck-emulators", "games", user="steam")
    check(os.path.isfile(ROMS + "/switch/_readme.txt"), "Switch folder with a note once Eden is installed")
    check(os.path.isdir(HOME + "/Emulation/bios/switch/firmware"), "Switch keys and firmware folders")
    data = HOME + "/.local/share/eden"
    os.makedirs(data + "/keys")
    os.makedirs(data + "/nand/system/Contents/registered")
    sh("chown", "-R", "steam:steam", HOME)
    sh("python3", "-I", "-c", "import sys; sys.path.insert(0, '/usr/lib/duodeck/python'); import duodeck_emulators as E; "
       "E.eden_home()", user="steam")
    bios = HOME + "/Emulation/bios/switch"
    check(os.readlink(data + "/keys") == bios and
          os.readlink(data + "/nand/system/Contents/registered") == bios + "/firmware",
          "Eden's keys and firmware folders link to ~/Emulation/bios/switch")
    with zipfile.ZipFile(bios + "/My firmware.ZIP", "w") as z:
        z.writestr("a.nca", b"a" * 100)
        z.writestr("sub/B.NCA", b"b" * 100)
    with zipfile.ZipFile(bios + "/other.zip", "w") as z:
        z.writestr("readme.txt", b"x")
    sh("chown", "-R", "steam:steam", HOME)
    eden_home = ("import sys; sys.path.insert(0, '/usr/lib/duodeck/python'); import duodeck_emulators as E; E.eden_home()")
    sh("python3", "-I", "-c", eden_home, user="steam")
    check(sorted(os.listdir(bios + "/firmware")) == ["B.NCA", "a.nca"] and os.path.exists(bios + "/My firmware.ZIP"),
          "a firmware zip of any name is unpacked into firmware/ and kept")
    for f in os.listdir(bios + "/firmware"):
        os.unlink(bios + "/firmware/" + f)
    open(bios + "/firmware/own.nca", "wb").close()
    sh("python3", "-I", "-c", eden_home, user="steam")
    check(os.listdir(bios + "/firmware") == ["own.nca"], "firmware that is there is left alone")
    os.unlink(bios + "/firmware/own.nca")
    os.unlink(bios + "/My firmware.ZIP")
    sh("python3", "-I", "-c", eden_home, user="steam")
    check(os.listdir(bios + "/firmware") == [], "a zip that holds anything else is not unpacked")
    rc, out = sh("/usr/local/bin/duodeck-emu", "command", ROMS + "/switch/Game.nsp", user="steam")
    check("/app/AppRun -f -g " in out, "a Switch game starts in Eden, fullscreen")
    sh("/usr/local/bin/duodeck-ports-sync", user="steam")
    shortcuts, collections = steam_state()
    check("Eden" in shortcuts and "Game" in shortcuts and "Tool" in shortcuts and
          len(collections.get("Nintendo Switch", [])) == 2, "Eden and its games in Steam, in a Nintendo Switch collection")
    sys.path.insert(0, "/usr/lib/duodeck/python")
    import duodeck_emulator_art as art
    info = art.game_info(ROMS + "/switch/Tool.nro")
    check(info.get("title") == "Dummy Tool" and info.get("publisher") == "Somebody" and info["icon"].size == (256, 256),
          "a Switch homebrew file gives its title and icon")
    # --art returns at once while the job the sync started is waiting
    for _ in range(120):
        if all(os.path.exists("%s/%d%s.png" % (CFG + "/grid", shortcuts[n]["appid"], x)) for n in ("Tool", "Game") for x in ("p", "_hero")):
            break
        time.sleep(1)
    for name in ("Tool", "Game"):
        check(all(os.path.getsize("%s/%d%s.png" % (CFG + "/grid", shortcuts[name]["appid"], s)) > 1000
                  for s in ("p", "", "_hero", "_logo")), "artwork for the Switch file %s" % name)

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
