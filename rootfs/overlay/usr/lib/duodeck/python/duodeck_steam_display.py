# SPDX-License-Identifier: GPL-3.0-or-later
"""Steam owns the top panel's brightness while it runs: its slider shows what Steam last set, and it saves that level
as DisplayBrightness. A level written to the backlight behind its back leaves the slider wrong, and the next touch
jumps back. The bottom screen app therefore sends the level it wants for the top panel here, and Bridge has Steam's
own setter apply it: Steam writes the backlight, moves its slider and saves the level.
A line "<level> <max>" in the FIFO is one request. Without a Steam UI to ask, the level is written to the backlight."""
import glob
import math
import os
import select
import threading

# Steam's slider position (0 to 1) against the backlight as a fraction of its maximum: straight lines on a log scale
# through these points. Measured on the RG DS panel (Steam client 1793740892; within one level at 21 positions).
CURVE = ((0.0, 0.01), (0.5, 475 / 1600), (0.9, 1345 / 1600), (1.0, 1.0))


def slider_for_level(level, maximum):
    ratio = min(1.0, max(CURVE[0][1], level / maximum))
    for (s0, r0), (s1, r1) in zip(CURVE, CURVE[1:]):
        if ratio <= r1:
            return s0 + (s1 - s0) * math.log(ratio / r0) / math.log(r1 / r0)
    return 1.0


def level_for_slider(slider, maximum):
    for (s0, r0), (s1, r1) in zip(CURVE, CURVE[1:]):
        if slider <= s1:
            return round(maximum * r0 * (r1 / r0) ** ((slider - s0) / (s1 - s0)))
    return maximum


def parse(data):
    """The last complete request in data, as (level, max), or None."""
    request = None
    for line in data.decode("ascii", "replace").splitlines():
        words = line.split()
        if len(words) == 2 and all(w.isdigit() for w in words) and int(words[1]) > 0:
            request = (int(words[0]), int(words[1]))
    return request


class Bridge:
    SETTER = ("(window.SteamClient && SteamClient.System && SteamClient.System.Display) ?"
              " (SteamClient.System.Display.SetBrightness(%.6f), true) : false")

    def __init__(self, pipe, sessions, fifo, backlight="/sys/class/backlight"):
        self.pipe, self.sessions, self.backlight = pipe, sessions, backlight
        self.pending = {}  # evaluate id -> request, until Steam's page has answered
        self.lock = threading.Lock()
        if os.path.lexists(fifo):
            os.unlink(fifo)
        os.mkfifo(fifo, 0o600)
        # read-write, so the FIFO has a reader (and a writer's open succeeds) for as long as this runs
        self.fd = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)
        threading.Thread(target=self.run, daemon=True).start()

    def run(self):
        while True:
            select.select([self.fd], [], [])
            try:
                data = os.read(self.fd, 4096)
            except BlockingIOError:
                continue
            request = parse(data)
            if request:
                self.apply(*request)

    def apply(self, level, maximum):
        sessions = list(self.sessions)
        if not sessions:
            self.write(level, maximum)
            return
        expression = self.SETTER % slider_for_level(level, maximum)
        with self.lock:
            for session in sessions:
                self.pending[self.pipe.send("Runtime.evaluate", session, expression=expression)] = (level, maximum)

    def reply(self, message):
        """Takes the answer to a setter call; True when it was one. A page without Steam's client yet gets the
        level written to the backlight instead."""
        with self.lock:
            request = self.pending.pop(message.get("id"), None)
        if request is None:
            return False
        if (message.get("result") or {}).get("result", {}).get("value") is not True:
            self.write(*request)
        return True

    def write(self, level, maximum):
        panels = sorted(glob.glob(os.path.join(self.backlight, "*")))
        if not panels:
            return
        try:
            with open(os.path.join(panels[0], "max_brightness")) as f:
                top = int(f.read())
            with open(os.path.join(panels[0], "brightness"), "w") as f:
                f.write(str(round(level / maximum * top)))
        except (OSError, ValueError):
            pass
