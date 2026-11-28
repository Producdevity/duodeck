# SPDX-License-Identifier: GPL-3.0-or-later
"""Steam artwork for emulators and games, made on the device from what is already there: an emulator's own icon,
and for games the icon and title inside the game file (DS banner, 3DS SMDH, PSP ICON0/PIC1/PARAM.SFO), otherwise a
card in the system's colour with the game's name. Nothing is downloaded."""
import io
import os
import struct
import zipfile

from PIL import Image, ImageDraw, ImageEnhance, ImageFilter, ImageFont

VERSION = 1
CAPSULE, HERO, LOGO, WIDE = 0, 1, 2, 3
FONTS = [os.path.expanduser("~/.local/share/Steam/clientui/fonts/GoNotoKurrent-Bold.ttf"),
         "/usr/share/fonts/liberation/LiberationSans-Bold.ttf",
         "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf"]
ICON_DIRS = ["/usr/share/icons/hicolor/512x512/apps", "/usr/share/icons/hicolor/256x256/apps",
             "/usr/share/icons/hicolor/scalable/apps", "/usr/share/pixmaps"]


# ---------------------------------------------------------------- what is inside the game files

def nds_info(path):
    """{title, subtitle, icon} from a DS game's banner."""
    with open(path, "rb") as f:
        head = f.read(0x200)
        if len(head) < 0x200:
            return None
        off = struct.unpack_from("<I", head, 0x68)[0]
        if not off:
            return None
        f.seek(off)
        banner = f.read(0x840)
    if len(banner) < 0x840:
        return None
    pal = [struct.unpack_from("<H", banner, 0x220 + 2 * i)[0] for i in range(16)]
    pal = [((c & 31) * 255 // 31, (c >> 5 & 31) * 255 // 31, (c >> 10 & 31) * 255 // 31, 0 if i == 0 else 255)
           for i, c in enumerate(pal)]
    icon = Image.new("RGBA", (32, 32))
    px = icon.load()
    for tile in range(16):
        for i in range(32):
            b = banner[0x20 + tile * 32 + i]
            y, x = tile // 4 * 8 + i // 4, tile % 4 * 8 + i % 4 * 2
            px[x, y], px[x + 1, y] = pal[b & 15], pal[b >> 4]
    text = banner[0x340:0x440].decode("utf-16-le", "replace").split("\0")[0].strip()
    lines = [l.strip() for l in text.split("\n") if l.strip()]
    if not lines:
        return {"icon": icon}
    return {"title": lines[0], "subtitle": " ".join(lines[1:-1]) if len(lines) > 2 else None,
            "publisher": lines[-1] if len(lines) > 1 else None, "icon": icon}


def smdh_info(data):
    if data[:4] != b"SMDH" or len(data) < 0x36C0:
        return None
    entry = 0x8 + 0x200  # English
    title = data[entry:entry + 0x80].decode("utf-16-le", "replace").split("\0")[0].strip()
    long = data[entry + 0x80:entry + 0x180].decode("utf-16-le", "replace").split("\0")[0].strip()
    publisher = data[entry + 0x180:entry + 0x200].decode("utf-16-le", "replace").split("\0")[0].strip()
    icon = Image.new("RGBA", (48, 48))
    px = icon.load()
    for t in range(36):
        for i in range(64):
            x = (i & 1) | (i >> 1 & 2) | (i >> 2 & 4)
            y = (i >> 1 & 1) | (i >> 2 & 2) | (i >> 3 & 4)
            c = struct.unpack_from("<H", data, 0x24C0 + (t * 64 + i) * 2)[0]
            px[t % 6 * 8 + x, t // 6 * 8 + y] = ((c >> 11) * 255 // 31, (c >> 5 & 63) * 255 // 63,
                                                 (c & 31) * 255 // 31, 255)
    return {"title": title or long, "subtitle": long if long != title else None, "publisher": publisher or None,
            "icon": icon}


def n3dsx_info(path):
    with open(path, "rb") as f:
        head = f.read(44)
        if head[:4] != b"3DSX" or struct.unpack_from("<H", head, 4)[0] <= 32:
            return None
        off, size = struct.unpack_from("<II", head, 32)
        f.seek(off)
        return smdh_info(f.read(size))


def sfo_title(data):
    if data[:4] != b"\0PSF":
        return None
    keys, values, count = struct.unpack_from("<III", data, 8)
    for i in range(count):
        koff, fmt, length, _, voff = struct.unpack_from("<HHIII", data, 20 + i * 16)
        key = data[keys + koff:data.index(b"\0", keys + koff)]
        if key == b"TITLE":
            return data[values + voff:values + voff + length].split(b"\0")[0].decode("utf-8", "replace").strip()
    return None


def png(data):
    try:
        img = Image.open(io.BytesIO(data))
        img.load()
        return img.convert("RGBA")
    except Exception:
        return None


def pbp_info(path):
    with open(path, "rb") as f:
        head = f.read(40)
        if head[:4] != b"\0PBP":
            return None
        offs = list(struct.unpack_from("<8I", head, 8)) + [os.fstat(f.fileno()).st_size]

        def part(i):
            if offs[i + 1] <= offs[i] or offs[i + 1] - offs[i] > 8 << 20:
                return b""
            f.seek(offs[i])
            return f.read(offs[i + 1] - offs[i])

        return {"title": sfo_title(part(0)), "icon": png(part(1)) if part(1) else None,
                "background": png(part(4)) if part(4) else None}


def iso_files(path, wanted):
    """{name: bytes} of the files under PSP_GAME in an ISO 9660 image."""
    out = {}
    with open(path, "rb") as f:
        f.seek(16 * 2048)
        pvd = f.read(2048)
        if pvd[1:6] != b"CD001":
            return out

        def listing(lba, size):
            f.seek(lba * 2048)
            data = f.read(min(size, 1 << 20))
            i, items = 0, {}
            while i < len(data):
                n = data[i]
                if n == 0:
                    i = (i // 2048 + 1) * 2048
                    continue
                elba, esize = struct.unpack_from("<I", data, i + 2)[0], struct.unpack_from("<I", data, i + 10)[0]
                name = data[i + 33:i + 33 + data[i + 32]].decode("ascii", "replace").split(";")[0].upper()
                items[name] = (elba, esize, data[i + 25] & 2)
                i += n
            return items

        root = listing(struct.unpack_from("<I", pvd, 158)[0], struct.unpack_from("<I", pvd, 166)[0])
        game = root.get("PSP_GAME")
        if not game:
            return out
        for name, (lba, size, is_dir) in listing(game[0], game[1]).items():
            if name in wanted and not is_dir and size < 8 << 20:
                f.seek(lba * 2048)
                out[name] = f.read(size)
    return out


def iso_info(path):
    files = iso_files(path, {"PARAM.SFO", "ICON0.PNG", "PIC1.PNG"})
    if not files:
        return None
    return {"title": sfo_title(files.get("PARAM.SFO", b"")),
            "icon": png(files["ICON0.PNG"]) if "ICON0.PNG" in files else None,
            "background": png(files["PIC1.PNG"]) if "PIC1.PNG" in files else None}


def game_info(path):
    """Whatever the game file says about itself; {} when it says nothing readable."""
    lower = path.lower()
    try:
        if lower.endswith((".nds", ".dsi")):
            info = nds_info(path)
        elif lower.endswith(".3dsx"):
            info = n3dsx_info(path)
        elif lower.endswith(".pbp"):
            info = pbp_info(path)
        elif lower.endswith(".iso") and os.path.getsize(path) > 32 * 2048:
            info = iso_info(path)
        else:
            info = None
    except (OSError, ValueError, struct.error, zipfile.BadZipFile):
        info = None
    return {k: v for k, v in (info or {}).items() if v}


# ---------------------------------------------------------------- drawing

def font(size):
    for path in FONTS:
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    return ImageFont.load_default(size)


def hex_rgb(color):
    color = color.lstrip("#")
    return tuple(int(color[i:i + 2], 16) for i in (0, 2, 4))


def mix(a, b, t):
    return tuple(round(x + (y - x) * t) for x, y in zip(a, b))


def backdrop(w, h, color):
    """The system colour as a soft diagonal light: lighter at the top left, deep at the bottom right."""
    base = hex_rgb(color)
    light, deep = mix(base, (255, 255, 255), 0.14), mix(base, (6, 8, 12), 0.68)
    sw, sh = 48, max(2, round(48 * h / w))
    small = Image.new("RGB", (sw, sh))
    px = small.load()
    for y in range(sh):
        for x in range(sw):
            t = 0.55 * x / (sw - 1) + 0.45 * y / (sh - 1)
            edge = max(abs(x / (sw - 1) - 0.5), abs(y / (sh - 1) - 0.5)) * 2
            px[x, y] = mix(mix(light, deep, t ** 1.2), (0, 0, 0), 0.18 * edge ** 3)
    return small.resize((w, h), Image.BICUBIC)


def fill(img, w, h):
    scale = max(w / img.width, h / img.height)
    img = img.resize((max(w, round(img.width * scale)), max(h, round(img.height * scale))), Image.LANCZOS)
    x, y = (img.width - w) // 2, (img.height - h) // 2
    return img.crop((x, y, x + w, y + h))


def pixel_scale(icon, size):
    """Small pixel-art icons are enlarged by a whole factor without smoothing, so they stay crisp."""
    factor = max(1, size // max(icon.width, icon.height))
    return icon.resize((icon.width * factor, icon.height * factor), Image.NEAREST)


def fit(icon, size):
    if icon.width <= 64 and icon.height <= 64:
        return pixel_scale(icon, size)
    scale = min(size / icon.width, size / icon.height)
    return icon.resize((round(icon.width * scale), round(icon.height * scale)), Image.LANCZOS)


def shadow(img, mark, xy, radius, alpha=150):
    sh = Image.new("RGBA", img.size, (0, 0, 0, 0))
    a = mark.getchannel("A").point(lambda v: v * alpha // 255)
    sh.paste((0, 0, 0, 255), (xy[0], xy[1] + radius // 2), a)
    img.alpha_composite(sh.filter(ImageFilter.GaussianBlur(radius)))


def place(img, mark, xy, glow=12):
    img = img.convert("RGBA")
    shadow(img, mark, xy, glow)
    img.alpha_composite(mark, xy)
    return img


def wrap(draw, text, fnt, width, lines):
    words, out = text.split(), []
    while words and len(out) < lines:
        line = words.pop(0)
        while words and draw.textlength(line + " " + words[0], font=fnt) <= width:
            line += " " + words.pop(0)
        out.append(line)
    if words:
        last = out[-1]
        while last and draw.textlength(last + "…", font=fnt) > width:
            last = last[:-1].rstrip()
        out[-1] = last + "…"
    return out


_measure = ImageDraw.Draw(Image.new("L", (1, 1)))


def layout(text, w, h, max_size, min_size, lines=3):
    """The largest size at which text fits w x h in at most `lines` lines: (font, lines, line step, height)."""
    for size in range(max_size, min_size - 1, -2):
        fnt = font(size)
        out = wrap(_measure, text, fnt, w, lines)
        step = round(size * 1.16)
        if len(out) * step <= h and not out[-1].endswith("…") and \
                all(_measure.textlength(line, font=fnt) <= w for line in out):
            break
    return fnt, out, step, len(out) * step


def draw_text(img, lay, x, y, w, align="center", color=(255, 255, 255), alpha=255, glow=True):
    fnt, lines, step, _ = lay
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for i, line in enumerate(lines):
        lx = x + (w - d.textlength(line, font=fnt)) / 2 if align == "center" else x
        d.text((lx, y + i * step - round(fnt.size * 0.06)), line, font=fnt, fill=color + (alpha,))
    if glow:
        shadow(img, layer, (0, 0), max(4, fnt.size // 9), 160)
    img.alpha_composite(layer)


def stack(img, items, top, bottom, gaps):
    """Centres images and text blocks as one column between top and bottom."""
    heights = [it[1].height if it[0] == "image" else it[1][3] for it in items]
    y = top + (bottom - top - sum(heights) - sum(gaps[:len(items) - 1])) // 2
    for i, it in enumerate(items):
        if it[0] == "image":
            mark = it[1]
            img = place(img, mark, ((img.width - mark.width) // 2, y), it[2] if len(it) > 2 else 14)
        else:
            draw_text(img, it[1], it[2], y, it[3], color=it[4] if len(it) > 4 else (255, 255, 255))
        y += heights[i] + (gaps[i] if i < len(gaps) else 0)
    return img


def text_block(img, text, box, max_size, min_size, lines=3, align="center", color=(255, 255, 255), anchor_y="top"):
    x, y, w, h = box
    lay = layout(text, w, h, max_size, min_size, lines)
    if anchor_y == "bottom":
        y += h - lay[3]
    elif anchor_y == "middle":
        y += (h - lay[3]) // 2
    draw_text(img, lay, x, y, w, align, color)
    return y + lay[3]


def label(img, text, xy, size, alpha=200):
    draw = ImageDraw.Draw(img)
    draw.text(xy, text.upper(), font=font(size), fill=(255, 255, 255, alpha))


def logo_image(text, w=1280, h=400, max_size=150):
    """The name as Steam's logo over the hero: one line where it fits at a good size, else two."""
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    lay = layout(text, w - 80, h - 40, max_size, 96, 1)
    if lay[1][-1].endswith("…") or _measure.textlength(lay[1][0], font=lay[0]) > w - 80:
        lay = layout(text, w - 80, h - 40, max_size, 40, 2)
    draw_text(img, lay, 40, (h - lay[3]) // 2, w - 80)
    return img.crop(img.getbbox() or (0, 0, w, h))


def to_png(img):
    out = io.BytesIO()
    img.convert("RGBA" if img.mode == "RGBA" else "RGB").save(out, "PNG", compress_level=6)
    return out.getvalue()


# ---------------------------------------------------------------- cards

def load_icon(name):
    if not name:
        return None
    paths = [name] if os.path.isabs(name) else [os.path.join(d, name) for d in ICON_DIRS]
    for path in paths:
        if not os.path.exists(path):
            continue
        if path.endswith(".svg"):
            import subprocess
            try:
                data = subprocess.run(["rsvg-convert", "-w", "512", "-h", "512", "--keep-aspect-ratio", path],
                                      stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=30, check=True).stdout
            except (OSError, subprocess.SubprocessError):
                continue
            return png(data)
        try:
            return Image.open(path).convert("RGBA")
        except OSError:
            continue
    return None


def emulator_art(name, color, icon, subtitle):
    """{type: png} for an emulator's own shortcut."""
    icon = icon.crop(icon.getbbox()) if icon is not None and icon.getbbox() else icon
    out = {}
    cap = backdrop(600, 900, color).convert("RGBA")
    items = [("image", fit(icon, 280), 18)] if icon is not None else []
    items += [("text", layout(name, 500, 200, 92, 44, 2), 50, 500),
              ("text", layout(subtitle, 470, 130, 30, 22, 3), 65, 470, (222, 226, 234))]
    out[CAPSULE] = stack(cap, items, 60, 860, [60, 22] if icon is not None else [22])
    wide = backdrop(920, 430, color).convert("RGBA")
    if icon is not None:
        mark = fit(icon, 230)
        wide = place(wide, mark, (100, (430 - mark.height) // 2), 14)
        text_block(wide, name, (100 + mark.width + 60, 60, 920 - mark.width - 260, 310), 92, 40, lines=2,
                   align="left", anchor_y="middle")
    else:
        text_block(wide, name, (60, 60, 800, 310), 100, 40, lines=2, anchor_y="middle")
    out[WIDE] = wide
    hero = backdrop(1920, 620, color).convert("RGBA")
    if icon is not None:
        mark = fit(icon, 520)
        faint = mark.copy()
        faint.putalpha(mark.getchannel("A").point(lambda v: v * 56 // 255))
        hero.alpha_composite(faint, (1920 - mark.width - 160, (620 - mark.height) // 2))
    out[HERO] = hero
    out[LOGO] = logo_image(name)
    if icon is not None:
        sq = Image.new("RGBA", (256, 256), (0, 0, 0, 0))
        mark = fit(icon, 240)
        sq.alpha_composite(mark, ((256 - mark.width) // 2, (256 - mark.height) // 2))
        out["icon"] = sq
    return {k: to_png(v) for k, v in out.items()}


def game_art(title, system_name, color, info):
    """{type: png} for a game: its own artwork where the file has some, else a card with its name."""
    out = {}
    title = info.get("title") or title
    sub = info.get("subtitle") or info.get("publisher")
    bg, icon = info.get("background"), info.get("icon")
    pixel = icon is not None and icon.width <= 64
    if bg is not None:
        rgb = bg.convert("RGB")
        sharp = lambda w, h: ImageEnhance.Brightness(fill(rgb, w, h)).enhance(0.8).convert("RGBA")
        soft = lambda w, h: ImageEnhance.Brightness(
            fill(rgb, w, h).filter(ImageFilter.GaussianBlur(w / 36))).enhance(0.45).convert("RGBA")
    else:
        sharp = soft = lambda w, h: backdrop(w, h, color).convert("RGBA")

    cap = soft(600, 900)
    items = []
    if bg is not None:
        items.append(("image", fit(bg, 540).convert("RGBA"), 16))
    elif icon is not None:
        items.append(("image", fit(icon, 256 if pixel else 300), 16))
    big = not items
    items.append(("text", layout(title, 500, 420 if big else 230, 104 if big else 72, 34, 4 if big else 3), 50, 500))
    if sub and not big:
        items.append(("text", layout(sub, 470, 100, 30, 22, 2), 65, 470, (222, 226, 234)))
    cap = stack(cap, items, 110, 850, [56, 18])
    label(cap, system_name, (40, 38), 26)
    out[CAPSULE] = cap

    if bg is not None:
        wide = sharp(920, 430)
    else:
        wide = soft(920, 430)
        if icon is not None:
            mark = fit(icon, 224 if pixel else 260)
            wide = place(wide, mark, (90, (430 - mark.height) // 2), 12)
            text_block(wide, title, (90 + mark.width + 56, 60, 920 - mark.width - 236, 310), 72, 30, lines=3,
                       align="left", anchor_y="middle")
        else:
            text_block(wide, title, (60, 70, 800, 290), 84, 34, lines=3, anchor_y="middle")
        label(wide, system_name, (34, 26), 22)
    out[WIDE] = wide

    hero = sharp(1920, 620)
    if bg is None and icon is not None:
        mark = fit(icon, 448 if pixel else 420)
        hero = place(hero, mark, (1920 - mark.width - 200, (620 - mark.height) // 2), 20)
    out[HERO] = hero
    out[LOGO] = logo_image(title)
    if icon is not None:
        sq = Image.new("RGBA", (256, 256), (0, 0, 0, 0))
        mark = fit(icon, 256)
        sq.alpha_composite(mark, ((256 - mark.width) // 2, (256 - mark.height) // 2))
    else:
        sq = backdrop(256, 256, color).convert("RGBA")
        text_block(sq, title, (16, 16, 224, 224), 64, 22, lines=4, anchor_y="middle")
    out["icon"] = sq
    return {k: to_png(v) for k, v in out.items()}
