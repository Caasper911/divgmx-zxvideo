#!/usr/bin/env python3
"""Preview of m512demo (Pentagon 4096 512 multicolour) without hardware.

Runs the real code (m512demo.bin at #8000, labels from m512demo.sym) in a small
Z80 interpreter (only the instructions the demo uses) with a 48K ROM for the font
at #3D00 and the 128K paging of #7FFD (RAM page at #C000; pages 5 and 2 fixed at
#4000 / #8000). HALT = one frame; the interrupt there must
go through the demo's IM2 table to a bare RET (an IM1 interrupt = the ROM handler
with its KEY-SCAN of all rows is an error). Keys are pressed by a script when the demo waits on a screen; then
the card's picture is rendered to preview_<name>.png, 720x576 as on HDMI: border
104 points left / right and 48 lines (x2) top / bottom, the 512x192 paper 1:1
across, every host line twice. The paper by the rules of the mode, independent of
the demo's routines:
  #EFF7 = #22: cell c of pixel row y: left byte page 5 #0000+a, attribute page 4
               #0000+a; right byte page 5 #2000+a, attribute page 4 #2000+a
  #EFF7 = #02: the same pixels, attributes page 5 #1800 / #3800 + 32 * (y / 8) + c
  #EFF7 = #00: normal 256x192 screen (each point twice)
FLASH drawn in its first phase (INK as INK); preview_3_text_flash.png the other one.
preview_1_dashes_zoom.png: the top-left 160 x 48 points of the paper of screen 1, x4.

Also checks: column range of every character, writes outside the video areas
(ROM, system variables, code), HALT with interrupts off, the screen 5 page 4
animation against the beam (every attribute write of pixel row y before T
224 * (80 + y) + 68, the frame as the beam sees it = the frame after the update),
the clean return to BASIC (#EFF7 = 0, #7FFD = #10, SP, H'L').
Keyboard: every IN from port #FE must read one allowed half row (high byte #FD
#FB #DF #BF, never the rows of the card's OSD keys CS SS M 5..8), no instruction
may run with interrupts on in IM1 or in the ROM, IM1 and I = #3F at the return.

Usage: python -I preview.py [path/to/48.rom]
"""
import os
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
ROMS = [r"C:/hobby/tools/unreal/rom/48.rom", r"C:/hobby/tools/ZEsarUX/48.rom",
        r"C:/hobby/karabas-go-core-quadspeccy/src/roms/48.rom"]
FRAME_T = 71680
ALLOWED_ROWS = {0xFD, 0xFB, 0xDF, 0xBF}
KEYS = {"enter": (0xBF, 0), "q": (0xFB, 0), "a": (0xFD, 0), "p": (0xDF, 0), "w": (0xFB, 1),
        "h": (0xBF, 4)}
IM2_T = 4 + 19 + 10     # HALT NOP end + IM2 acknowledge + the handler (RET)
LINE_T = 224
PAPER_T0 = 80 * LINE_T + 68   # first paper point of pixel row 0
WR_T = 20               # a write counted at the start of its instruction + this (safe side)
BORDER_X, BORDER_Y = 104, 48

S_, Z_, H_, PV_, N_, C_ = 0x80, 0x40, 0x10, 0x04, 0x02, 0x01


def parity(v):
    return PV_ if bin(v).count("1") % 2 == 0 else 0


class Z80:
    def __init__(self, mem, port_in, port_out):
        self.m = mem
        self.port_in = port_in
        self.port_out = port_out
        self.a = self.f = self.b = self.c = self.d = self.e = self.h = self.l = 0
        self.alt = [0] * 8          # a f b c d e h l
        self.sp = self.pc = self.iy = 0
        self.t = 0
        self.halted = False
        self.write_hook = None
        self.banks = [bytearray(0x4000) for _ in range(8)]   # RAM pages at #C000
        self.page = 0
        self.im = 1
        self.iff = 1
        self.i = 0x3F
        self.ei_delay = False       # no interrupt right after EI

    def rd(self, a):
        a &= 0xFFFF
        if a >= 0xC000:
            return self.banks[self.page][a - 0xC000]
        return self.m[a]

    def wr(self, a, v):
        a &= 0xFFFF
        if a < 0x4000:
            raise RuntimeError("write to ROM at %04X (pc %04X)" % (a, self.pc))
        if a >= 0xC000:
            self.banks[self.page][a - 0xC000] = v & 0xFF
        else:
            self.m[a] = v & 0xFF
        if self.write_hook:
            self.write_hook(a, self.t)

    def rw(self, a):
        return self.rd(a) | self.rd(a + 1) << 8

    def ww(self, a, v):
        self.wr(a, v & 0xFF)
        self.wr(a + 1, v >> 8)

    def fetch(self):
        v = self.rd(self.pc)
        self.pc = (self.pc + 1) & 0xFFFF
        return v

    def fetchw(self):
        v = self.fetch()
        return v | self.fetch() << 8

    def push(self, v):
        self.sp = (self.sp - 2) & 0xFFFF
        self.ww(self.sp, v)

    def pop(self):
        v = self.rw(self.sp)
        self.sp = (self.sp + 2) & 0xFFFF
        return v

    def getrp(self, p):
        return [self.b << 8 | self.c, self.d << 8 | self.e, self.h << 8 | self.l, self.sp][p]

    def setrp(self, p, v):
        v &= 0xFFFF
        if p == 0:
            self.b, self.c = v >> 8, v & 0xFF
        elif p == 1:
            self.d, self.e = v >> 8, v & 0xFF
        elif p == 2:
            self.h, self.l = v >> 8, v & 0xFF
        else:
            self.sp = v

    def getr(self, r):
        if r == 6:
            return self.rd(self.h << 8 | self.l)
        return [self.b, self.c, self.d, self.e, self.h, self.l, None, self.a][r]

    def setr(self, r, v):
        v &= 0xFF
        if r == 6:
            self.wr(self.h << 8 | self.l, v)
        else:
            setattr(self, "bcdehl_a"[r], v)

    def cond(self, y):
        f = self.f
        return [not f & Z_, f & Z_, not f & C_, f & C_,
                not f & PV_, f & PV_, not f & S_, f & S_][y]

    def szp(self, v):
        return (v & S_) | (0 if v else Z_) | parity(v)

    def alu(self, y, v):
        a = self.a
        if y in (0, 1, 2, 3, 7):         # add adc sub sbc cp
            cy = self.f & C_ if y in (1, 3) else 0
            if y in (0, 1):
                r = a + v + cy
                hf = (a & 15) + (v & 15) + cy > 15
                ov = (~(a ^ v) & (a ^ r)) & 0x80
                n = 0
            else:
                r = a - v - cy
                hf = (a & 15) - (v & 15) - cy < 0
                ov = ((a ^ v) & (a ^ r)) & 0x80
                n = N_
            res = r & 0xFF
            self.f = (res & S_) | (0 if res else Z_) | (H_ if hf else 0) | \
                     (PV_ if ov else 0) | n | (C_ if r & 0x100 else 0)
            if y != 7:
                self.a = res
        elif y == 4:
            self.a = a & v
            self.f = self.szp(self.a) | H_
        elif y == 5:
            self.a = a ^ v
            self.f = self.szp(self.a)
        else:
            self.a = a | v
            self.f = self.szp(self.a)

    def cb(self):
        op = self.fetch()
        x, y, z = op >> 6, (op >> 3) & 7, op & 7
        v = self.getr(z)
        t = 15 if z == 6 else 8
        if x == 0:
            cy = self.f & C_
            if y == 0:
                r, c = (v << 1 | v >> 7) & 0xFF, v >> 7
            elif y == 1:
                r, c = (v >> 1 | v << 7) & 0xFF, v & 1
            elif y == 2:
                r, c = (v << 1 | cy) & 0xFF, v >> 7
            elif y == 3:
                r, c = (v >> 1 | cy << 7) & 0xFF, v & 1
            elif y == 4:
                r, c = (v << 1) & 0xFF, v >> 7
            elif y == 5:
                r, c = (v >> 1) | (v & 0x80), v & 1
            elif y == 7:
                r, c = v >> 1, v & 1
            else:
                raise RuntimeError("CB %02X" % op)
            self.setr(z, r)
            self.f = self.szp(r) | (C_ if c else 0)
        elif x == 1:
            self.f = (self.f & C_) | H_ | (0 if v >> y & 1 else Z_ | PV_)
            t = 12 if z == 6 else 8
        elif x == 2:
            self.setr(z, v & ~(1 << y))
        else:
            self.setr(z, v | 1 << y)
        return t

    def step(self):
        self.ei_delay = False
        op = self.fetch()
        x, y, z, p, q = op >> 6, (op >> 3) & 7, op & 7, (op >> 3) >> 1 & 3, (op >> 3) & 1
        t = 4
        if x == 0:
            if z == 0:
                if y == 0:
                    pass
                elif y == 1:
                    self.a, self.f, self.alt[0], self.alt[1] = self.alt[0], self.alt[1], self.a, self.f
                elif y == 2:
                    d = self.fetch()
                    self.b = (self.b - 1) & 0xFF
                    if self.b:
                        self.pc = (self.pc + (d ^ 0x80) - 0x80) & 0xFFFF
                        t = 13
                    else:
                        t = 8
                else:
                    d = self.fetch()
                    if y == 3 or self.cond(y - 4):
                        self.pc = (self.pc + (d ^ 0x80) - 0x80) & 0xFFFF
                        t = 12
                    else:
                        t = 7
            elif z == 1:
                if q == 0:
                    self.setrp(p, self.fetchw())
                    t = 10
                else:
                    r = self.getrp(2) + self.getrp(p)
                    self.f = (self.f & (S_ | Z_ | PV_)) | (C_ if r > 0xFFFF else 0)
                    self.setrp(2, r)
                    t = 11
            elif z == 2:
                if op == 0x02:
                    self.wr(self.getrp(0), self.a); t = 7
                elif op == 0x12:
                    self.wr(self.getrp(1), self.a); t = 7
                elif op == 0x22:
                    self.ww(self.fetchw(), self.getrp(2)); t = 16
                elif op == 0x32:
                    self.wr(self.fetchw(), self.a); t = 13
                elif op == 0x0A:
                    self.a = self.rd(self.getrp(0)); t = 7
                elif op == 0x1A:
                    self.a = self.rd(self.getrp(1)); t = 7
                elif op == 0x2A:
                    self.setrp(2, self.rw(self.fetchw())); t = 16
                else:
                    self.a = self.rd(self.fetchw()); t = 13
            elif z == 3:
                self.setrp(p, self.getrp(p) + (1 if q == 0 else -1))
                t = 6
            elif z in (4, 5):
                v = self.getr(y)
                r = (v + (1 if z == 4 else -1)) & 0xFF
                self.setr(y, r)
                self.f = (self.f & C_) | (r & S_) | (0 if r else Z_) | (N_ if z == 5 else 0)
                t = 11 if y == 6 else 4
            elif z == 6:
                self.setr(y, self.fetch())
                t = 10 if y == 6 else 7
            else:
                a, cy = self.a, self.f & C_
                if y == 0:      # rlca
                    self.a = (a << 1 | a >> 7) & 0xFF; cy = a >> 7
                elif y == 1:    # rrca
                    self.a = (a >> 1 | a << 7) & 0xFF; cy = a & 1
                elif y == 2:    # rla
                    self.a = (a << 1 | cy) & 0xFF; cy = a >> 7
                elif y == 3:    # rra
                    self.a = (a >> 1 | cy << 7) & 0xFF; cy = a & 1
                elif y == 5:    # cpl
                    self.a = a ^ 0xFF
                elif y == 6:    # scf
                    cy = 1
                elif y == 7:    # ccf
                    cy ^= 1
                else:
                    raise RuntimeError("daa not supported")
                self.f = (self.f & (S_ | Z_ | PV_)) | cy
        elif x == 1:
            if op == 0x76:
                self.halted = True
            else:
                self.setr(y, self.getr(z))
                t = 7 if (y == 6 or z == 6) else 4
        elif x == 2:
            self.alu(y, self.getr(z))
            t = 7 if z == 6 else 4
        else:
            if z == 0:
                if self.cond(y):
                    self.pc = self.pop(); t = 11
                else:
                    t = 5
            elif z == 1:
                if q == 0:
                    v = self.pop()
                    if p == 3:
                        self.a, self.f = v >> 8, v & 0xFF
                    else:
                        self.setrp(p, v)
                    t = 10
                elif p == 0:
                    self.pc = self.pop(); t = 10
                elif p == 1:
                    for i in range(2, 8):
                        r = "  bcdehl"[i]
                        v = getattr(self, r)
                        setattr(self, r, self.alt[i])
                        self.alt[i] = v
                elif p == 2:
                    self.pc = self.getrp(2)
                else:
                    self.sp = self.getrp(2); t = 6
            elif z == 2:
                nn = self.fetchw()
                if self.cond(y):
                    self.pc = nn
                t = 10
            elif z == 3:
                if y == 0:
                    self.pc = self.fetchw(); t = 10
                elif y == 1:
                    t = self.cb()
                elif y == 2:
                    n = self.fetch(); self.port_out(self.a << 8 | n, self.a); t = 11
                elif y == 3:
                    n = self.fetch(); self.a = self.port_in(self.a << 8 | n); t = 11
                elif y == 5:
                    self.d, self.e, self.h, self.l = self.h, self.l, self.d, self.e
                elif y == 6:
                    self.iff = 0
                elif y == 7:
                    self.iff = 1
                    self.ei_delay = True
                else:
                    raise RuntimeError("opcode %02X at %04X" % (op, self.pc - 1))
            elif z == 4:
                nn = self.fetchw()
                if self.cond(y):
                    self.push(self.pc); self.pc = nn; t = 17
                else:
                    t = 10
            elif z == 5:
                if q == 0:
                    v = self.a << 8 | self.f if p == 3 else self.getrp(p)
                    self.push(v); t = 11
                elif p == 0:
                    nn = self.fetchw(); self.push(self.pc); self.pc = nn; t = 17
                elif p == 2:
                    t = self.ed()
                elif p == 3:
                    o2 = self.fetch()
                    if o2 != 0x21:
                        raise RuntimeError("FD %02X" % o2)
                    self.iy = self.fetchw(); t = 14
                else:
                    raise RuntimeError("DD prefix not supported")
            elif z == 6:
                self.alu(y, self.fetch()); t = 7
            else:
                self.push(self.pc); self.pc = y * 8; t = 11
        self.t += t

    def ed(self):
        op = self.fetch()
        if op == 0x73:
            self.ww(self.fetchw(), self.sp); return 20
        if op == 0x7B:
            self.sp = self.rw(self.fetchw()); return 20
        if op == 0x53:
            self.ww(self.fetchw(), self.getrp(1)); return 20
        if op == 0x5B:
            self.setrp(1, self.rw(self.fetchw())); return 20
        if op == 0x56:
            self.im = 1; return 8
        if op == 0x5E:
            self.im = 2; return 8
        if op == 0x47:
            self.i = self.a; return 9
        if op == 0x79:
            self.port_out(self.getrp(0), self.a); return 12
        if op == 0xB0:
            self.wr(self.getrp(1), self.rd(self.getrp(2)))
            self.setrp(2, self.getrp(2) + 1)
            self.setrp(1, self.getrp(1) + 1)
            self.setrp(0, self.getrp(0) - 1)
            if self.getrp(0):
                self.pc = (self.pc - 2) & 0xFFFF
                return 21
            return 16
        raise RuntimeError("ED %02X at %04X" % (op, self.pc - 2))


# ---------------------------------------------------------------------------
# the mode
def zx_off(y, c):
    """pixel row 0..191, byte column 0..31 -> ZX screen pixel offset 0..#17FF"""
    return (y & 0xC0) << 5 | (y & 7) << 8 | (y & 0x38) << 2 | c


def off_row(off):
    """pixel / attribute offset (13 bits) -> pixel row"""
    return ((off >> 11) & 3) << 6 | ((off >> 5) & 7) << 3 | (off >> 8) & 7


def zx_rgb(i, bright):
    v = 0xFF if bright else 0xC0
    return ((v if i & 2 else 0), (v if i & 4 else 0), (v if i & 1 else 0))


def picture(p5, p4, mode, border, flash=False):
    """card's picture 720x288 (host lines; written twice to the PNG)"""
    bcol = zx_rgb(border, False)
    rows = []
    for yy in range(192 + 2 * BORDER_Y):
        y = yy - BORDER_Y
        if not 0 <= y < 192:
            rows.append([bcol] * 720)
            continue
        row = [bcol] * BORDER_X
        for c in range(32):
            off = zx_off(y, c)
            if mode & 0x02:
                if mode & 0x20:
                    halves = ((p5[off], p4[off]), (p5[0x2000 + off], p4[0x2000 + off]))
                else:
                    ao = (y >> 3) * 32 + c
                    halves = ((p5[off], p5[0x1800 + ao]), (p5[0x2000 + off], p5[0x3800 + ao]))
                for pix, a in halves:
                    for b in range(8):
                        bit = pix >> (7 - b) & 1
                        if a & 0x80 and flash:
                            bit ^= 1
                        col = a & 7 if bit else a >> 3 & 7
                        row.append(zx_rgb(col, a & 0x40))
            else:
                pix, a = p5[off], p5[0x1800 + (y >> 3) * 32 + c]
                for b in range(8):
                    bit = pix >> (7 - b) & 1
                    if a & 0x80 and flash:
                        bit ^= 1
                    col = a & 7 if bit else a >> 3 & 7
                    row += [zx_rgb(col, a & 0x40)] * 2
        row += [bcol] * BORDER_X
        rows.append(row)
    return rows


def write_png(rows, path):
    w, h = len(rows[0]), len(rows) * 2
    lines = []
    for row in rows:
        line = b"".join(bytes(c) for c in row)
        lines += [line, line]
    raw = b"".join(b"\0" + r for r in lines)

    def chunk(tag, data):
        c = tag + data
        return struct.pack(">I", len(data)) + c + struct.pack(">I", zlib.crc32(c) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + \
        chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def main():
    rom = sys.argv[1] if len(sys.argv) > 1 else next((r for r in ROMS if os.path.exists(r)), None)
    if not rom:
        sys.exit("48K ROM not found (font at #3D00): give its path")
    sym = {}
    for ln in open(os.path.join(HERE, "m512demo.sym")):
        name, _, val = ln.partition(": EQU ")
        sym[name.strip()] = int(val, 16)
    mem = bytearray(65536)
    mem[0:0x4000] = open(rom, "rb").read()[:0x4000]
    code = open(os.path.join(HERE, "m512demo.bin"), "rb").read()
    mem[0x8000:0x8000 + len(code)] = code

    st = {"eff7": 0, "7ffd": 0x10, "border": 7, "key": None}
    modes_seen = set()

    rows_read = {}                   # high byte of every IN from #FE -> count

    def port_in(port):
        if port & 1:
            return 0xFF
        hi = port >> 8
        if port & 0xFF == 0xFE:
            rows_read[hi] = rows_read.get(hi, 0) + 1
        v = 0xFF
        if st["key"]:
            row, bit = KEYS[st["key"]]
            if not hi & ~row & 0xFF:     # the key's row selected (its address bit 0)
                v &= ~(1 << bit) & 0xFF
        return v

    cpu = None

    def port_out(port, v):
        if port == 0xEFF7:
            st["eff7"] = v
            modes_seen.add(v)
            if v not in (0x00, 0x22, 0x02):
                sys.exit("#EFF7 = #%02X written" % v)
        elif port == 0x7FFD:
            st["7ffd"] = v
            cpu.page = v & 7
            if v not in (0x10, 0x14):
                sys.exit("#7FFD = #%02X written" % v)
        elif not port & 1:
            st["border"] = v & 7

    cpu = Z80(mem, port_in, port_out)
    page0 = cpu.banks[0]
    page0[0x3F58:0x4000] = bytes(range(0xA8))       # something (UDGs) in page 0 at #FF58

    def snap_pages():
        return mem[0x4000:0x8000], bytes(cpu.banks[4])

    # run as RANDOMIZE USR 32768 from BASIC: return address on the stack, H'L' set
    cpu.t = 0
    cpu.sp = 0x7FF0
    cpu.push(0x2D2B)                 # a fake return address into the ROM
    cpu.alt[6], cpu.alt[7] = 0x10, 0x2E
    cpu.iy = 0x5C3A
    cpu.pc = sym["start"]
    ret_sp = cpu.sp + 2

    bad = []
    selfmod = {sym["for_lines.cb"] + 1, sym["for_lines.cb"] + 2,
               sym["anim_frame.sp"] + 1, sym["anim_frame.sp"] + 2}
    frame_t0 = [0]
    beam = {"on": False, "log": [], "snap": None, "margin": None, "late": 0, "frames": 0,
            "torn": 0, "worst_end": 0, "lines": set()}

    def hook(a, t):
        if beam["on"] and a >= 0xC000 and cpu.page == 4 and (a & 0x1FFF) < 0x1800:
            beam["log"].append((t + WR_T - frame_t0[0], a, cpu.rd(a)))
        if a in selfmod:
            return
        if 0x5B00 <= a < 0x6000 or 0x7B00 <= a < 0x7F00 or 0x8000 <= a < sym["saved_sp"] or \
                sym["code_end"] <= a < 0xBE00 or 0xBF00 < a < 0xBFBF or 0xBFBF < a < 0xC000:
            if len(bad) < 10:
                bad.append((a, cpu.pc))
    cpu.write_hook = hook

    def check_beam_frame():
        beam["frames"] += 1
        seen = dict(beam["snap"])
        for t, a, v in beam["log"]:
            y = off_row(a & 0x1FFF)
            beam["lines"].add(y)
            margin = PAPER_T0 + y * LINE_T - t
            if beam["margin"] is None or margin < beam["margin"][0]:
                beam["margin"] = (margin, y, beam["frames"])
            if margin > 0:
                seen[a] = v
            else:
                beam["late"] += 1
            beam["worst_end"] = max(beam["worst_end"], t)
        final = {a: cpu.banks[4][a - 0xC000] for a in seen}
        if seen != final:
            beam["torn"] += 1

    halts = {sym["wait_key.w"] + 2: "wait", sym["cmp_show.w"] + 2: "cmp", sym["anim"] + 2: "anim"}
    # (where, count of halts there since the last event, action, picture name)
    script = [("wait", 5, "enter", "1_dashes"),
              ("wait", 5, "a", "2_bars"),
              ("wait", 5, "p", "3_text"),
              ("cmp", 10, None, "4_compare_a"),
              ("cmp", 50, None, "4_compare_b"),
              ("cmp", 10, "w", None),
              ("anim", 3, None, "5_anim_a"),
              ("anim", 8, None, "5_anim_b"),
              ("anim", 8, None, "5_anim_c"),
              ("anim", 40, "h", None),
              ("wait", 5, "q", "6_screen1_again")]
    ev = 0
    count = 0
    frame = 0
    press_end = -1
    pngs = []
    steps = 0
    anim_worst = 0
    im1_risk = 0                     # instructions with an interrupt possible in IM1
    rom_pc = set()                   # ROM addresses run by the demo
    run_steps = 0
    while True:
        if cpu.pc == 0x2D2B and cpu.sp == ret_sp:
            break
        if run_steps and cpu.iff and not cpu.ei_delay and cpu.im != 2:   # (before the first DI: BASIC)
            im1_risk += 1
        if cpu.pc < 0x4000:
            rom_pc.add(cpu.pc)
        run_steps += 1
        if cpu.pc == sym["draw_char"]:
            col, flags = mem[sym["pr_col"]], mem[sym["pr_flags"]]
            if col >= (32 if flags & 1 else 64) or mem[sym["pr_row"]] > (22 if flags & 2 else 23):
                sys.exit("character outside the screen: row %d col %d flags %d" % (
                    mem[sym["pr_row"]], col, flags))
        cpu.step()
        steps += 1
        if steps > 200_000_000:
            sys.exit("runaway")
        if not cpu.halted:
            continue
        cpu.halted = False
        if not cpu.iff:
            sys.exit("HALT with interrupts off at %04X: hangs" % (cpu.pc - 1))
        if cpu.im != 2:
            sys.exit("interrupt in IM%d at %04X: the ROM IM1 handler (KEY-SCAN) would run" % (
                cpu.im, cpu.pc - 1))
        vec = cpu.rw(cpu.i << 8 | 0xFF)
        if vec < 0x4000 or cpu.rd(vec) != 0xC9:
            sys.exit("IM2 vector %04X is not a RET" % vec)
        cpu.iff = 0                          # the handler is a bare RET
        where = halts.get(cpu.pc, "other")
        in_anim = where == "anim"
        if in_anim and beam["on"]:
            anim_worst = max(anim_worst, cpu.t - frame_t0[0])
            check_beam_frame()
        beam["on"] = in_anim and cpu.im == 2
        frame += 1
        cpu.t = (cpu.t // FRAME_T + 1) * FRAME_T
        frame_t0[0] = cpu.t
        cpu.t += IM2_T
        if beam["on"]:
            beam["log"] = []
            beam["snap"] = {0xC000 + o: cpu.banks[4][o] for o in list(range(0x1800)) + list(range(0x2000, 0x3800))}
        if frame == press_end:
            st["key"] = None
        if ev < len(script) and where == script[ev][0] and st["key"] is None:
            count += 1
            if count >= script[ev][1]:
                _, _, key, name = script[ev]
                if name:
                    p5, p4 = snap_pages()
                    if name.startswith("4_compare"):
                        name = "4_compare_" + {0x22: "mc", 0x02: "8x8"}.get(st["eff7"], "%02X" % st["eff7"])
                    path = os.path.join(HERE, "preview_%s.png" % name)
                    write_png(picture(p5, p4, st["eff7"], st["border"]), path)
                    pngs.append((path, st["eff7"], st["7ffd"]))
                    if name == "1_dashes":       # top-left corner of the paper, x4
                        rows = picture(p5, p4, st["eff7"], st["border"])
                        crop = [[c for c in r[BORDER_X:BORDER_X + 160] for _ in range(4)]
                                for r in rows[BORDER_Y:BORDER_Y + 48] for _ in range(2)]
                        path = os.path.join(HERE, "preview_1_dashes_zoom.png")
                        write_png(crop, path)
                        pngs.append((path, st["eff7"], st["7ffd"]))
                    if name == "3_text":
                        path = os.path.join(HERE, "preview_3_text_flash.png")
                        write_png(picture(p5, p4, st["eff7"], st["border"], True), path)
                        pngs.append((path, st["eff7"], st["7ffd"]))
                if key:
                    st["key"] = key
                    press_end = frame + 5
                ev += 1
                count = 0
        if frame > 2000:
            sys.exit("no return to BASIC after 2000 frames (script event %d)" % ev)

    for p, e, m in pngs:
        print("%s  (#EFF7 = #%02X, #7FFD = #%02X)" % (os.path.basename(p), e, m))
    print("#EFF7 values written: %s" % ", ".join("#%02X" % v for v in sorted(modes_seen)))
    print("returned to BASIC at frame %d: #EFF7 = #%02X, #7FFD = #%02X, border %d, SP %s, H'L' %s, "
          "#5800 = #%02X" % (frame, st["eff7"], st["7ffd"], st["border"],
                             "ok" if cpu.sp == ret_sp else "BAD %04X" % cpu.sp,
                             "ok" if (cpu.alt[6], cpu.alt[7]) == (0x10, 0x2E) else "BAD", mem[0x5800]))
    print("page 0 at #FF58 untouched: %s" % (page0[0x3F58:0x4000] == bytes(range(0xA8))))
    print("writes outside the video areas / variables: %s" % (
        "none" if not bad else ", ".join("%04X (pc %04X)" % b for b in bad)))
    print("screen 5 frame (IM2 handler %d T): worst %d T of %d to the next HALT" % (IM2_T, anim_worst, FRAME_T))
    m = beam["margin"]
    print("screen 5 beam check (%d frames, rows %d..%d written): worst margin of an attribute write "
          "ahead of the beam %d T (pixel row %d, frame %d), last write at %d T, late writes %d, "
          "frames seen torn %d" % (beam["frames"], min(beam["lines"]), max(beam["lines"]), m[0], m[1],
                                   m[2], beam["worst_end"], beam["late"], beam["torn"]))
    print("IM / I at the return: IM%d, I = #%02X%s" % (cpu.im, cpu.i,
          "" if (cpu.im, cpu.i) == (1, 0x3F) else "  BAD"))
    print("keyboard rows read (IN from #FE, high byte: count): %s -> %s" % (
        ", ".join("#%02X: %d" % kv for kv in sorted(rows_read.items())),
        "ok (only #FD #FB #DF #BF)" if set(rows_read) <= ALLOWED_ROWS else "BAD"))
    print("instructions with an interrupt possible in IM1: %d%s; ROM code run: %s" % (
        im1_risk, "" if im1_risk == 0 else "  BAD",
        "none" if not rom_pc else "BAD " + " ".join("%04X" % a for a in sorted(rom_pc)[:10])))
    print("code %d bytes at #8000..#%04X" % (len(code), 0x8000 + len(code) - 1))


if __name__ == "__main__":
    main()
