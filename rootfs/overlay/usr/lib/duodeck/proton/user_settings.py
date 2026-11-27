# SPDX-License-Identifier: GPL-3.0-or-later
# duodeck-proton-user-settings
# duodeck-steam copies this file into each Proton install as user_settings.py, which Proton imports at start-up.
# Before every launch of a Windows game that has install scripts (for example the Visual C++ redistributable),
# Steam runs `proton run iscriptevaluator.exe legacycompat\evaluatorscript_<appid>.vdf`. The evaluator boots Wine,
# finds each step's "has run" registry value already set and exits; on the RG DS that took 15-30 s of each launch.
# This skips that run when every step is a "run process" step whose value is already set in the prefix's
# system.reg. Anything else (a first launch, a new or changed step, another kind of step, a parse error) runs the
# evaluator as before. PROTON_SKIP_DONE_INSTALLSCRIPTS=0 in the environment turns the skip off.
# It also stops Proton from starting Xalia, which lets a gamepad drive Windows launcher windows. During a start it used
# more CPU than the game (4.8 against 2.9 core-seconds in Balatro). PROTON_USE_XALIA=1 in the environment or in a
# game's launch options turns it back on.
import os
import sys

user_settings = {"PROTON_USE_XALIA": "0"}


def _tokens(text):
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c.isspace():
            i += 1
        elif text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif c in "{}":
            yield c
            i += 1
        elif c == '"':
            out, i = [], i + 1
            while i < n and text[i] != '"':
                if text[i] == "\\" and i + 1 < n:
                    i += 1
                    out.append({"n": "\n", "t": "\t"}.get(text[i], text[i]))
                else:
                    out.append(text[i])
                i += 1
            yield ("s", "".join(out))
            i += 1
        else:
            j = i
            while j < n and not text[j].isspace() and text[j] not in '{}"':
                j += 1
            yield ("s", text[i:j])
            i = j


def _parse(text):
    """KeyValues text as nested lists of (lower-case key, value or list)."""
    stack, cur, key = [], [], None
    for tok in _tokens(text):
        if tok == "{":
            if key is None:
                raise ValueError("block without key")
            child = []
            cur.append((key, child))
            stack.append(cur)
            cur, key = child, None
        elif tok == "}":
            if key is not None or not stack:
                raise ValueError("unbalanced")
            cur = stack.pop()
        elif key is None:
            key = tok[1].lower()
        else:
            cur.append((key, tok[1]))
            key = None
    if stack or key is not None:
        raise ValueError("truncated")
    return cur


def _reg_value(reg, key, name):
    """dword value `name` of HKLM `key` in system.reg text (lower-cased), or None."""
    head = "\n[" + key.lower().replace("\\", "\\\\") + "]"
    start = reg.find(head)
    if start < 0:
        return None
    end = reg.find("\n[", start + len(head))
    want = '"' + name.lower().replace("\\", "\\\\").replace('"', '\\"') + '"=dword:'
    for line in reg[start:end if end >= 0 else len(reg)].split("\n"):
        if line.startswith(want):
            return int(line[len(want):].strip(), 16)
    return None


def _done():
    argv = sys.argv
    if len(argv) != 4 or argv[1] != "run" or os.path.basename(argv[2]).lower() != "iscriptevaluator.exe":
        return False
    registry = os.path.join(os.environ["STEAM_COMPAT_DATA_PATH"], "pfx", "system.reg")
    if not os.path.exists(registry):
        return False
    steam = os.environ["STEAM_COMPAT_CLIENT_INSTALL_PATH"]
    script = os.path.join(steam, *argv[3].split("\\"))
    with open(script, encoding="utf-8", errors="strict") as f:
        root = _parse(f.read())
    with open(registry, encoding="utf-8", errors="replace") as f:
        reg = "\n" + f.read().lower()
    if len(root) != 1 or root[0][0] != "evaluatorscript" or not isinstance(root[0][1], list):
        return False
    steps = 0
    for _, entry in root[0][1]:
        if not isinstance(entry, list):
            return False
        fields = dict(entry)
        if fields.get("mode") != "1":
            return False
        blocks = [v for k, v in entry if k == "compat_installscript"]
        if len(blocks) != 1 or not isinstance(blocks[0], list):
            return False
        for section, items in blocks[0]:
            if section != "run process" or not isinstance(items, list):
                return False
            for name, step in items:
                if not isinstance(step, list):
                    return False
                hasrunkey = None
                for k, v in step:
                    if k == "hasrunkey" and isinstance(v, str):
                        hasrunkey = v
                    elif not (k in ("nocleanup", "requirement_os", "description") or k.startswith("process ")):
                        return False
                prefix = "hkey_local_machine\\"
                if not hasrunkey or not hasrunkey.lower().startswith(prefix):
                    return False
                key = hasrunkey[len(prefix):]
                keys = [key]
                if key.lower().startswith("software\\"):
                    keys.append("Software\\Wow6432Node\\" + key[len("software\\"):])
                if not any(_reg_value(reg, k, name) for k in keys):
                    return False
                steps += 1
    return steps > 0


if os.environ.get("PROTON_SKIP_DONE_INSTALLSCRIPTS", "1") != "0":
    try:
        skip = _done()
    except Exception as e:
        sys.stderr.write("duodeck: install script check failed, running the evaluator: %r\n" % (e,))
        skip = False
    if skip:
        sys.stderr.write("duodeck: every install script step has run in this prefix, skipping the evaluator\n")
        sys.exit(0)
