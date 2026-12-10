# SPDX-License-Identifier: GPL-3.0-or-later
"""duodeck-components lists every asset of the `components` release under its own source and writes one Steam tool per
installed build; a chosen FEX reaches Wine."""
import importlib.machinery
import importlib.util
import os
import sys
import tempfile

sys.dont_write_bytecode = True
here = os.path.dirname(os.path.abspath(__file__))
overlay = os.path.join(here, "..", "rootfs/overlay")
tmp = tempfile.mkdtemp()
os.environ.update(HOME=tmp, DUODECK_PYTHON_DIR=os.path.join(overlay, "usr/lib/duodeck/python"),
                  DUODECK_COMPONENTS_DIR=os.path.join(tmp, "components"),
                  DUODECK_COMPONENTS_CATALOG=os.path.join(overlay, "usr/share/duodeck/components/catalog.json"))
sys.path.insert(0, os.environ["DUODECK_PYTHON_DIR"])
loader = importlib.machinery.SourceFileLoader("dc", os.path.join(overlay, "usr/local/bin/duodeck-components"))
dc = importlib.util.module_from_spec(importlib.util.spec_from_loader("dc", loader))
loader.exec_module(dc)
failures = []


def check(got, want, what):
    if got != want:
        failures.append("%s: got %r, want %r" % (what, got, want))


def asset(name, digest="sha256:" + "a" * 64):
    return {"name": name, "size": 1, "url": "https://example.invalid/" + name, "digest": digest}


ours = {"fex-2612": "fex", "fex-duodeck-2612-4": "fex", "mesa-26.3.2": "mesa", "mesa-duodeck-26.3.2": "mesa",
        "mesa-27.0.0-devel-20261128-f71656c6": "mesa", "mesa-mpanvk-58f2c558": "mesa"}
asked = []


def releases(repo, tag=None, refresh=False):
    asked.append((repo, tag))
    if tag == "components":
        return [{"tag": tag, "published": None, "prerelease": True, "assets": [asset(n + ".tar.xz") for n in ours]}]
    return []


dc.github_releases = releases
dc.installed = lambda kind: []
for kind in ("fex", "mesa"):
    entries = dc.available(kind)
    check(sorted(e["version"] for e in entries), sorted(v for v, k in ours.items() if k == kind), kind + " builds")
    check({e["sha256"] for e in entries}, {"a" * 64}, kind + " digests")
channels = {e["version"]: e["channel"] for e in dc.available("mesa")}
check(sorted(v for v, c in channels.items() if c == "nightly"),
      ["mesa-27.0.0-devel-20261128-f71656c6", "mesa-mpanvk-58f2c558"], "development builds")
check({t for r, t in asked if r == "Producdevity/duodeck"}, {"components"}, "the release asked for")

have = {"dxvk": [{"version": "stock", "stock": True, "name": "Stock"}, {"version": "sarek-1.14.1", "name": "Sarek"}],
        "fex": [{"version": "fex-2611", "name": "FEX 2611"}, {"version": "fex-2612", "name": "FEX 2612"}]}
dc.installed = lambda kind: have.get(kind, [])
check([p[0] for p in dc.tool_variants()], ["", "-dxvk-sarek-1.14.1", "-fex-fex-2611", "-fex-fex-2612"],
      "one tool per installed build")

# an update is the newest build of a source and channel that has an older one installed
fex = dc.available("fex")
dc.installed = lambda kind: [{"version": "fex-2611.1", "source": "fex", "channel": "stable", "upstream_version": "2611.1"}]
check([e["version"] for e in dc.newer_builds("fex", fex)], ["fex-2612"], "FEX update")
dc.installed = lambda kind: [{"version": "fex-2612", "source": "fex", "channel": "stable", "upstream_version": "2612"}]
check(dc.newer_builds("fex", fex), [], "no update for the newest FEX")
mesa = dc.available("mesa")
dc.installed = lambda kind: [{"version": "mesa-26.3.1", "source": "mesa", "channel": "stable", "upstream_version": "26.3.1"},
                             {"version": "mesa-mpanvk-00000000", "source": "mesa-mpanvk", "channel": "nightly",
                              "upstream_version": "00000000"}]
check([e["version"] for e in dc.newer_builds("mesa", mesa)], ["mesa-26.3.2"], "Mesa updates")

# every file Wine finds its folder through is a real file in a copy of Proton
proton = os.path.join(tmp, "proton")
loaders = ["files/bin-arm64/wine", "files/bin-arm64/wineserver", "files/lib/wine/aarch64-unix/ntdll.so",
           "files/lib/wine/aarch64-unix/wine", "files/lib/wine/aarch64-unix/wine-preloader"]
for rel in loaders + ["files/lib/wine/aarch64-unix/win32u.so"]:
    os.makedirs(os.path.dirname(os.path.join(proton, rel)), exist_ok=True)
    open(os.path.join(proton, rel), "w").close()
check(sorted(dc.wine_path_files(proton)), loaders, "Wine's loader files")

if failures:
    print("\n".join(failures))
    sys.exit(1)
