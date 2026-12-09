# SPDX-License-Identifier: GPL-3.0-or-later
"""steam-effects: what its log says for each report, and that the page script applies an option's CSS only while the style
sheets have every class the CSS names (run in node on a stand-in document; skipped without node)."""
import importlib.machinery
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

here = os.path.dirname(os.path.abspath(__file__))
sys.path.append(os.path.join(here, "..", "rootfs/overlay/usr/lib/duodeck/python"))
path = os.path.join(here, "..", "rootfs/overlay/usr/lib/duodeck/steam-effects")
loader = importlib.machinery.SourceFileLoader("steam_effects", path)
spec = importlib.util.spec_from_loader("steam_effects", loader)
se = importlib.util.module_from_spec(spec)
loader.exec_module(se)

failures = []


def check(got, want, what):
    if got != want:
        failures.append("%s: got %r, want %r" % (what, got, want))


class Pipe:
    def __init__(self):
        self.sent = []

    def send(self, method, session=None, **params):
        self.sent.append((method, session, params))
        return len(self.sent)


def log_of(*payloads):
    from contextlib import redirect_stderr
    from io import StringIO
    out = StringIO()
    reports = se.Reports()
    with redirect_stderr(out):
        for p in payloads:
            reports.take(p)
    return out.getvalue().splitlines()


def rep(n, s, d=None, b="1793740892"):
    return json.dumps({"n": n, "s": s, "d": d, "b": b})


check(log_of(rep("anim", "on", "3 rules"), rep("anim", "on", "3 rules"), rep("moviegutter", "off", "no class a, b")),
      ["steam-effects: Steam client build 1793740892", "steam-effects: anim on: 3 rules",
       "steam-effects: moviegutter off: no class a, b"], "each option and state once, the build first")
check(log_of(rep("navpin", "off", "x"), rep("navpin", "on")),
      ["steam-effects: Steam client build 1793740892", "steam-effects: navpin off: x", "steam-effects: navpin on"],
      "a change of state is logged")
check(log_of("not json", json.dumps([1]), json.dumps({"n": "a"})), [], "malformed reports are ignored")

# the browser's binding calls reach Reports, other bindings and sessions do not
pipe = Pipe()
handle = se.handler(pipe, "page", "shared", set(), se.Reports())
before = len(pipe.sent)
handle({"method": "Runtime.bindingCalled", "params": {"name": "other", "payload": rep("x", "on")}})
check(len(pipe.sent), before, "no reply to a binding call")
handle({"method": "Target.targetCreated", "params": {"targetInfo": {"targetId": "t", "type": "page",
                                                                      "url": "about:blank?x"}}})
handle({"id": len(pipe.sent), "result": {"sessionId": "s"}})
check([m for m, _, _ in pipe.sent][-3:], ["Runtime.addBinding", "Page.addScriptToEvaluateOnNewDocument",
                                           "Runtime.evaluate"], "the binding is added before the script runs")

text = open(path).read()
block = text[text.index("const CSS = {"):text.index("// An option with CSS above")]
entries = list(re.finditer(r"^    (\w+): \[", block, re.M))
bodies = {m.group(1): block[m.end():(entries[i + 1].start() if i + 1 < len(entries) else len(block))]
          for i, m in enumerate(entries)}
classes = {}
for name, body in bodies.items():
    found = set()
    for literal in re.findall(r"'((?:[^'\\]|\\.)*)'", body):
        found.update(re.findall(r"\.(-?[_a-zA-Z][\w-]*)", literal))
    classes[name] = found
check(sorted(k for k, v in classes.items() if not v), [], "every CSS option names classes")

node = shutil.which("node")
HARNESS = r"""
const vm = require('vm');
const [script, names, filler] = [process.argv[2], JSON.parse(process.argv[3]), +process.argv[4]];
class CSSStyleRule { constructor(sel) { this.selectorText = sel; this.cssText = sel + '{}';
  this.style = { animationName: 'none', animationDuration: '0s', animationIterationCount: '1', backdropFilter: '',
                 backgroundColor: '', background: '', filter: '', transitionProperty: '', transitionDuration: '0s',
                 mixBlendMode: 'normal' }; } }
for (const n of ['CSSMediaRule', 'CSSKeyframesRule', 'CSSSupportsRule']) globalThis[n] = class {};
globalThis.CSSStyleRule = CSSStyleRule;
const rules = [];
for (let i = 0; i < filler; i++) rules.push(new CSSStyleRule('.filler' + i));
for (const n of names) rules.push(new CSSStyleRule('.' + n));
const sheet = { href: 'https://steamloopback.host/css/sp.css?contenthash=1', cssRules: rules, ownerNode: null };
const style = { id: '', textContent: '' };
const timers = [], reports = [];
const globals = {
  self: globalThis, window: globalThis, navigator: { userAgent: 'Mozilla/5.0 Valve Steam Client [Steam Deck Beta]/default/42' },
  localStorage: { getItem: () => null, setItem: () => {} },
  MutationObserver: class { observe() {} disconnect() {} },
  setTimeout: (f, ms) => timers.push([f, ms]), clearTimeout: () => {},
  duodeckReport: (p) => reports.push(JSON.parse(p)),
  document: { styleSheets: [sheet], head: { lastElementChild: null, appendChild(el) { this.lastElementChild = el; } },
              documentElement: {}, getElementById: () => style, createElement: () => style },
};
for (const [k, v] of Object.entries(globals)) Object.defineProperty(globalThis, k, { value: v, configurable: true, writable: true });
vm.runInThisContext(script);
for (const [f, ms] of timers.slice()) if (ms === 30000) f();
console.log(JSON.stringify({ css: style.textContent, reports }));
"""


PROTON = r"""
const apps = { 1: ['proton_11-arm64', 85], 2: ['proton_11-arm64', 250], 3: ['native', 75], 4: ['', 0] }, set = [];
let overview;
globalThis.window = globalThis;
Object.defineProperty(globalThis, 'navigator', { value: { userAgent: '' }, configurable: true });
globalThis.duodeckReport = () => {};
globalThis.setTimeout = (f) => f();
globalThis.SteamClient = {
  Apps: {
    SpecifyCompatTool: (id, tool) => set.push([id, tool]),
    RegisterForAppDetails: (id, f) => {
      f({ strCompatToolName: apps[id][0], nCompatToolPriority: apps[id][1] });
      return { unregister() {} };
    },
  },
  Downloads: { RegisterForDownloadOverview: (f) => { overview = f; } },
};
(0, eval)(process.argv[1]);
for (const id of [0, 1, 1, 2, 3, 4]) overview({ update_appid: id });
console.log(JSON.stringify(set));
"""


def run(present, opts, filler=1200):
    page = (se.PAGE_JS.replace("__REPORT__", se.REPORT_JS).replace("__OPTS__", json.dumps(opts))
            .replace("__VERSION__", '"test"'))
    out = subprocess.run([node, harness, page, json.dumps(sorted(present)), str(filler)], capture_output=True,
                         text=True, timeout=60)
    if out.returncode:
        failures.append("node: " + out.stderr[-400:])
        return {"css": "", "reports": []}
    return json.loads(out.stdout)


if node:
    harness = os.path.join(tempfile.mkdtemp(), "harness.js")
    with open(harness, "w") as f:
        f.write(HARNESS)
    opts = {"moviegutter": True, "heroshade": True, "barclip": True, "focusquiet": True}
    every = set().union(*classes.values())
    full = run(every, opts)
    states = {r["n"]: (r["s"], r.get("d")) for r in full["reports"]}
    check({k: v[0] for k, v in states.items()}, {k: "on" for k in opts}, "all classes present: every option on")
    check(all(r["b"] == "42" for r in full["reports"]) and bool(full["reports"]), True, "the client build is reported")
    for k in opts:
        for c in classes[k]:
            if "." + c not in full["css"]:
                failures.append("%s: class %s missing from the style element" % (k, c))
    # one class gone: that option is off and says which, the others are unchanged
    gone = sorted(classes["heroshade"] - classes["barclip"] - classes["moviegutter"] - classes["focusquiet"])[0]
    partial = run(every - {gone}, opts)
    states = {r["n"]: (r["s"], r.get("d")) for r in partial["reports"]}
    check(states["heroshade"], ("off", "no class " + gone), "a missing class turns the option off")
    check({k: v[0] for k, v in states.items() if k != "heroshade"}, {k: "on" for k in opts if k != "heroshade"},
          "the other options stay on")
    check([c in partial["css"] for c in sorted(classes["heroshade"] - {gone})], [False] * 3, "its CSS is not written")
    check("clip-path" in partial["css"], True, "the CSS of the others is")
    # a window without Steam's sheets says nothing
    check(run(every, opts, 0)["reports"], [], "a window without Steam's large sheets reports nothing")
    shutil.rmtree(os.path.dirname(harness))
    # protondefault: only a game on one of Valve's Protons that the user did not pick changes
    out = subprocess.run([node, "-e", PROTON, se.PROTONDEFAULT_JS.replace("__REPORT__", se.REPORT_JS)], capture_output=True,
                         text=True, timeout=60)
    check(out.stdout.strip(), '[[1,"duodeck-proton"]]', "protondefault " + out.stderr[-300:])
else:
    print("node not found: page script not run")

if failures:
    print("\n".join(failures))
    sys.exit(1)
