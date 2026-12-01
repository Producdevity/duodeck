# SPDX-License-Identifier: GPL-3.0-or-later
"""Steam artwork for emulators and games, made on the device from what is already there: an emulator's own icon,
and for games the icon and title inside the game file (DS banner, 3DS SMDH, Switch homebrew NACP, PSP ICON0/PIC1/PARAM.SFO), otherwise a
card in the system's colour with the game's name. cover_art lays out the libretro covers that
duodeck_emulator_covers fetched; this module downloads nothing."""
import functools
import io
import os
import re
import struct
import zipfile

from PIL import Image, ImageChops, ImageDraw, ImageEnhance, ImageFilter, ImageFont

VERSION = 1
CAPSULE, HERO, LOGO, WIDE = 0, 1, 2, 3
FONTS = [os.path.expanduser("~/.local/share/Steam/clientui/fonts/GoNotoKurrent-Bold.ttf"),
         "/usr/share/fonts/liberation/LiberationSans-Bold.ttf",
         "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf"]
ICON_DIRS = ["/usr/share/icons/hicolor/512x512/apps", "/usr/share/icons/hicolor/256x256/apps",
             "/usr/share/icons/hicolor/scalable/apps", "/usr/share/pixmaps"]


# ---------------------------------------------------------------- what is inside the game files

def nds_info(path):
    """{title, publisher, icon} from a DS game's banner."""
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
    # three lines are the name split in two ("The Legend of Zelda:" / "Spirit Tracks") and the publisher
    return {"title": " ".join(lines[:-1]) if len(lines) > 2 else lines[0],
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


def nro_info(path):
    """Homebrew (.nro): the asset section after the program holds a 256x256 JPEG icon and the NACP with the title.
    Commercial .nsp and .xci files keep theirs in encrypted archives, which need the console's keys."""
    with open(path, "rb") as f:
        head = f.read(0x20)
        if head[0x10:0x14] != b"NRO0":
            return None
        f.seek(struct.unpack_from("<I", head, 0x18)[0])
        aset = f.read(0x38)
        if aset[:4] != b"ASET":
            return None
        base = f.tell() - 0x38
        icon_off, icon_size, nacp_off, nacp_size = struct.unpack_from("<4Q", aset, 8)
        icon = title = author = None
        if 0 < icon_size <= 4 << 20:
            f.seek(base + icon_off)
            icon = png(f.read(icon_size))
        if nacp_size >= 0x3000:
            f.seek(base + nacp_off)
            nacp = f.read(0x3000)
            for lang in range(16):
                name = nacp[lang * 0x300:lang * 0x300 + 0x200].split(b"\0")[0].decode("utf-8", "replace").strip()
                if name:
                    title = name
                    author = nacp[lang * 0x300 + 0x200:(lang + 1) * 0x300].split(b"\0")[0].decode("utf-8", "replace").strip()
                    break
    return {"title": title, "publisher": author or None, "icon": icon}


def sfo_title(data, wanted=b"TITLE"):
    if data[:4] != b"\0PSF":
        return None
    keys, values, count = struct.unpack_from("<III", data, 8)
    for i in range(count):
        koff, fmt, length, _, voff = struct.unpack_from("<HHIII", data, 20 + i * 16)
        key = data[keys + koff:data.index(b"\0", keys + koff)]
        if key == wanted:
            return data[values + voff:values + voff + length].split(b"\0")[0].decode("utf-8", "replace").strip()
    return None


def psp_serial(sfo):
    """DISC_ID as the libretro database writes it: ULUS10041 is ULUS-10041."""
    m = re.match(r"([A-Z]{4})(\d{5})$", sfo_title(sfo, b"DISC_ID") or "")
    return "%s-%s" % m.groups() if m else None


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

        return {"title": sfo_title(part(0)), "serial": psp_serial(part(0)), "icon": png(part(1)) if part(1) else None,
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
    return {"title": sfo_title(files.get("PARAM.SFO", b"")), "serial": psp_serial(files.get("PARAM.SFO", b"")),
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
        elif lower.endswith(".nro"):
            info = nro_info(path)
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

@functools.lru_cache(maxsize=None)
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


@functools.lru_cache(maxsize=16)
def backdrop(w, h, color):
    """The system colour as a soft diagonal light: lighter at the top left, deep at the bottom right. The result is
    cached; callers convert it before drawing on it."""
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
    def fits(size):
        fnt = font(size)
        out = wrap(_measure, text, fnt, w, lines)
        step = round(size * 1.16)
        ok = len(out) * step <= h and not out[-1].endswith("…") and \
            all(_measure.textlength(line, font=fnt) <= w for line in out)
        return ok, (fnt, out, step, len(out) * step)

    # smaller text fits at least as well, so the largest size that fits is found by halving the range
    sizes = list(range(max_size, min_size - 1, -2))
    lo, hi, best = 0, len(sizes) - 1, None
    while lo <= hi:
        mid = (lo + hi) // 2
        ok, lay = fits(sizes[mid])
        if ok:
            best, hi = lay, mid - 1
        else:
            lo = mid + 1
    return best or fits(sizes[-1])[1]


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
    draw_text(img, lay, 40, (h - lay[3]) // 2, w - 80, align="left")
    return img.crop(img.getbbox() or (0, 0, w, h))


def logo_shade(size, strength=0.8):
    """A mask darkest at the bottom left, where Steam puts the logo over the hero."""
    w, h = size
    across = Image.linear_gradient("L").rotate(-90).resize((w, h))
    down = Image.linear_gradient("L").resize((w, h))
    across = across.point(lambda v: min(255, int(v * 1.6)))
    down = down.point(lambda v: min(255, max(0, int((v - 40) * 1.6))))
    return ImageChops.multiply(across, down).point(lambda v: int(v * strength))


def to_png(img):
    out = io.BytesIO()
    img.convert("RGBA" if img.mode == "RGBA" else "RGB").save(out, "PNG", compress_level=1)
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


# ---------------------------------------------------------------- libretro covers

def upscale(img, w, h, cover=True):
    """Scales a cover or screenshot to cover (or fit in) w x h. Small screenshots grow by a whole factor without
    smoothing first, so their pixels stay square and sharp."""
    scale = (max if cover else min)(w / img.width, h / img.height)
    if img.width <= 640 and scale >= 2:
        k = int(scale)
        img = img.resize((img.width * k, img.height * k), Image.NEAREST)
        scale = (max if cover else min)(w / img.width, h / img.height)
    return img.resize((max(1, round(img.width * scale)), max(1, round(img.height * scale))), Image.LANCZOS)


def framed(img, w, h, margin, dim=0.42):
    """The whole image inside w x h, over a blurred and darkened copy of itself filling the rest."""
    rgb = img.convert("RGB")
    back = ImageEnhance.Brightness(fill(rgb, w, h).filter(ImageFilter.GaussianBlur(max(w, h) / 40))).enhance(dim)
    canvas = back.convert("RGBA")
    mark = upscale(img.convert("RGBA"), w - 2 * margin, h - 2 * margin, cover=False)
    return place(canvas, mark, ((w - mark.width) // 2, (h - mark.height) // 2), max(8, margin // 2))


def opened(path):
    try:
        img = Image.open(path)
        img.load()
        return img.convert("RGBA")
    except Exception:
        return None


def cover_art(title, system_name, color, info, found):
    """{type: png} from libretro-thumbnails: box art for the portrait capsule, the title screen for the wide
    capsule, a gameplay snap for the hero. Missing pieces fall back to the others, then to game_art."""
    box, ttl, snap = (opened(found[k]) if found.get(k) else None for k in ("boxart", "title", "snap"))
    if box is None and ttl is None and snap is None:
        return game_art(title, system_name, color, info)
    out = {}
    # DS and 3DS captures stack both screens; the wide pictures use the top one
    top = lambda img: img.crop((0, 0, img.width, img.height // 2)) if img is not None and img.height > img.width \
        else img
    wide_ttl, wide_snap = top(ttl), top(snap)
    if box is not None:
        # box art keeps its shape: the whole box, on a blurred fill made from it
        out[CAPSULE] = framed(box, 600, 900, 28)
    else:
        shot = ttl or snap
        cap = ImageEnhance.Brightness(fill(shot.convert("RGB"), 600, 900).filter(
            ImageFilter.GaussianBlur(18))).enhance(0.4).convert("RGBA")
        mark = upscale(shot, 540, 420, cover=False)
        cap = place(cap, mark, ((600 - mark.width) // 2, 150), 16)
        text_block(cap, info.get("title") or title, (50, 150 + mark.height + 50, 500, 900 - 150 - mark.height - 110),
                   72, 34, lines=3)
        label(cap, system_name, (40, 38), 26)
        out[CAPSULE] = cap
    shot = wide_ttl or wide_snap
    if shot is not None:
        if shot.width / shot.height >= 1.9:
            out[WIDE] = fill(upscale(shot, 920, 430), 920, 430).convert("RGBA")
        else:
            # the screen at full height, centred; the box beside it when there is one
            wide = ImageEnhance.Brightness(fill(shot.convert("RGB"), 920, 430).filter(
                ImageFilter.GaussianBlur(20))).enhance(0.42).convert("RGBA")
            mark = upscale(shot, 540 if box is not None else 780, 370, cover=False)
            if box is not None:
                b = upscale(box, 280, 370, cover=False)
                x = (920 - mark.width - b.width - 40) // 2
                wide = place(wide, mark, (x, (430 - mark.height) // 2), 12)
                wide = place(wide, b, (x + mark.width + 40, (430 - b.height) // 2), 14)
            else:
                wide = place(wide, mark, ((920 - mark.width) // 2, (430 - mark.height) // 2), 12)
            out[WIDE] = wide
    else:
        out[WIDE] = framed(box, 920, 430, 24)
    hero_src = wide_snap or wide_ttl
    if hero_src is not None:
        # screenshots often have a frame or overscan border at the edge, which reads as a strip once enlarged
        dx, dy = round(hero_src.width * 0.07), round(hero_src.height * 0.03)
        hero_src = hero_src.crop((dx, dy, hero_src.width - dx, hero_src.height - dy))
        hero = ImageEnhance.Brightness(fill(upscale(hero_src.convert("RGB"), 1920, 620), 1920, 620)).enhance(0.85)
        out[HERO] = Image.composite(Image.new("RGB", hero.size), hero, logo_shade(hero.size))
    else:
        out[HERO] = ImageEnhance.Brightness(fill(box.convert("RGB"), 1920, 620).filter(
            ImageFilter.GaussianBlur(24))).enhance(0.5)
    out[LOGO] = logo_image(info.get("title") or title)
    icon_src = box or ttl or snap
    sq = Image.new("RGBA", (256, 256), (0, 0, 0, 0))
    mark = upscale(icon_src, 256, 256, cover=False)
    sq.alpha_composite(mark, ((256 - mark.width) // 2, (256 - mark.height) // 2))
    out["icon"] = sq
    return {k: to_png(v) for k, v in out.items()}
