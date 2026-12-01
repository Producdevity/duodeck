# SPDX-License-Identifier: GPL-3.0-or-later
"""duodeck-vpower: what it writes for each UPower state, with UPower replaced by a table."""
import importlib.machinery
import importlib.util
import os
import sys
import tempfile

here = os.path.dirname(os.path.abspath(__file__))
path = os.path.join(here, "..", "rootfs/overlay/usr/lib/duodeck/duodeck-vpower")
loader = importlib.machinery.SourceFileLoader("duodeck_vpower", path)
spec = importlib.util.spec_from_loader("duodeck_vpower", loader)
vp = importlib.util.module_from_spec(spec)
loader.exec_module(vp)

failures = []


def check(got, want, what):
    if got != want:
        failures.append("%s: got %r, want %r" % (what, got, want))


def r(state, percent=50.0, to_full=0, to_empty=0, on_battery=False):
    return {"state": state, "percent": percent, "to_full": to_full, "to_empty": to_empty, "on_battery": on_battery}


v = vp.values(r(1, 40.0, to_full=1800, to_empty=999))
check(v["battery_status"], "Charging", "charging status")
check(v["secs_until_battery_full"], 1800, "charging time to full")
check(v["secs_until_shutdown_request"], -1, "charging must not report a time to empty")
check(v["ac_status"], "Connected", "charging on AC")
check(v["battery_percent"], "40.00", "percent")

v = vp.values(r(2, 33.3, to_full=77, to_empty=5400, on_battery=True))
check(v["battery_status"], "Discharging", "discharging status")
check(v["secs_until_shutdown_request"], 5400, "discharging time to empty")
check(v["secs_until_battery_full"], -1, "discharging must not report a time to full")
check(v["ac_status"], "Disconnected", "on battery")

check(vp.values(r(1, 10.0, to_full=0))["secs_until_battery_full"], -1, "no estimate yet")
check(vp.values(r(4, 100.0))["battery_status"], "Full", "full")
check(vp.values(r(5))["battery_status"], "Not charging", "pending charge")

with tempfile.TemporaryDirectory() as d:
    vp.ROOT = d
    vp.readings = lambda: r(1, 12.0, to_full=600)
    vp.publish()
    got = {n: open(os.path.join(d, n)).read() for n in os.listdir(d)}
    check(sorted(got), ["ac_status", "battery_percent", "battery_status", "secs_until_battery_full",
                        "secs_until_shutdown_request"], "files written, no temporaries left")
    check(got.get("secs_until_battery_full"), "600\n", "file content")

for f in failures:
    print("FAIL", f)
sys.exit(1 if failures else 0)
