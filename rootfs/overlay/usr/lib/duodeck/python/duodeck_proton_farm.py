#!/usr/bin/python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""A symlink copy of a Proton folder with some files replaced. Proton copies DLLs into the prefix from its own folder,
so a game started through the copy gets the replaced files and Proton's folder stays untouched. Runs on the host and in
Steam's container, where the host's /usr is /run/host/usr.

  duodeck_proton_farm.py build KIND PROTON FARM [PATH=SOURCE ...]   prints the farm's path
"""
import os
import shutil
import sys
import time

LAYOUT = 2
MARK = ".duodeck-farm"


def _exists(path):
    if os.path.exists(path):
        return True
    if path.startswith("/run/host/"):
        return os.path.exists(path[len("/run/host"):])
    return os.path.exists("/run/host" + path)


def stamp(kind, real, inputs=(), note=""):
    """What a farm was built from: its kind, the Proton folder, and size and mtime of Proton's version and proton files
    and of each input. The farm is built again when this changes."""
    lines = ["%s %d" % (kind, LAYOUT), real, note]
    for path in [os.path.join(real, "version"), os.path.join(real, "proton")] + sorted(set(inputs)):
        try:
            st = os.stat(path)
            lines.append("%d %d %s" % (st.st_mtime, st.st_size, path))
        except OSError:
            lines.append("- - %s" % path)
    return "\n".join(lines) + "\n"


def _read_mark(farm):
    try:
        with open(os.path.join(farm, MARK), encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return None


def kind(folder):
    """The kind of the farm at folder, or None for anything else."""
    text = _read_mark(folder)
    head = text.split("\n", 1)[0].rsplit(" ", 1) if text else []
    return head[0] if len(head) == 2 and head[1] == str(LAYOUT) else None


def _place(src, dst):
    if isinstance(src, bytes):
        with open(dst, "wb") as f:
            f.write(src)
        os.chmod(dst, 0o755)
        return
    # a real file: Steam's container does not see the host's /usr
    try:
        os.link(src, dst)
    except OSError:
        shutil.copy2(src, dst)


def _populate(real, farm, tree):
    os.mkdir(farm)
    for name in sorted(set(os.listdir(real)) | set(tree)):
        node, dest = tree.get(name), os.path.join(farm, name)
        if node is None:
            os.symlink(os.path.join(real, name), dest)
        elif isinstance(node, dict):
            _populate(os.path.join(real, name), dest, node)
        else:
            _place(node, dest)


def build(kind_, real, farm, overlays, inputs=(), note=""):
    """Builds the farm unless its stamp is current, then prunes its folder; returns its path. overlays: {path in the
    folder: source file or contents}, or a function returning that, called only for a build; inputs: the files that
    function reads."""
    sources = [] if callable(overlays) else [v for v in overlays.values() if isinstance(v, str)]
    text = stamp(kind_, real, list(inputs) + sources, note)
    if _read_mark(farm) == text:
        return farm
    if callable(overlays):
        overlays = overlays()
    tree = {}
    for rel, src in overlays.items():
        node = tree
        parts = rel.split("/")
        for part in parts[:-1]:
            node = node.setdefault(part, {})
        node[parts[-1]] = src
    os.makedirs(os.path.dirname(farm), exist_ok=True)
    tmp = "%s.build.%d" % (farm, os.getpid())
    shutil.rmtree(tmp, ignore_errors=True)
    try:
        _populate(real, tmp, tree)
        with open(os.path.join(tmp, MARK), "w", encoding="utf-8") as f:
            f.write(text)
        if os.path.lexists(farm):
            old = "%s.old.%d" % (farm, os.getpid())
            os.rename(farm, old)
            shutil.rmtree(old, ignore_errors=True)
        os.rename(tmp, farm)
    except OSError:
        shutil.rmtree(tmp, ignore_errors=True)
        # another start built it at the same time
        if _read_mark(farm) != text:
            raise
        return farm
    prune(os.path.dirname(farm), keep=(farm,))
    return farm


def prune(root, keep=()):
    """Removes farms in root whose Proton folder or inputs are gone, farms of an older layout, and builds left behind."""
    try:
        names = os.listdir(root)
    except OSError:
        return
    for name in names:
        path = os.path.join(root, name)
        if path in keep or not os.path.isdir(path) or os.path.islink(path):
            continue
        if ".build." in name or ".old." in name:
            try:
                if time.time() - os.lstat(path).st_mtime > 3600:
                    shutil.rmtree(path, ignore_errors=True)
            except OSError:
                pass
            continue
        text = _read_mark(path)
        if text is None and not os.path.lexists(os.path.join(path, "proton")):
            continue
        lines = (text or "").splitlines()
        files = [line.split(" ", 2) for line in lines[3:]]
        gone = kind(path) is None or len(lines) < 3 or not os.path.isdir(lines[1]) or \
            any(len(f) == 3 and f[0] != "-" and not _exists(f[2]) for f in files)
        if gone:
            shutil.rmtree(path, ignore_errors=True)


def main(argv):
    if len(argv) < 4 or argv[0] != "build" or any("=" not in a for a in argv[4:]):
        sys.stderr.write(__doc__)
        return 64
    kind_, real, farm = argv[1], argv[2].rstrip("/"), argv[3].rstrip("/")
    overlays = dict(a.split("=", 1) for a in argv[4:])
    print(build(kind_, real, farm, overlays))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
