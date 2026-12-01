#!/usr/bin/python3 -I
"""Deletes the files under <root>/usr/lib that no library of the wanted packages needs.

usage: reach.py <root> <pacman -Ql output file> <seed package>...

The seeds are the shared libraries (and the plugin directories next to them) of the named packages; what they need,
by soname, is kept too. The same-directory and usr/lib rules of the loader find a soname; plugin directories
(pulseaudio, spa-0.2, pipewire-0.3, ossl-modules) are treated as seeds' own files.
"""
import os, re, subprocess, sys

root, qlfile, seeds = sys.argv[1], sys.argv[2], set(sys.argv[3:])
lib = os.path.join(root, 'usr/lib')

owned = {}  # package -> files under usr/lib
for line in open(qlfile):
    pkg, _, path = line.rstrip('\n').partition(' ')
    if path.startswith('/usr/lib/') and not path.endswith('/'):
        owned.setdefault(pkg, []).append(path[1:])

keep = set()


def real(rel):
    p = os.path.join(root, rel)
    while os.path.islink(p):
        keep.add(os.path.relpath(p, root))
        t = os.readlink(p)
        p = os.path.normpath(os.path.join(os.path.dirname(p), t))
    return os.path.relpath(p, root)


def is_elf(rel):
    try:
        with open(os.path.join(root, rel), 'rb') as f:
            return f.read(4) == b'\x7fELF'
    except OSError:
        return False


queue = []
for pkg in seeds:
    for rel in owned.get(pkg, []):
        if not os.path.lexists(os.path.join(root, rel)):
            continue
        if re.search(r'\.so(\.|$)', rel) or '/gconv/' in rel or not is_elf(real(rel)):
            r = real(rel)
            keep.add(rel)
            keep.add(r)
            queue.append(r)

soname = {}
for d, _, files in os.walk(lib):
    for f in files:
        soname.setdefault(f, []).append(os.path.relpath(os.path.join(d, f), root))

seen = set()
while queue:
    rel = queue.pop()
    if rel in seen or not is_elf(rel):
        continue
    seen.add(rel)
    out = subprocess.run(['readelf', '-d', os.path.join(root, rel)], capture_output=True, text=True).stdout
    for so in re.findall(r'\(NEEDED\).*\[(.*)\]', out):
        cands = [os.path.join(os.path.dirname(rel), so), 'usr/lib/' + so, 'usr/lib/pulseaudio/' + so]
        hit = next((c for c in cands if os.path.lexists(os.path.join(root, c))), None)
        if hit is None:
            print('unresolved', so, 'needed by', rel, file=sys.stderr)
            continue
        r = real(hit)
        keep.add(hit)
        keep.add(r)
        queue.append(r)

removed = 0
for d, dirs, files in os.walk(lib, topdown=False):
    for f in files:
        rel = os.path.relpath(os.path.join(d, f), root)
        if rel not in keep:
            os.remove(os.path.join(root, rel))
            removed += 1
    if d != lib and not os.listdir(d):
        os.rmdir(d)
print('removed', removed, 'files,', len(keep), 'kept')
