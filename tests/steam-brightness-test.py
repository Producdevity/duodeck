# SPDX-License-Identifier: GPL-3.0-or-later
"""duodeck-steam-brightness: Steam's saved DisplayBrightness follows the panel's level, and config.vdf is edited in place.
duodeck_steam_display: the slider curve and the requests the bottom screen app sends to Steam."""
import importlib.machinery
import importlib.util
import os
import sys
import tempfile
import time
from pathlib import Path

here = os.path.dirname(os.path.abspath(__file__))
sys.path.append(os.path.join(here, "..", "rootfs/overlay/usr/lib/duodeck/python"))
path = os.path.join(here, "..", "rootfs/overlay/usr/local/bin/duodeck-steam-brightness")
loader = importlib.machinery.SourceFileLoader("duodeck_steam_brightness", path)
spec = importlib.util.spec_from_loader("duodeck_steam_brightness", loader)
sb = importlib.util.module_from_spec(spec)
loader.exec_module(sb)
import duodeck_steam_config as cfg  # noqa: E402
import duodeck_steam_display as disp  # noqa: E402

failures = []


def check(got, want, what):
    if got != want:
        failures.append("%s: got %r, want %r" % (what, got, want))


STEAM = '"InstallConfigStore"\n{\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n%s\t\t\t}\n\t\t}\n\t}\n}\n'
SYSTEM = '\t\t\t\t"System"\n\t\t\t\t{\n\t\t\t\t\t"IdleSuspendACSeconds"\t\t"3600"\n%s\t\t\t\t}\n'
KEY = "\t\t\t\t\t\"DisplayBrightness\"\t\t\"%s\"\n"

# the saved level is replaced, and the rest of the file is left as it was
text = STEAM % (SYSTEM % (KEY % "1"))
out = cfg.set_value(text, sb.PATH, sb.KEY, "0.3786")
check(out, STEAM % (SYSTEM % (KEY % "0.3786")), "replace the saved level")
check(cfg.get_value(out, sb.PATH, sb.KEY), "0.3786", "read it back")

# no saved level: it goes into the System block, with the indentation Steam uses
out = cfg.set_value(STEAM % (SYSTEM % ""), sb.PATH, sb.KEY, "0.5")
check(out, STEAM % (SYSTEM % (KEY % "0.5")), "add to System")

# no System block, and no Steam block
out = cfg.set_value(STEAM % "", sb.PATH, sb.KEY, "0.5")
check(cfg.get_value(out, sb.PATH, sb.KEY), "0.5", "create System")
out = cfg.set_value('"InstallConfigStore"\n{\n}\n', sb.PATH, sb.KEY, "0.5")
check(cfg.get_value(out, sb.PATH, sb.KEY), "0.5", "create Software to System")
check(cfg.parse(out).get("InstallConfigStore").get("Software").get("Valve").get("Steam").get("System").get(sb.KEY), "0.5",
      "created path parses")


def run(level, saved):
    """main() on a config with the given saved level, for a panel at the given level; the file afterwards."""
    with tempfile.TemporaryDirectory() as root:
        panel = Path(root, "panel")
        panel.mkdir()
        (panel / "brightness").write_text("%d\n" % level)
        (panel / "max_brightness").write_text("1600\n")
        steam = Path(root, "steam/config")
        steam.mkdir(parents=True)
        body = STEAM % (SYSTEM % (KEY % saved if saved else ""))
        (steam / "config.vdf").write_text(body)
        real = sb.glob.glob
        sb.glob.glob = lambda pattern: [str(panel)]
        try:
            sb.main(str(steam.parent))
        finally:
            sb.glob.glob = real
        return (steam / "config.vdf").read_text(), body


out, body = run(208, "1")
check(cfg.get_value(out, sb.PATH, sb.KEY), "0.130312", "a stale 100 % becomes the panel's 13 %")
check(int(float(cfg.get_value(out, sb.PATH, sb.KEY)) * 1600), 208, "Steam's truncation gives the level")
out, body = run(208, None)
check(cfg.get_value(out, sb.PATH, sb.KEY), "0.130312", "no saved level")
out, body = run(1600, "1")
check(out, body, "100 % stays")
out, body = run(475, "0.296875")
check(out, body, "a saved level that gives the panel's level stays")
out, body = run(476, "0.296875")
check(cfg.get_value(out, sb.PATH, sb.KEY), "0.297812", "one level off is replaced")
for level in (16, 17, 480, 1599):
    out, body = run(level, None)
    check(int(float(cfg.get_value(out, sb.PATH, sb.KEY)) * 1600), level, "level %d" % level)

# Steam's slider against the level it sets, read from the panel at 21 positions
MEASURED = [16, 22, 31, 44, 62, 87, 122, 171, 241, 338, 475, 541, 616, 702, 800, 911, 1037, 1181, 1345, 1467, 1600]
for i, level in enumerate(MEASURED):
    got = disp.level_for_slider(i / 20, 1600)
    check(abs(got - level) <= 1, True, "slider %.2f gives level %d, curve says %d" % (i / 20, level, got))
    check(abs(disp.level_for_slider(disp.slider_for_level(level, 1600), 1600) - level) <= 1, True, "round trip %d" % level)
check(disp.slider_for_level(16, 1600), 0.0, "lowest level")
check(disp.slider_for_level(1600, 1600), 1.0, "highest level")
check(disp.slider_for_level(1, 1600), 0.0, "below the lowest level")
check(abs(disp.slider_for_level(208, 1600) - 0.378423) < 0.001, True, "13 % is where Steam showed it")

check(disp.parse(b"208 1600\n"), (208, 1600), "one request")
check(disp.parse(b"208 1600\n300 1600\n77"), (300, 1600), "the last complete request wins")
check(disp.parse(b"junk\n1 2 3\n-5 10\n5 0\n"), None, "malformed lines")


class FakePipe:
    def __init__(self):
        self.sent = []

    def send(self, method, session=None, **params):
        self.sent.append((method, session, params))
        return len(self.sent)


def bridge(sessions):
    root = tempfile.mkdtemp()
    panel = Path(root, "backlight/panel")
    panel.mkdir(parents=True)
    (panel / "brightness").write_text("100\n")
    (panel / "max_brightness").write_text("1600\n")
    pipe = FakePipe()
    return disp.Bridge(pipe, sessions, os.path.join(root, "fifo"), os.path.join(root, "backlight")), pipe, panel


b, pipe, panel = bridge({"s1"})
b.apply(208, 1600)
check(len(pipe.sent), 1, "one evaluate per Steam page")
check(pipe.sent[0][0:2], ("Runtime.evaluate", "s1"), "evaluate in the page")
check("SetBrightness(0.378" in pipe.sent[0][2]["expression"], True, "the setter gets the slider position")
check(b.reply({"id": 1, "result": {"result": {"value": True}}}), True, "the answer is taken")
check(panel.joinpath("brightness").read_text(), "100\n", "Steam wrote it, not this")
b.apply(300, 1600)
check(b.reply({"id": 2, "result": {"result": {"value": False}}}), True, "a page without Steam's client answers")
check(panel.joinpath("brightness").read_text(), "300", "so the level goes to the backlight")
check(b.reply({"id": 99}), False, "other answers are left alone")
b, pipe, panel = bridge(set())
b.apply(208, 1600)
check((pipe.sent, panel.joinpath("brightness").read_text()), ([], "208"), "no Steam page: the backlight is written")
os.write(b.fd, b"150 1600\n")
for _ in range(100):
    if panel.joinpath("brightness").read_text() == "150":
        break
    time.sleep(0.02)
check(panel.joinpath("brightness").read_text(), "150", "a request through the FIFO")

if failures:
    print("\n".join(failures))
    sys.exit(1)
