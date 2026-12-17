"""Minimal s-expression reader / writer and KiCad symbol library access."""
import os
import re

KICAD_SYMBOLS = os.environ.get("KICAD_SYMBOL_DIR", "C:/Program Files/KiCad/10.0/share/kicad/symbols")


class Sym(str):
    """Bare (unquoted) atom."""


_tok = re.compile(r'\s*(?:(\()|(\))|"((?:[^"\\]|\\.)*)"|([^\s()"]+))', re.S)


def parse(text):
    stack, cur = [], []
    pos = 0
    n = len(text)
    while pos < n:
        m = _tok.match(text, pos)
        if not m:
            if text[pos:].strip() == "":
                break
            raise ValueError("bad sexp at %d" % pos)
        pos = m.end()
        if m.group(1):
            stack.append(cur)
            cur = []
        elif m.group(2):
            done = cur
            cur = stack.pop()
            cur.append(done)
        elif m.group(3) is not None:
            cur.append(m.group(3).replace('\\"', '"').replace("\\\\", "\\"))
        else:
            cur.append(Sym(m.group(4)))
    return cur[0]


def q(s):
    return '"' + str(s).replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def dump(e, ind=0):
    if isinstance(e, list):
        if not e:
            return "()"
        simple = all(not isinstance(x, list) for x in e)
        if simple:
            return "(" + " ".join(dump(x) for x in e) + ")"
        out = "(" + dump(e[0])
        for x in e[1:]:
            if isinstance(x, list):
                out += "\n" + "\t" * (ind + 1) + dump(x, ind + 1)
            else:
                out += " " + dump(x)
        return out + "\n" + "\t" * ind + ")"
    if isinstance(e, Sym):
        return str(e)
    if isinstance(e, (int, float)):
        return fmt(e)
    return q(e)


def fmt(v):
    if isinstance(v, int):
        return str(v)
    s = ("%.4f" % v).rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def find(e, key):
    for x in e:
        if isinstance(x, list) and x and x[0] == key:
            return x
    return None


def findall(e, key):
    return [x for x in e if isinstance(x, list) and x and x[0] == key]


_libs = {}


def load_lib(lib):
    if lib not in _libs:
        with open(os.path.join(KICAD_SYMBOLS, lib + ".kicad_sym"), encoding="utf-8") as f:
            root = parse(f.read())
        _libs[lib] = {x[1]: x for x in findall(root, "symbol")}
    return _libs[lib]


def lib_symbol(lib, name):
    """Return a flattened copy of a library symbol (extends resolved), named lib:name."""
    import copy
    syms = load_lib(lib)
    s = copy.deepcopy(syms[name])
    ext = find(s, "extends")
    if ext:
        parent = lib_symbol(lib, ext[1])
        props = {p[1]: p for p in findall(s, "property")}
        out = [Sym("symbol"), name]
        for x in parent[2:]:
            if isinstance(x, list) and x[0] == "property" and x[1] in props:
                out.append(props.pop(x[1]))
            elif isinstance(x, list) and x[0] == "symbol":
                sub = copy.deepcopy(x)
                sub[1] = name + sub[1][len(ext[1]):]
                out.append(sub)
            else:
                out.append(x)
        out += list(props.values())
        s = out
    s[1] = lib + ":" + name if ":" not in s[1] else s[1]
    return s


def sym_pins(s):
    """Pins of a symbol: list of dict(num, name, x, y, angle, length, unit, type)."""
    base = s[1].split(":")[-1]
    pins = []
    for sub in findall(s, "symbol"):
        m = re.match(re.escape(base) + r"_(\d+)_(\d+)$", sub[1])
        if not m:
            continue
        unit, style = int(m.group(1)), int(m.group(2))
        if style > 1:
            continue
        for p in findall(sub, "pin"):
            at = find(p, "at")
            pins.append(dict(num=find(p, "number")[1], name=find(p, "name")[1], x=float(at[1]), y=float(at[2]),
                             angle=float(at[3]) if len(at) > 3 else 0.0, length=float(find(p, "length")[1]),
                             unit=unit, type=str(p[1])))
    return pins


if __name__ == "__main__":
    import sys
    lib, name = sys.argv[1].split(":")
    s = lib_symbol(lib, name)
    for p in sorted(sym_pins(s), key=lambda p: (p["unit"], p["x"], -p["y"])):
        print("u%d %-5s %-14s %-12s (%g, %g) a%g" % (p["unit"], p["num"], p["name"], p["type"], p["x"], p["y"],
                                                    p["angle"]))
