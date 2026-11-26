#!/usr/bin/env python3
"""Compares two 24-bit BMPs written by the d3d tests: bmpdiff.py a.bmp b.bmp [diff.bmp]"""
import struct, sys

def load(path):
    d = open(path, 'rb').read()
    off, = struct.unpack_from('<I', d, 10)
    w, h = struct.unpack_from('<ii', d, 18)
    return w, h, d[off:off + w * h * 3], d[:off]

w, h, a, hdr = load(sys.argv[1])
_, _, b, _ = load(sys.argv[2])
diffs = [abs(x - y) for x, y in zip(a, b)]
px = [max(diffs[i:i + 3]) for i in range(0, len(diffs), 3)]
print('pixels=%d mean_abs=%.3f max=%d differ>2=%.2f%% differ>16=%.2f%% differ>64=%.2f%%' % (
    len(px), sum(diffs) / len(diffs), max(px),
    100.0 * sum(p > 2 for p in px) / len(px), 100.0 * sum(p > 16 for p in px) / len(px),
    100.0 * sum(p > 64 for p in px) / len(px)))
if len(sys.argv) > 3:
    open(sys.argv[3], 'wb').write(hdr + bytes(min(255, d * 4) for d in diffs))
