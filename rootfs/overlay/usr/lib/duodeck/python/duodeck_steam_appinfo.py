# SPDX-License-Identifier: GPL-3.0-or-later
"""Reads apps' "common" section (name, type, oslist) from Steam's binary appinfo.vdf (format versions 28 and 29)."""
import struct

MAGIC = {0x07564428: False, 0x07564429: True}
# per entry before the key-value data: state, update time, PICS token, SHA-1, change number, SHA-1 of the data
HEADER = 4 + 4 + 8 + 20 + 4 + 20


def _read(buf, pos, strings):
    out = {}
    while True:
        kind = buf[pos]
        pos += 1
        if kind == 8:
            return out, pos
        if strings is None:
            end = buf.index(b"\0", pos)
            key, pos = buf[pos:end].decode("utf-8", "replace"), end + 1
        else:
            key, pos = strings[struct.unpack_from("<I", buf, pos)[0]], pos + 4
        if kind == 0:
            out[key], pos = _read(buf, pos, strings)
        elif kind == 1:
            end = buf.index(b"\0", pos)
            out[key], pos = buf[pos:end].decode("utf-8", "replace"), end + 1
        elif kind in (2, 3, 4, 6):
            out[key], pos = struct.unpack_from("<i", buf, pos)[0], pos + 4
        elif kind in (7, 10):
            out[key], pos = struct.unpack_from("<q", buf, pos)[0], pos + 8
        else:
            raise ValueError("unknown value type %d" % kind)


def common(path, appids):
    """{appid: {"type", "oslist", "name"}} for the given app IDs found in the file. None when the file is missing or its
    format is not known."""
    try:
        with open(path, "rb") as f:
            buf = f.read()
        magic = struct.unpack_from("<I", buf, 0)[0]
        if magic not in MAGIC:
            return None
        pos, strings = 8, None
        if MAGIC[magic]:
            table = struct.unpack_from("<q", buf, 8)[0]
            count = struct.unpack_from("<I", buf, table)[0]
            strings, at = [], table + 4
            for _ in range(count):
                end = buf.index(b"\0", at)
                strings.append(buf[at:end].decode("utf-8", "replace"))
                at = end + 1
            pos = 16
            end_of_entries = table
        else:
            end_of_entries = len(buf)
        wanted = {int(a) for a in appids}
        out = {}
        while pos + 8 <= end_of_entries:
            appid, size = struct.unpack_from("<II", buf, pos)
            if appid == 0:
                break
            if appid in wanted:
                root, _ = _read(buf, pos + 8 + HEADER, strings)
                info = root.get("appinfo", root)
                section = info.get("common") or {}
                out[str(appid)] = {key: str(section.get(key, "")) for key in ("type", "oslist", "name")}
            pos += 8 + size
        return out
    except (OSError, ValueError, IndexError, struct.error):
        return None
