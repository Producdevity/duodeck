#!/usr/bin/env python3
"""jnigen.py <Class.java> <out.cpp>: writes the JNI C++ for a class whose native methods carry their C code in a
comment, the way libGDX's jnigen does for Arc. The conversions match jnigen's output in Arc's own x86-64 build:
buffers become their direct address (position ignored), primitive arrays are pinned with GetPrimitiveArrayCritical,
strings become UTF-8 chars, and only overloaded methods get the long JNI name."""
import re
import sys

src, out = sys.argv[1:3]
text = open(src, encoding="utf-8").read()
package = re.search(r"^package\s+([\w.]+);", text, re.M).group(1)
cls = re.search(r"^public\s+class\s+(\w+)", text, re.M).group(1)

PRIM = {"int": "I", "long": "J", "float": "F", "double": "D", "boolean": "Z", "byte": "B", "char": "C", "short": "S"}
CTYPE = {"int": "int", "long": "long long", "float": "float", "double": "double", "boolean": "bool", "byte": "char",
         "char": "unsigned short", "short": "short"}
BUFFER = {"Buffer": "unsigned char", "ByteBuffer": "unsigned char", "CharBuffer": "char", "ShortBuffer": "short",
          "IntBuffer": "int", "LongBuffer": "long long", "FloatBuffer": "float", "DoubleBuffer": "double"}


def descriptor(t):
    if t.endswith("[]"):
        return "[" + descriptor(t[:-2])
    if t in PRIM:
        return PRIM[t]
    return "L" + ("java/nio/" if t in BUFFER else "java/lang/") + t + ";"


def jtype(t):
    if t == "void":
        return "void"
    if t.endswith("[]"):
        return "j%sArray" % t[:-2] if t[:-2] in PRIM else "jobjectArray"
    if t in PRIM:
        return "j" + t
    return "jstring" if t == "String" else "jobject"


def escape(s):
    return "".join({"_": "_1", ";": "_2", "[": "_3", "/": "_", ".": "_"}.get(c, c) if c.isascii() else "_0%04x" % ord(c)
                   for c in s)


head = [m.group(1) for m in re.finditer(r"/\*JNI(.*?)\*/", text, re.S)]
method = re.compile(r"static\s+native\s+([\w\[\]]+)\s+(\w+)\s*\(([^)]*)\)\s*;\s*/\*(.*?)\*/", re.S)
methods = [(m.group(1), m.group(2), [p.split() for p in m.group(3).split(",") if p.strip()], m.group(4))
           for m in method.finditer(text)]
names = [m[1] for m in methods]

lines = ["#include <jni.h>"] + head + ['extern "C" {']
for ret, name, params, body in methods:
    symbol = "Java_%s_%s_%s" % (escape(package), escape(cls), escape(name))
    if names.count(name) > 1:
        symbol += "__" + escape("".join(descriptor(t) for t, _ in params))
    args, inner, setup, release = [], [], [], []
    for t, n in params:
        if t in BUFFER:
            args.append("jobject obj_" + n)
            setup.append("%s* %s = (%s*)(obj_%s?env->GetDirectBufferAddress(obj_%s):0);" % (BUFFER[t], n, BUFFER[t], n, n))
        elif t.endswith("[]") and t[:-2] in PRIM:
            c = CTYPE[t[:-2]]
            args.append("%s obj_%s" % (jtype(t), n))
            setup.append("%s* %s = (%s*)env->GetPrimitiveArrayCritical(obj_%s, 0);" % (c, n, c, n))
            release.append("env->ReleasePrimitiveArrayCritical(obj_%s, %s, 0);" % (n, n))
        elif t == "String":
            args.append("jstring obj_" + n)
            setup.append("char* %s = (char*)env->GetStringUTFChars(obj_%s, 0);" % (n, n))
            release.append("env->ReleaseStringUTFChars(obj_%s, %s);" % (n, n))
        else:
            args.append("%s %s" % (jtype(t), n))
            continue
        inner.append(setup[-1].split(" = ")[0])
    sig = ", ".join(["JNIEnv* env", "jclass clazz"] + args)
    rt = jtype(ret)
    if release:
        # the body may return early, so it runs in its own function and the release follows it
        call = "wrapped_%s(%s)" % (symbol, ", ".join(["env", "clazz"] + [a.split()[-1] for a in args] +
                                                      [v.split()[-1].lstrip("*") for v in inner]))
        lines += ["static inline %s wrapped_%s(%s) {%s}" % (rt, symbol, ", ".join([sig] + inner), body),
                  "JNIEXPORT %s JNICALL %s(%s) {" % (rt, symbol, sig)] + setup
        lines += ([call + ";"] if rt == "void" else ["%s JNI_returnValue = %s;" % (rt, call)]) + release
        lines += [] if rt == "void" else ["return JNI_returnValue;"]
        lines.append("}")
    else:
        lines += ["JNIEXPORT %s JNICALL %s(%s) {" % (rt, symbol, sig)] + setup + [body, "}"]
lines.append("}")
open(out, "w", encoding="utf-8").write("\n".join(lines) + "\n")
