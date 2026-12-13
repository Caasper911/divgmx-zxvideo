#!/usr/bin/env python3
"""Preview of d512x384 (card mode "+512x384" over Pentagon 512x192) without hardware.

Runs the real code (d512x384.bin at #8000, labels from d512x384.sym) in a small Z80
interpreter (only the instructions the demo uses; Z80 core from m512demo) with a 48K
ROM for the font at #3D00 and the 128K paging of #7FFD (RAM page at #C000; pages 5 and 2
fixed at #4000 / #8000). HALT = one frame; the interrupt there must
go through the demo's IM2 table to a bare RET (an IM1 interrupt = the ROM handler
with its KEY-SCAN of all rows is an error). Keys are pressed by a script when the demo waits on a screen; then the
card's picture is rendered to preview_<name>.png: 512x384 final points, each 2x2 = 1024x768
as on HDMI. The picture by the rules of the mode, independent of the demo's routines:
  final line Y: screen S = 5 (Y even) / 7 (Y odd), 512x192 line y = Y >> 1, cell c:
    left byte  page S #0000 + a, right byte page S #2000 + a  (a = ZX pixel offset of y, c)
    #EFF7 = #02: attributes page S #1800 / #3800 + 32 * (y / 8) + c
    #EFF7 = #22: attributes page 4 (S = 5) / page 6 (S = 7) #0000 + a / #2000 + a
preview_1_grid_zoom.png: final points x 0..255, Y 16..111 of screen 1, x4.
preview_1_grid_at720x576.png: what a card left at 720x576 shows: screen 5 only, every
512x192 line twice (scaled to the same 1024x768).

Also checks: column / row range of every character, writes outside the intended areas
(ROM, system variables, code, pages 4 / 6 outside the attribute areas, page 0 except the
paging test byte), the #EFF7 / #7FFD values, HALT with interrupts off, the animation of
screen 5 against the card's reading (final line Y fetched at about host line
30 + (Y - 1) * 2 * 320 / 864, T = 224 * that: every pixel write of line Y before it, the frame
as the card sees it = the frame after the update, the lines exactly where the variables
say), page 7 #EC00-#FFFF (128 BASIC editor) restored, the clean return to BASIC
(#EFF7 = 0, #7FFD = #10, SP, H'L').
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
WR_T = 20               # a write counted at the start of its instruction + this (safe side)


def read_t(y):
    """host T of the frame at which the card fetches final line y (0..383)"""
    return LINE_T * (30 + (y - 1) * 2 * 320 / 864)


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
                elif y == 4:    # ex (sp),hl
                    v = self.rw(self.sp)
                    self.ww(self.sp, self.getrp(2))
                    self.setrp(2, v)
                    t = 19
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
        if op in (0x43, 0x63):                     # ld (nn),bc / hl
            self.ww(self.fetchw(), self.getrp((op >> 4) & 3)); return 20
        if op in (0x4B, 0x6B):                     # ld bc / hl,(nn)
            self.setrp((op >> 4) & 3, self.rw(self.fetchw())); return 20
        if op in (0x42, 0x52, 0x62, 0x72):         # sbc hl,rr
            hl, v, cy = self.getrp(2), self.getrp((op >> 4) & 3), self.f & C_
            r = hl - v - cy
            res = r & 0xFFFF
            ov = ((hl ^ v) & (hl ^ r)) & 0x8000
            self.f = (S_ if res & 0x8000 else 0) | (0 if res else Z_) | (PV_ if ov else 0) | N_ | \
                (C_ if r < 0 else 0) | (H_ if (hl & 0xFFF) - (v & 0xFFF) - cy < 0 else 0)
            self.setrp(2, res)
            return 15
        if op == 0x44:                             # neg
            v = self.a
            self.a = 0
            self.alu(2, v)
            return 8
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
    """512x192 line 0..191, byte column 0..31 -> ZX screen pixel offset 0..#17FF"""
    return (y & 0xC0) << 5 | (y & 7) << 8 | (y & 0x38) << 2 | c


def off_line(off):
    """pixel offset (13 bits) -> 512x192 line"""
    return ((off >> 11) & 3) << 6 | ((off >> 5) & 7) << 3 | (off >> 8) & 7


def zx_rgb(i, bright):
    v = 0xFF if bright else 0xC0
    return ((v if i & 2 else 0), (v if i & 4 else 0), (v if i & 1 else 0))


def picture(pg, mode):
    """card's 512x384 picture (rows of RGB tuples) from pages pg[4..7]"""
    assert mode in (0x02, 0x22), "mode #%02X" % mode
    rows = []
    for yy in range(384):
        scr = pg[7] if yy & 1 else pg[5]
        mca = pg[6] if yy & 1 else pg[4]
        y = yy >> 1
        row = []
        for c in range(32):
            off = zx_off(y, c)
            if mode & 0x20:
                halves = ((scr[off], mca[off]), (scr[0x2000 + off], mca[0x2000 + off]))
            else:
                ao = (y >> 3) * 32 + c
                halves = ((scr[off], scr[0x1800 + ao]), (scr[0x2000 + off], scr[0x3800 + ao]))
            for pix, a in halves:
                for b in range(8):
                    col = a & 7 if pix >> (7 - b) & 1 else a >> 3 & 7
                    row.append(zx_rgb(col, a & 0x40))
        rows.append(row)
    return rows


def picture576(pg, mode):
    """a card at 720x576: screen 5 only as 512x192, every line twice"""
    full = picture({4: pg[4], 5: pg[5], 6: pg[4], 7: pg[5]}, mode)
    return [full[y & ~1] for y in range(384)]


def bits(pg):
    """512x384 pixel bits as 384 integers (bit 511 = x 0)"""
    out = []
    for yy in range(384):
        scr = pg[7] if yy & 1 else pg[5]
        v = 0
        for c in range(32):
            off = zx_off(yy >> 1, c)
            v = v << 16 | scr[off] << 8 | scr[0x2000 + off]
        out.append(v)
    return out


def write_png(rows, path, scale=2):
    w, h = len(rows[0]) * scale, len(rows) * scale
    lines = []
    for row in rows:
        line = b"".join(bytes(c) * scale for c in row)
        lines += [line] * scale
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
    for ln in open(os.path.join(HERE, "d512x384.sym")):
        name, _, val = ln.partition(": EQU ")
        sym[name.strip()] = int(val, 16)
    mem = bytearray(65536)
    mem[0:0x4000] = open(rom, "rb").read()[:0x4000]
    code = open(os.path.join(HERE, "d512x384.bin"), "rb").read()
    mem[0x8000:0x8000 + len(code)] = code

    st = {"eff7": 0, "7ffd": 0x10, "border": 7, "key": None}
    modes_seen, pages_seen = set(), set()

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
            if v not in (0x00, 0x02, 0x22):
                sys.exit("#EFF7 = #%02X written" % v)
        elif port == 0x7FFD:
            st["7ffd"] = v
            pages_seen.add(v)
            cpu.page = v & 7
            if v not in (0x10, 0x14, 0x16, 0x17):
                sys.exit("#7FFD = #%02X written" % v)
        elif not port & 1:
            st["border"] = v & 7

    cpu = Z80(mem, port_in, port_out)
    page0 = cpu.banks[0]
    page0[0x3F58:0x4000] = bytes(range(0xA8))       # something (UDGs) in page 0 at #FF58
    page7_ed = bytes((i * 7 + 3) & 0xFF for i in range(0x1400))
    cpu.banks[7][0x2C00:0x4000] = page7_ed          # "128 BASIC editor" in page 7 #EC00
    p0_c000 = page0[0]

    def pages():
        return {4: bytes(cpu.banks[4]), 5: bytes(mem[0x4000:0x8000]), 6: bytes(cpu.banks[6]),
                7: bytes(cpu.banks[7])}

    # run as RANDOMIZE USR 32768 from BASIC: return address on the stack, H'L' set
    cpu.t = 0
    cpu.sp = 0x7FF0
    cpu.push(0x2D2B)                 # a fake return address into the ROM
    cpu.alt[6], cpu.alt[7] = 0x10, 0x2E
    cpu.iy = 0x5C3A
    cpu.pc = sym["start"]
    ret_sp = cpu.sp + 2

    bad = []
    selfmod = set()
    for k in ("e1c", "e1h", "e1m", "e1n", "e2c", "e2h", "e2m", "e2n"):
        selfmod.add(sym["anim_frame." + k] + 1)
    ev0 = sym["ev_flag"]
    frame_t0 = [0]
    beam = {"on": False, "log": [], "snap": None, "margin": None, "late": 0, "frames": 0,
            "torn": 0, "worst_end": 0, "lines": set(), "wrong": 0}

    def screen_y(a):
        """address written (current paging) -> final line, or None if not screen pixels"""
        if 0x4000 <= a < 0x8000 and (a & 0x1FFF) < 0x1800:
            return 2 * off_line(a & 0x1FFF)
        if a >= 0xC000 and cpu.page == 7 and (a & 0x1FFF) < 0x1800:
            return 2 * off_line(a & 0x1FFF) + 1
        return None

    def hook(a, t):
        if beam["on"]:
            y = screen_y(a)
            if y is not None:
                beam["log"].append((t + WR_T - frame_t0[0], a, y, cpu.rd(a)))
        ok = (0x4000 <= a < 0x5B00 or 0x6000 <= a < 0x7B00 or 0x7E00 <= a < 0x8000 or
              sym["vars"] <= a < sym["code_end"] or a in selfmod or ev0 <= a < ev0 + 192 or
              0xA000 <= a < 0xB400 or 0xBE00 <= a <= 0xBF00 or a == 0xBFBF)
        if a >= 0xC000:
            o = a - 0xC000
            ok = (cpu.page == 7 or (cpu.page in (4, 6) and (o & 0x1FFF) < 0x1800) or
                  (cpu.page == 0 and o == 0))
        if not ok and len(bad) < 10:
            bad.append((a, cpu.pc, cpu.page))
    cpu.write_hook = hook

    def check_beam_frame():
        beam["frames"] += 1
        seen = dict(beam["snap"])
        for t, a, y, v in beam["log"]:
            beam["lines"].add(y)
            margin = read_t(y) - t
            if beam["margin"] is None or margin < beam["margin"][0]:
                beam["margin"] = (margin, y, beam["frames"])
            if margin > 0:
                seen[(a, cpu.page if a >= 0xC000 else 5)] = v
            else:
                beam["late"] += 1
            beam["worst_end"] = max(beam["worst_end"], t)
        final = {k: (cpu.banks[7][k[0] - 0xC000] if k[0] >= 0xC000 else mem[k[0]]) for k in seen}
        if seen != final:
            beam["torn"] += 1
        # the lines where the variables say (drawn = the "old" positions after anim_step)
        rw = lambda n: mem[sym[n]] | mem[sym[n] + 1] << 8
        h1, h2, vx = rw("an_h1o"), rw("an_h2o"), rw("an_vo")
        cur = bits(pages())
        full = (1 << 512) - 1
        for y in range(384):
            e = bg[y]
            if y == h1:
                e ^= full
            if y == h2:
                e ^= full
            if sym["AY0"] <= y <= sym["AY1"]:
                e ^= 1 << (511 - vx)
            if cur[y] != e:
                if beam["wrong"] == 0:
                    print("first wrong: frame %d line %d h1 %d h2 %d v %d diff %0128X" % (
                        beam["frames"], y, h1, h2, vx, cur[y] ^ e))
                beam["wrong"] += 1
                break

    bg = None
    halts = {sym["wait_key.w"] + 2: "wait", sym["anim"] + 2: "anim"}
    # (where, count of halts there since the last event, action, picture name)
    script = [("wait", 5, "enter", "1_grid"),
              ("wait", 5, "a", "2_text"),
              ("wait", 5, "p", "3_colour"),
              ("wait", 5, "w", "4_multicolour"),
              ("anim", 3, None, "5_anim_a"),
              ("anim", 37, None, "5_anim_b"),
              ("anim", 80, None, "5_anim_c"),
              ("anim", 80, "h", None),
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
            col, flags, row = mem[sym["pr_col"]], mem[sym["pr_flags"]], mem[sym["pr_row"]]
            if col >= (32 if flags & 1 else 64) or row > (46 if flags & 2 else 47):
                sys.exit("character outside the screen: row %d col %d flags %d" % (row, col, flags))
        if cpu.pc == sym["plot"]:
            x, y = cpu.b << 8 | cpu.c, cpu.d << 8 | cpu.e
            if x > 511 or y > 383:
                sys.exit("plot outside: %d, %d" % (x, y))
        cpu.step()
        steps += 1
        if steps > 400_000_000:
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
        if in_anim and bg is None:
            bg = bits(pages())          # static picture of screen 5 before the first lines
        beam["on"] = in_anim and cpu.im == 2
        frame += 1
        cpu.t = (cpu.t // FRAME_T + 1) * FRAME_T
        frame_t0[0] = cpu.t
        cpu.t += IM2_T
        if beam["on"]:
            beam["log"] = []
            pg = pages()
            beam["snap"] = {}
            for o in list(range(0x1800)) + list(range(0x2000, 0x3800)):
                beam["snap"][(0x4000 + o, 5)] = pg[5][o]
                beam["snap"][(0xC000 + o, 7)] = pg[7][o]
        if frame == press_end:
            st["key"] = None
        if ev < len(script) and where == script[ev][0] and st["key"] is None:
            count += 1
            if count >= script[ev][1]:
                _, _, key, name = script[ev]
                if name:
                    pg = pages()
                    rows = picture(pg, st["eff7"])
                    path = os.path.join(HERE, "preview_%s.png" % name)
                    write_png(rows, path)
                    pngs.append((path, st["eff7"], st["7ffd"]))
                    if name == "1_grid":
                        crop = [r[0:256] for r in rows[16:112]]
                        path = os.path.join(HERE, "preview_1_grid_zoom.png")
                        write_png(crop, path, 4)
                        pngs.append((path, st["eff7"], st["7ffd"]))
                        path = os.path.join(HERE, "preview_1_grid_at720x576.png")
                        write_png(picture576(pg, st["eff7"]), path)
                        pngs.append((path, st["eff7"], st["7ffd"]))
                if key:
                    st["key"] = key
                    press_end = frame + 5
                ev += 1
                count = 0
        if frame > 3000:
            sys.exit("no return to BASIC after 3000 frames (script event %d)" % ev)

    for p, e, m in pngs:
        print("%s  (#EFF7 = #%02X, #7FFD = #%02X)" % (os.path.basename(p), e, m))
    print("#EFF7 values written: %s; #7FFD values: %s" % (
        ", ".join("#%02X" % v for v in sorted(modes_seen)), ", ".join("#%02X" % v for v in sorted(pages_seen))))
    print("returned to BASIC at frame %d: #EFF7 = #%02X, #7FFD = #%02X, border %d, SP %s, H'L' %s, "
          "#5800 = #%02X" % (frame, st["eff7"], st["7ffd"], st["border"],
                             "ok" if cpu.sp == ret_sp else "BAD %04X" % cpu.sp,
                             "ok" if (cpu.alt[6], cpu.alt[7]) == (0x10, 0x2E) else "BAD", mem[0x5800]))
    print("page 0 at #FF58 untouched: %s, #C000 test byte back: %s" % (
        page0[0x3F58:0x4000] == bytes(range(0xA8)), page0[0] == p0_c000))
    print("page 7 #EC00-#FFFF (editor) restored: %s, #C000-#EBFF cleared: %s" % (
        bytes(cpu.banks[7][0x2C00:0x4000]) == page7_ed, not any(cpu.banks[7][0:0x2C00])))
    print("writes outside the intended areas: %s" % (
        "none" if not bad else ", ".join("%04X (pc %04X, page %d)" % b for b in bad)))
    print("screen 5 frame (IM2 handler %d T): worst %d T of %d to the next HALT" % (IM2_T, anim_worst, FRAME_T))
    m = beam["margin"]
    print("screen 5 card check (%d frames, final lines %d..%d written): worst margin of a pixel write "
          "ahead of the card's fetch %d T (line %d, frame %d), last write at %d T, late writes %d, "
          "frames seen torn %d, frames with lines not where expected %d" % (
              beam["frames"], min(beam["lines"]), max(beam["lines"]), m[0], m[1], m[2],
              beam["worst_end"], beam["late"], beam["torn"], beam["wrong"]))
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
