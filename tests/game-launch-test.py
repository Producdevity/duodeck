# SPDX-License-Identifier: GPL-3.0-or-later
"""game-launch: one start per Steam game action, again after Steam starts a new console log; a list is stale once a
program file is gone or changed size, not when a prefix file did; of a file a process maps, the pages it touched;
runtime copies that a process holds locked are kept, the others deleted."""
import importlib.machinery
import importlib.util
import mmap
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time

sys.dont_write_bytecode = True
here = os.path.dirname(os.path.abspath(__file__))
home = tempfile.mkdtemp()
os.environ["HOME"] = home
path = os.path.join(here, "..", "rootfs/overlay/usr/lib/duodeck/game-launch")
loader = importlib.machinery.SourceFileLoader("game_launch", path)
spec = importlib.util.spec_from_loader("game_launch", loader)
gl = importlib.util.module_from_spec(spec)
loader.exec_module(gl)

failures = []


def check(got, want, what):
    if got != want:
        failures.append("%s: got %r, want %r" % (what, got, want))


def task(appid, action, name):
    return '[2026-12-08 01:49:25] GameAction [AppID %d, ActionID %d] : LaunchApp changed task to %s with ""\n' % (
        appid, action, name)


os.makedirs(os.path.dirname(gl.CONSOLE))
with open(gl.CONSOLE, "w") as f:
    f.write(task(10, 1, "Completed"))
seen = []
threading.Thread(target=lambda: [seen.append(a) for a in gl.launches(tick=0.4) if a], daemon=True).start()
time.sleep(0.5)
with open(gl.CONSOLE, "a") as f:
    f.write(task(2379780, 3, "CheckShaderDepotManifest") + "[x] Loaded Config\n" + task(2379780, 3, "Completed"))
time.sleep(0.6)
check(seen, [2379780], "start logged after the watch began")
os.remove(gl.CONSOLE)
with open(gl.CONSOLE, "w") as f:
    f.write(task(2379780, 3, "CheckShaderDepotManifest"))
time.sleep(0.6)
check(seen, [2379780, 2379780], "same action id after a Steam restart")
ticks = gl.launches(tick=0)
check(next(ticks), None, "tick")


def write(p, size):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "wb") as f:
        f.write(b"\0" * size)


if hasattr(os, "posix_fadvise"):
    game = os.path.join(gl.LIBRARY, "steamapps/common/Game/game.bin")
    reg = os.path.join(gl.LIBRARY, "steamapps/compatdata/7/pfx/user.reg")
    write(game, 3 * gl.PAGE)
    write(reg, gl.PAGE)
    os.makedirs(gl.CACHE)
    lst = os.path.join(gl.CACHE, "7.list")
    with open(lst, "w") as f:
        f.write("F\t%s\t%d\t0:1,2:1\nF\t%s\t%d\t0:1\n" % (game, 3 * gl.PAGE, reg, 2 * gl.PAGE))
    check(gl.prefetch(7), True, "list whose prefix file changed size")
    with open(lst, "a") as f:
        f.write("F\t%s\t%d\t0:1\n" % (game, 2 * gl.PAGE))
    check(gl.prefetch(7), False, "list whose program file changed size")
    with open(lst, "w") as f:
        f.write("F\t%s\t1\t0:1\n" % os.path.join(gl.LIBRARY, "steamapps/compatdata/7/pfx/gone"))
    check(gl.prefetch(7), True, "list with a missing prefix file")
    with open(lst, "a") as f:
        f.write("F\t%s\t1\t0:1\n" % os.path.join(home, "gone"))
    check(gl.prefetch(7), False, "list with a missing program file")
check(gl.prefetch(8), False, "no list")
exe = os.path.realpath(sys.executable)
check(gl.resident(exe)[1], os.stat(exe).st_size, "size of a file of another owner")
check(gl.page_runs({5, 1, 2, 3, 9}), [(1, 3), (5, 1), (9, 1)], "page runs")
if os.path.exists("/proc/self/pagemap"):
    data = os.path.join(home, "mapped.bin")
    write(data, 64 * gl.PAGE)
    with open(data, "rb") as f:
        m = mmap.mmap(f.fileno(), 0, prot=mmap.PROT_READ)
        touched = m[0] + m[32 * gl.PAGE]
        pages = {}
        paths = gl.mapped(os.getpid(), {os.stat(data).st_dev}, pages, {})
        m.close()
    check(data in paths, True, "mapped file listed")
    # The kernel maps up to 64 KB of cached pages around each fault, so page 20 stays unmapped.
    got = pages.get(data, set())
    check((0 in got, 32 in got, 20 in got), (True, True, False), "pages a process touched")

var = os.path.join(gl.LIBRARY, "steamapps/common/SteamLinuxRuntime_4-arm64/var")
for name in ("tmp-OLD", "tmp-USED"):
    write(os.path.join(var, name, "usr/.ref"), 0)
    os.symlink("usr/.ref", os.path.join(var, name, ".ref"))
write(os.path.join(var, ".ref"), 0)
holder = subprocess.Popen([sys.executable, "-c", "import fcntl, os, sys, time\n"
                           "fd = os.open(sys.argv[1], os.O_RDWR)\nfcntl.lockf(fd, fcntl.LOCK_EX)\n"
                           "print('held', flush=True)\ntime.sleep(30)", os.path.join(var, "tmp-USED/.ref")],
                          stdout=subprocess.PIPE, text=True)
holder.stdout.readline()
gl.collect_runtime_copies()
holder.kill()
holder.wait()
check(sorted(os.listdir(var)), [".ref", "tmp-USED"], "copies left after collection")
shutil.rmtree(home)

if failures:
    print("\n".join(failures))
    sys.exit(1)
