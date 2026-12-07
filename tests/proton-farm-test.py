# SPDX-License-Identifier: GPL-3.0-or-later
"""duodeck_proton_farm and its users in duodeck-components, on a fake Proton folder."""
import importlib.machinery
import importlib.util
import os
import subprocess
import sys
import tempfile
import time

sys.dont_write_bytecode = True
here = os.path.dirname(os.path.abspath(__file__))
overlay = os.path.join(here, "..", "rootfs/overlay")
pydir = os.path.join(overlay, "usr/lib/duodeck/python")
sys.path.insert(0, pydir)
import duodeck_proton_farm as F  # noqa: E402

failures = []


def check(got, want, what):
    if got != want:
        failures.append("%s: got %r, want %r" % (what, got, want))


def write(path, text, mtime=None):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)
    if mtime:
        os.utime(path, (mtime, mtime))


tmp = tempfile.mkdtemp()
real = os.path.join(tmp, "Proton 11.0 (ARM64)")
write(os.path.join(real, "proton"), "#!/usr/bin/env python3\n")
write(os.path.join(real, "version"), "1 proton-11.0-3-arm64\n")
write(os.path.join(real, "files/lib/wine/dxvk/aarch64-windows/d3d11.dll"), "proton d3d11")
write(os.path.join(real, "files/lib/wine/dxvk/aarch64-windows/d3d9.dll"), "proton d3d9")
write(os.path.join(real, "files/lib/wine/aarch64-windows/ntdll.dll"), "ntdll")
write(os.path.join(real, "files/bin-arm64/wineserver"), "server")
sarek = os.path.join(tmp, "sarek/arm64ec/d3d11.dll")
write(sarek, "sarek d3d11", mtime=1700000000)

root = os.path.join(tmp, "farms")
farm = os.path.join(root, "Proton 11.0 (ARM64).d3d11")
calls = []


def overlays():
    calls.append(1)
    return {"files/lib/wine/dxvk/aarch64-windows/d3d11.dll": sarek, "files/bin-arm64/wineserver": b"patched"}


inputs = [sarek, os.path.join(real, "files/bin-arm64/wineserver")]
check(F.build("d3d11-split", real, farm, overlays, inputs, "note"), farm, "build returns the farm")
dxvk = os.path.join(farm, "files/lib/wine/dxvk/aarch64-windows")
check(open(os.path.join(dxvk, "d3d11.dll")).read(), "sarek d3d11", "overlay file in place")
check(os.path.islink(os.path.join(dxvk, "d3d11.dll")), False, "overlay is a real file")
check(int(os.stat(os.path.join(dxvk, "d3d11.dll")).st_mtime), 1700000000, "overlay keeps the source's mtime")
check(os.readlink(os.path.join(dxvk, "d3d9.dll")), os.path.join(real, "files/lib/wine/dxvk/aarch64-windows/d3d9.dll"),
      "other files are links")
check(os.path.islink(os.path.join(farm, "files/lib/wine/aarch64-windows")), True, "untouched folders are one link")
server = os.path.join(farm, "files/bin-arm64/wineserver")
check((open(server).read(), os.stat(server).st_mode & 0o777), ("patched", 0o755), "contents are written executable")
check(F.kind(farm), "d3d11-split", "kind")
check(F.kind(real), None, "Proton's own folder is no farm")

ino = os.stat(os.path.join(farm, F.MARK)).st_ino
F.build("d3d11-split", real, farm, overlays, inputs, "note")
check((len(calls), os.stat(os.path.join(farm, F.MARK)).st_ino), (1, ino), "a current farm is not built again")
F.build("d3d11-split", real, farm, overlays, inputs, "other note")
check(len(calls), 2, "a changed note builds again")
os.utime(sarek, (1700000100, 1700000100))
F.build("d3d11-split", real, farm, overlays, inputs, "other note")
check(len(calls), 3, "a changed input builds again")

# prune: farms whose sources are gone and old layouts go; the kept farm and other folders stay
sarek2 = os.path.join(tmp, "sarek2.dll")
write(sarek2, "x")
other = F.build("sarek", real, os.path.join(root, "Proton 11.0 (ARM64)"),
                {"files/lib/wine/dxvk/aarch64-windows/d3d9.dll": sarek2})
old = os.path.join(root, "old")
os.makedirs(old)
os.symlink(os.path.join(real, "proton"), os.path.join(old, "proton"))
write(os.path.join(old, ".sarek-stamp"), "1\n")
os.makedirs(os.path.join(root, "unrelated"))
stale = os.path.join(root, "x.build.1")
os.makedirs(stale)
os.utime(stale, (time.time() - 7200, time.time() - 7200))
os.unlink(sarek2)
F.prune(root, keep=(farm,))
check(sorted(os.listdir(root)), sorted([os.path.basename(farm), "unrelated"]), "prune")
os.unlink(sarek)
F.prune(root, keep=(farm,))
check(os.path.isdir(farm), True, "prune keeps the farm it is told to")
F.prune(root)
check(os.path.isdir(farm), False, "prune removes a farm whose input is gone")

# the command line duodeck-sarek uses
write(sarek, "sarek d3d11")
res = subprocess.run([sys.executable, "-I", os.path.join(pydir, "duodeck_proton_farm.py"), "build", "sarek", real,
                      os.path.join(root, "cli"), "files/lib/wine/dxvk/aarch64-windows/d3d11.dll=" + sarek],
                     capture_output=True, text=True)
check((res.returncode, res.stdout.strip()), (0, os.path.join(root, "cli")), "command line build")
check(open(os.path.join(root, "cli/files/lib/wine/dxvk/aarch64-windows/d3d11.dll")).read(), "sarek d3d11",
      "command line overlay")
check(F.kind(os.path.join(root, "cli")), "sarek", "command line kind")

# duodeck-components: farms named after their stamp, removed when a component goes; one launcher template
os.environ.update(DUODECK_COMPONENTS_DIR=os.path.join(tmp, "components"), DUODECK_PYTHON_DIR=pydir,
                  HOME=tmp, STEAM_COMPAT_CLIENT_INSTALL_PATH=os.path.join(tmp, "Steam"))
loader = importlib.machinery.SourceFileLoader("dc", os.path.join(overlay, "usr/local/bin/duodeck-components"))
dc = importlib.util.module_from_spec(importlib.util.spec_from_loader("dc", loader))
loader.exec_module(dc)
comp = os.path.join(tmp, "components/store/dxvk/sarek-1.14.1/d3d11.dll")
write(comp, "component")
a = dc.build_farm(real, {"files/lib/wine/dxvk/aarch64-windows/d3d11.dll": comp})
check(os.path.dirname(a), os.path.join(tmp, "components/farms"), "components farm folder")
check(dc.build_farm(real, {"files/lib/wine/dxvk/aarch64-windows/d3d11.dll": comp}), a, "same components, same farm")
os.unlink(comp)
dc.gc_farms()
check(os.path.exists(a), False, "gc removes a farm of a removed component")
for command in ("launch", "launch-linux"):
    text = dc.launcher(command)
    check(('exec python3 "$c" %s --tool "${0%%/*}" -- "$@"' % command) in text, True, "launcher runs " + command)
    check(text.count("d3ddriverquery"), 1, "launcher answers Steam's Direct3D query (%s)" % command)
    res = subprocess.run(["sh", "-c", text, "proton", "d3ddriverquery"], capture_output=True)
    check(res.returncode, 1, "launcher exits 1 for the query (%s)" % command)

subprocess.run(["rm", "-rf", tmp])
if failures:
    print("\n".join(failures))
    sys.exit(1)
