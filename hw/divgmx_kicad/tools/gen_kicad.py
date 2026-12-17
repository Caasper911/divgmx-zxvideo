"""Generate the DivGMX KiCad project from netlist.py.

  python gen_kicad.py            -> ../divgmx.kicad_pro, divgmx.kicad_sch (sheet 1), fpga.kicad_sch (2),
                                    periphery.kicad_sch (3), divgmx.kicad_sym, sym-lib-table
Every pin gets a net label / power symbol / no-connect flag at its end; no wires are drawn.
"""
import math
import os
import uuid

import netlist as N
from sexp import Sym, dump, find, findall, fmt, lib_symbol, sym_pins, q

OUT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
PROJECT = "divgmx"
SHEETS = {1: ("divgmx.kicad_sch", "Block diagram, BOM"), 2: ("fpga.kicad_sch", "FPGA, SDRAM, ZX bus"),
          3: ("periphery.kicad_sch", "USB host, HDMI, RTC, microSD, audio, power")}
PAPER = {1: "A3", 2: "A3", 3: "A3"}
SCALE = {1: 0.359, 2: 0.359, 3: 0.359}   # mm per 100-dpi PDF pixel (A4 page -> A3 / A2)
GRID = 1.27
NS = uuid.UUID("6f1c2b1e-4b7e-4f43-9d8f-2a1e5d0c0a11")


def uid(*parts):
    return str(uuid.uuid5(NS, "/".join(str(p) for p in parts)))


ROOT_UUID = uid("root")
SHEET_UUID = {2: uid("sheet", 2), 3: uid("sheet", 3)}


def path_of(sheet):
    return "/" + ROOT_UUID if sheet == 1 else "/%s/%s" % (ROOT_UUID, SHEET_UUID[sheet])


def snap(v):
    return round(v / GRID) * GRID


def S(x):
    return Sym(x)


def font(size=1.27):
    return [S("font"), [S("size"), size, size]]


def effects(size=1.27, justify=None, hide=False):
    e = [S("effects"), font(size)]
    if justify:
        e.append([S("justify")] + [S(j) for j in justify.split()])
    if hide:
        e.append([S("hide"), S("yes")])
    return e


def stroke(width=0, kind="default"):
    return [S("stroke"), [S("width"), width], [S("type"), S(kind)]]


# ---------------------------------------------------------------------------------------------
# custom symbols (only parts KiCad has no symbol for)
# ---------------------------------------------------------------------------------------------

POWER_NAMES = ("VCC", "VDD", "VREG", "GND", "VSS")


def pin_type(name, sd):
    t = sd.get("pintypes", {})
    if name in t:
        return t[name]
    if name in ("NCE", "MSEL0", "MSEL1", "MSEL2", "TEST"):
        return "input"
    if name == "VREGOUT":
        return "power_out"
    if name.startswith(POWER_NAMES):
        return "power_in"
    if name == "NC":
        return "no_connect"
    return "passive" if sd.get("passive") else "bidirectional"


def custom_symbol(name, prefixed=True):
    sd = N.SYMBOLS[name]
    P = 2.54
    L, R, T, B = (sd.get(k, []) for k in ("left", "right", "top", "bottom"))
    rows = max(len(L), len(R), 1)
    cols = max(len(T), len(B), 1)
    hh = math.ceil(max(sd.get("h", 0), rows + 1) / 2) * P
    hw = math.ceil(max(sd.get("w", 0), cols + 1) / 2) * P
    pins = []

    def add(lst, side):
        n = len(lst)
        for i, p in enumerate(lst):
            if p is None:
                continue
            num, pname = p
            off = (n - 1) / 2 * P - i * P
            if side == "L":
                x, y, a = -hw - P, off, 0
            elif side == "R":
                x, y, a = hw + P, off, 180
            elif side == "T":
                x, y, a = -off, hh + P, 270
            else:
                x, y, a = -off, -hh - P, 90
            pins.append([S("pin"), S(pin_type(pname, sd)), S("line"), [S("at"), snap(x), snap(y), a],
                         [S("length"), P], [S("name"), pname or "~", effects()], [S("number"), num, effects()]])
    add(L, "L")
    add(R, "R")
    add(T, "T")
    add(B, "B")
    body = [S("symbol"), name + "_0_1",
            [S("rectangle"), [S("start"), -hw, hh], [S("end"), hw, -hh], stroke(0.254),
             [S("fill"), [S("type"), S("background")]]]]
    for i, t in enumerate(sd.get("title", [])):
        body.append([S("text"), t, [S("at"), 0, -i * 2.54 + 2.54, 0], effects(1.524)])
    full = (N.SYMBOLS and "divgmx:" + name) if prefixed else name
    return [S("symbol"), full, [S("pin_names"), [S("offset"), 1.016]], [S("exclude_from_sim"), S("no")],
            [S("in_bom"), S("yes")], [S("on_board"), S("yes")],
            [S("property"), "Reference", sd["ref"], [S("at"), -hw, hh + 1.27, 0], effects(justify="left bottom")],
            [S("property"), "Value", name, [S("at"), hw, hh + 1.27, 0], effects(justify="right bottom")],
            [S("property"), "Footprint", "", [S("at"), 0, 0, 0], effects(hide=True)],
            [S("property"), "Datasheet", "", [S("at"), 0, 0, 0], effects(hide=True)],
            [S("property"), "Description", "", [S("at"), 0, 0, 0], effects(hide=True)],
            body, [S("symbol"), name + "_1_1"] + pins]


_symcache = {}


def get_symbol(lib_id):
    if lib_id not in _symcache:
        lib, name = lib_id.split(":")
        _symcache[lib_id] = custom_symbol(name) if lib == "divgmx" else lib_symbol(lib, name)
    return _symcache[lib_id]


# ---------------------------------------------------------------------------------------------
# geometry
# ---------------------------------------------------------------------------------------------

def rot_vec(x, y, rot):
    """library vector (y up) -> schematic offset (y down) for a symbol rotated by rot degrees CCW."""
    r = math.radians(rot)
    xr = x * math.cos(r) - y * math.sin(r)
    yr = x * math.sin(r) + y * math.cos(r)
    return round(xr, 4), round(-yr, 4)


DIRS = {0: (1, 0), 90: (0, -1), 180: (-1, 0), 270: (0, 1)}   # screen direction of an angle (y down)


def outward(pin_angle, rot):
    """screen angle pointing away from the body at a pin end."""
    return int((pin_angle + 180 + rot) % 360)


# two-pin library symbols drawn vertically (pin 1 on top) in the library
VERTICAL = {"Device:R", "Device:C", "Device:C_Polarized", "Device:L"}


def part_rot(p):
    r = p["rot"]
    if isinstance(r, (int, float)):
        return int(r)
    vert = p["sym"] in VERTICAL
    if r == "v":
        return 0 if vert else 270
    return 90 if vert else 0


# ---------------------------------------------------------------------------------------------
# schematic writer
# ---------------------------------------------------------------------------------------------

class Sheet:
    def __init__(self, n):
        self.n = n
        self.items = []
        self.libs = {}
        self.pwr = 0

    def lib(self, lib_id):
        if lib_id not in self.libs:
            self.libs[lib_id] = get_symbol(lib_id)
        return self.libs[lib_id]

    def symbol(self, lib_id, at, rot, unit, ref, value, props=(), pins=(), dnp=False, in_bom=True,
               fields_at=None, hide_ref=False):
        x, y = at
        uu = uid(self.n, "sym", ref, unit, lib_id, x, y)
        e = [S("symbol"), [S("lib_id"), lib_id], [S("at"), x, y, rot], [S("unit"), unit],
             [S("exclude_from_sim"), S("no")], [S("in_bom"), S("yes" if in_bom else "no")],
             [S("on_board"), S("yes" if in_bom else "no")], [S("dnp"), S("yes" if dnp else "no")],
             [S("uuid"), uu]]
        fa = fields_at or {}
        rf = fa.get("Reference", ((x, y - 3), None))
        vf = fa.get("Value", ((x, y + 3), None))
        e.append([S("property"), "Reference", ref.split(":")[0], [S("at"), rf[0][0], rf[0][1],
                  rf[2] if len(rf) > 2 else 0], effects(justify=rf[1], hide=hide_ref)])
        e.append([S("property"), "Value", value, [S("at"), vf[0][0], vf[0][1], vf[2] if len(vf) > 2 else 0],
                  effects(justify=vf[1])])
        for k, v in props:
            e.append([S("property"), k, v, [S("at"), x, y, 0], effects(hide=True)])
        for pn in pins:
            e.append([S("pin"), pn, [S("uuid"), uid(uu, "pin", pn)]])
        e.append([S("instances"), [S("project"), PROJECT,
                                   [S("path"), path_of(self.n), [S("reference"), ref.split(":")[0]],
                                    [S("unit"), unit]]]])
        self.items.append(e)

    def power(self, net, at, out_angle):
        self.pwr += 1
        lib_id = "power:GND" if net == "GND" else "power:" + net
        self.lib(lib_id)
        # +V graphic points up at rot 0, GND points down
        base = 270 if net == "GND" else 90
        rot = int((out_angle - base) % 360)
        # screen angle -> library CCW rotation: screen up (90) == lib up
        dx, dy = DIRS[out_angle]
        vpos = (at[0] + dx * 3.2, at[1] + dy * 3.2)
        just, tang = {0: ("left", 0), 180: ("right", 0), 90: ("left", 90), 270: ("right", 90)}[out_angle]
        self.symbol(lib_id, at, rot, 1, "#PWR%d%03d" % (self.n, self.pwr), net, props=[("Footprint", ""),
                    ("Datasheet", ""), ("Description", "")], pins=["1"], in_bom=False,
                    fields_at={"Value": (vpos, just, tang), "Reference": (at, None)}, hide_ref=True)

    def pwr_flag(self, at):
        self.pwr += 1
        self.lib("power:PWR_FLAG")
        self.symbol("power:PWR_FLAG", at, 0, 1, "#FLG%d%02d" % (self.n, self.pwr), "PWR_FLAG",
                    props=[("Footprint", ""), ("Datasheet", ""), ("Description", "")], pins=["1"], in_bom=False,
                    fields_at={"Value": ((at[0], at[1] - 3.5), None), "Reference": (at, None)}, hide_ref=True)

    def label(self, net, at, angle, glob):
        just = "left" if angle in (0, 90) else "right"
        if glob:
            e = [S("global_label"), net, [S("shape"), S("bidirectional")], [S("at"), at[0], at[1], angle],
                 [S("fields_autoplaced"), S("yes")], effects(justify=just), [S("uuid"), uid(self.n, "gl", net, at)],
                 [S("property"), "Intersheetrefs", "${INTERSHEET_REFS}", [S("at"), at[0], at[1], 0],
                  effects(hide=True)]]
        else:
            e = [S("label"), net, [S("at"), at[0], at[1], angle], [S("fields_autoplaced"), S("yes")],
                 effects(justify=just + " bottom"), [S("uuid"), uid(self.n, "lb", net, at)]]
        self.items.append(e)

    def noconnect(self, at):
        self.items.append([S("no_connect"), [S("at"), at[0], at[1]], [S("uuid"), uid(self.n, "nc", at)]])

    def text(self, t, at, size=1.27, angle=0):
        self.items.append([S("text"), t, [S("exclude_from_sim"), S("no")], [S("at"), at[0], at[1], angle],
                           effects(size, "left top"), [S("uuid"), uid(self.n, "tx", t, at)]])

    def rect(self, a, b, kind="default", width=0):
        self.items.append([S("rectangle"), [S("start"), a[0], a[1]], [S("end"), b[0], b[1]], stroke(width, kind),
                           [S("fill"), [S("type"), S("none")]], [S("uuid"), uid(self.n, "rc", a, b)]])

    def line(self, a, b):
        self.items.append([S("polyline"), [S("pts"), [S("xy"), a[0], a[1]], [S("xy"), b[0], b[1]]], stroke(),
                           [S("uuid"), uid(self.n, "ln", a, b)]])

    def write(self, extra=()):
        fname, title = SHEETS[self.n]
        root = [S("kicad_sch"), [S("version"), 20250114], [S("generator"), "eeschema"],
                [S("generator_version"), "9.0"],
                [S("uuid"), ROOT_UUID if self.n == 1 else uid("file", self.n)], [S("paper"), PAPER[self.n]],
                [S("title_block"), [S("title"), "DivGMX: " + title], [S("date"), "2016-11-06"], [S("rev"), "A"],
                 [S("company"), "Designed by MVV (C) 2016"],
                 [S("comment"), 1, "Redrawn in KiCad from docs/divgmx_sch_rev_a.pdf (sheet %d/3), 2026-12-17" % self.n],
                 [S("comment"), 2, "Generated by hw/divgmx_kicad/tools/gen_kicad.py from tools/netlist.py"]],
                [S("lib_symbols")] + list(self.libs.values())]
        root += self.items + list(extra)
        if self.n == 1:
            root.append([S("sheet_instances"), [S("path"), "/", [S("page"), "1"]]])
        root.append([S("embedded_fonts"), S("no")])
        with open(os.path.join(OUT, fname), "w", encoding="utf-8", newline="\n") as f:
            f.write(dump(root) + "\n")


def net_sheets():
    d = {}
    for p in N.PARTS:
        for net in p["pins"].values():
            if net:
                d.setdefault(net, set()).add(p["sheet"])
    return d


def place_parts(sh, ns):
    k = SCALE[sh.n]
    pinpos = {}                     # (x, y) -> (net, ref.pin)
    for p in [p for p in N.PARTS if p["sheet"] == sh.n]:
        sym = sh.lib(p["sym"])
        ref, _, unit = p["ref"].partition(":")
        unit = int(unit or 1)
        rot = part_rot(p)
        x0, y0 = snap(p["pos"][0] * k), snap(p["pos"][1] * k)
        pins = [q_ for q_ in sym_pins(sym) if q_["unit"] in (0, unit)]
        nums = {q_["num"] for q_ in pins}
        extra = set(p["pins"]) - nums
        assert not extra, "%s: pins %s not in %s" % (p["ref"], extra, p["sym"])
        props = [("Footprint", p["fp"]), ("Datasheet", ""), ("Description", ""), ("Package", p["pkg"])]
        opt = ref in N.OPTIONAL
        if opt:
            props.append(("Optional", "yes: USB host, not needed for the board to work"))
        # field positions
        if p["sym"] in VERTICAL or p["sym"] in ("Device:D", "Device:Crystal", "Jumper:Jumper_2_Open"):
            if rot in (0, 180) and p["sym"] in VERTICAL or rot in (90, 270) and p["sym"] not in VERTICAL:
                fa = {"Reference": ((x0 + 2.2, y0 - 0.8), "left"), "Value": ((x0 + 2.2, y0 + 1.8), "left")}
            else:
                fa = {"Reference": ((x0, y0 - 2.6), None), "Value": ((x0, y0 + 3.4), None)}
        else:
            xs = [x0 + rot_vec(q_["x"], q_["y"], rot)[0] for q_ in pins]
            ys = [y0 + rot_vec(q_["x"], q_["y"], rot)[1] for q_ in pins]
            outs = {outward(q_["angle"], rot) for q_ in pins}
            top = min(ys) - (7.0 if 90 in outs else 2.0)
            bot = max(ys) + (8.0 if 270 in outs else 3.0)
            fa = {"Reference": ((min(xs) + 2.54, top), "left"), "Value": ((min(xs) + 2.54, bot), "left")}
        sh.symbol(p["sym"], (x0, y0), rot, unit, ref, p["value"], props, sorted(nums), dnp=opt, fields_at=fa)
        done = {}
        for q_ in pins:
            num = q_["num"]
            if num not in p["pins"]:
                if q_["type"] == "no_connect":
                    continue
                raise SystemExit("%s pin %s (%s) missing in netlist.py" % (p["ref"], num, q_["name"]))
            net = p["pins"][num]
            dx, dy = rot_vec(q_["x"], q_["y"], rot)
            at = (round(x0 + dx, 4), round(y0 + dy, 4))
            if at in done:          # stacked pins (same net required)
                assert done[at] == net, "%s pin %s stacked with other net" % (p["ref"], num)
                continue
            done[at] = net
            if at in pinpos and pinpos[at][0] != net:
                raise SystemExit("%s.%s touches %s at %s" % (p["ref"], num, pinpos[at][1], at))
            pinpos[at] = (net, "%s.%s" % (ref, num))
            ang = outward(q_["angle"], rot)
            if net is None:
                if q_["type"] != "no_connect":
                    sh.noconnect(at)
            elif net in N.POWER_NETS:
                sh.power(net, at, ang)
            else:
                sh.label(net, at, ang, len(ns[net]) > 1)
    return pinpos


def build_sheet(n, ns):
    sh = Sheet(n)
    place_parts(sh, ns)
    k = SCALE[n]
    # PWR_FLAGs in a row at the bottom left
    for i, (s, net) in enumerate(f for f in N.PWR_FLAGS if f[0] == n):
        at = (snap(25 + 15 * i), snap(PAPER_H[PAPER[n]] - 30))
        sh.pwr_flag(at)
        if net in N.POWER_NETS:
            sh.power(net, at, 270)
        else:
            sh.label(net, at, 270, len(ns[net]) > 1)
    for s, pos, t in N.NOTES:
        if s == n:
            sh.text(t, (snap(pos[0] * k), snap(pos[1] * k)))
    if N.OPTIONAL_FRAME[0] == n:
        _, a, b = N.OPTIONAL_FRAME
        a, b = (snap(a[0] * k), snap(a[1] * k)), (snap(b[0] * k), snap(b[1] * k))
        sh.rect(a, b, "dash", 0.3)
        sh.text("OPTIONAL: USB host VNC2 (parts DNP, field Optional); not needed for the board to work",
                (a[0] + 1.27, a[1] + 2.54), 1.524)
    sh.write()


PAPER_H = {"A2": 420, "A3": 297, "A4": 210}


def build_root():
    sh = Sheet(1)
    k = SCALE[1]

    def box(x0, y0, x1, y1, t):
        a, b = (snap(x0 * k), snap(y0 * k)), (snap(x1 * k), snap(y1 * k))
        sh.rect(a, b)
        sh.text(t, (snap((x0 + x1) / 2 * k) - len(t) * 0.55, snap((y0 + y1) / 2 * k) + 0.6))
        return a, b

    def arrow(x0, y, x1):
        sh.line((snap(x0 * k), snap(y * k)), (snap(x1 * k), snap(y * k)))

    # block diagram as on PDF page 1
    box(200, 70, 300, 300, "FPGA")
    for y, t in ((85, "SDRAM"), (128, "RTC"), (171, "Oscillator"), (214, "SPI FLASH")):
        box(70, y - 15, 170, y + 15, t)
        arrow(170, y, 200)
    for y0, y1, t in ((70, 85, "Audio 2Ch"), (100, 155, "USB Host (optional)"), (170, 185, "JTAG"),
                      (200, 215, "microSD"), (229, 244, "HDMI"), (258, 273, "ZXBUS"), (287, 302, "I2C, SQW")):
        box(330, y0, 430, y1, t)
        arrow(300, (y0 + y1) / 2, 330)
    for y, t in ((105, "USB1"), (127, "USB2"), (149, "6 GPIO/SPI/V2Debug")):
        box(460, y - 8, 560, y + 8, t)
        arrow(430, y, 460)
    box(460, 258, 560, 273, "Button NMI, RESET")
    arrow(430, 265, 460)
    bom = ("Capacitors:\nC1-C2 : 24pF : C0603\nC3-C6 : 47pF : C0603\nC7-C8 : 4n7 : C0603\nC9-C34 : 100nF : C0603\n"
           "C35 : 4.7mF : CT3528\nC36-C39 : 10mF : CT6032\n\nDiodes:\nD1 : 1N148W : SOD323-R\n\nResistors:\n"
           "R1 : 1R : R0603\nR2-R9 : 27R : R0603\nR10-R17 : 270R : R0603\nR18-R22 : 2K4 : R0603\n"
           "R23-R24 : 3K3 : R0603\nR25-R44 : 10K : R0603\n\nTransistors:\nT1-T3 : BC846 : SOT23\n\nCrystals:\n"
           "Q1 : 32.768kHz : TC38H\nQ2 : 12MHz : HC49S\nQG1 : 50MHz : KXO-V97\n\nChips:\n"
           "U1 : EP3C10E144C8N : EQFP144\nU1 : EP4CE10E22C8N : EQFP144\nU1 : EP4CE6/EP3C5 : EQFP144\n"
           "U2 : MT48LC32M8A2 : TSOP54-400\nU3-U4 : 74ALVC164245DGG : TSSOP48DGG\nU5 : W25Q64FVSSIG : SO8_150\n"
           "U6 : 74LVC2G34DCKR : DCK_R-PDSO-G6\nU7-U9 : 74LVC2G07DCKR : DCK_R-PDSO-G6\n"
           "U10 : VNC2-32L1B : QFP80-33N\nU11 : DS1338Z-33+ : SO8_150\n\nBurr-browns:\n"
           "IC1 : LM1117-3.3V-0.8A : SOT223\nIC2 : LM1117-1.2V-0.8A : SOT223\nIC3 : LM1117-2.5V-0.8A : SOT223\n\n"
           "Connectors:\nX1 : ZXBUS : SP64\nX2 : Audio : AUB-13\nX3 : JTAG : BH-10\nX4 : HDMI : HDMI-GK\n"
           "X5 : SDMICRO : MCC-SDMICRO/2\nX6 : GPIO : MA-06-2\nX7 : Bat : jumper\nX8 : I2C : MA-04-1\n"
           "USB1-2 : USBA-G-SMD\n\nJumpers:\nJP1 : jumper : JP4Q\n\nButtons:\nS1 : NMI : TACT-613N-F\n\n"
           "Inductors:\nL1 : 10NH : I0805")
    sh.text("BOM as on PDF page 1 (typos kept: 1N148W = 1N4148W, mF = uF)", (snap(780 * k), snap(60 * k)))
    col = bom.split("\n\nChips:")
    sh.text(col[0], (snap(780 * k), snap(80 * k)))
    sh.text("Chips:" + col[1], (snap(950 * k), snap(80 * k)))
    sh.text("Optional: U10 (VNC2 USB host) with USB1, USB2, X6 and their parts (sheet 3, DNP).\n" + N.UNNAMED_NOTE,
            (snap(70 * k), snap(380 * k)))
    sheets = []
    for i, n in enumerate((2, 3)):
        fname, title = SHEETS[n]
        at = (snap(70 * k) + i * 90, snap(440 * k))
        size = (70, 25)
        sheets.append([S("sheet"), [S("at"), at[0], at[1]], [S("size"), size[0], size[1]],
                       [S("exclude_from_sim"), S("no")], [S("in_bom"), S("yes")], [S("on_board"), S("yes")],
                       [S("dnp"), S("no")], [S("fields_autoplaced"), S("yes")], stroke(0.1524, "solid"),
                       [S("fill"), [S("color"), 0, 0, 0, 0.0]], [S("uuid"), SHEET_UUID[n]],
                       [S("property"), "Sheetname", title, [S("at"), at[0], at[1] - 0.7, 0],
                        effects(justify="left bottom")],
                       [S("property"), "Sheetfile", fname, [S("at"), at[0], at[1] + size[1] + 0.6, 0],
                        effects(justify="left top")],
                       [S("instances"), [S("project"), PROJECT, [S("path"), "/" + ROOT_UUID,
                                                                 [S("page"), str(n)]]]]])
    sh.write(sheets)


def write_lib():
    syms = [custom_symbol(n, prefixed=False) for n in N.SYMBOLS]
    root = [S("kicad_symbol_lib"), [S("version"), 20241209], [S("generator"), "gen_kicad"],
            [S("generator_version"), "9.0"]] + syms
    with open(os.path.join(OUT, PROJECT + ".kicad_sym"), "w", encoding="utf-8", newline="\n") as f:
        f.write(dump(root) + "\n")
    with open(os.path.join(OUT, "sym-lib-table"), "w", encoding="utf-8", newline="\n") as f:
        f.write('(sym_lib_table\n  (version 7)\n  (lib (name "divgmx")(type "KiCad")'
                '(uri "${KIPRJMOD}/divgmx.kicad_sym")(options "")(descr "DivGMX parts missing in KiCad"))\n)\n')
    pro = os.path.join(OUT, PROJECT + ".kicad_pro")
    if not os.path.exists(pro):
        with open(pro, "w", encoding="utf-8", newline="\n") as f:
            f.write('{\n  "meta": {\n    "filename": "divgmx.kicad_pro",\n    "version": 1\n  },\n'
                    '  "sheets": [\n    ["%s", "Root"],\n    ["%s", "%s"],\n    ["%s", "%s"]\n  ]\n}\n'
                    % (ROOT_UUID, SHEET_UUID[2], SHEETS[2][1], SHEET_UUID[3], SHEETS[3][1]))


def main():
    ns = net_sheets()
    write_lib()
    build_root()
    build_sheet(2, ns)
    build_sheet(3, ns)
    print("written to", OUT)


if __name__ == "__main__":
    main()
