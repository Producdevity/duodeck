# SPDX-License-Identifier: GPL-3.0-or-later
"""boot-hotkey: when it says the button is held, with the evdev reads replaced by a script."""
import importlib.machinery
import importlib.util
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
path = os.path.join(here, "..", "rootfs/overlay/usr/lib/duodeck/desktop/boot-hotkey")
loader = importlib.machinery.SourceFileLoader("boot_hotkey", path)
spec = importlib.util.spec_from_loader("boot_hotkey", loader)
hk = importlib.util.module_from_spec(spec)
loader.exec_module(hk)
hk.HOLD_SECONDS = 0.3
hk.POLL_SECONDS = 0.05
failures = []


def check(got, want, what):
    if got != want:
        failures.append("%s: got %r, want %r" % (what, got, want))


def run(states, nodes=("/dev/input/event8",)):
    """states: what held() returns on each look, then False once they run out"""
    seq = list(states)
    hk.devices = lambda: list(nodes)

    def held(node):
        if isinstance(seq[0] if seq else False, Exception):
            raise seq.pop(0)
        return seq.pop(0) if seq else False
    hk.held = held
    return hk.main()


check(run([]), 1, "nothing held: no wait, exit 1")
check(run([True] * 50), 0, "held throughout")
check(run([True, True, False]), 1, "released before a second")
check(run([False, True, True, True, True, True, True, True]), 1, "pressed only after the first look")
hk.devices = lambda: ["/dev/input/gone", "/dev/input/ok"]


def held_by_node(node):
    if node.endswith("gone"):
        raise OSError("no such device")
    return True


hk.held = held_by_node
check(hk.main(), 0, "a read error on one node does not stop the other")
check(run([], nodes=()), 1, "no source device")
check(hk.EVIOCGKEY, 0x80604518, "ioctl number for 96 bytes")

for f in failures:
    print("FAIL", f)
sys.exit(1 if failures else 0)
