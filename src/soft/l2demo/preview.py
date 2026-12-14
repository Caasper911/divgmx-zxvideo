#!/usr/bin/env python3
"""Preview of l2demo (Next Layer 2 on the DivGMX ZX video card) without hardware.

Runs the real code (l2demo.bin at #8000, labels from l2demo.sym) in a small Z80 interpreter
(only the instructions the demo uses; Z80 core from d512x384, plus OUT (C),r and the Layer 2
write mapping) with a 48K ROM for the font at #3D00. HALT = one frame; the interrupt there must
go through the demo's IM2 table to a bare RET (an IM1 interrupt = the ROM handler with its
KEY-SCAN of all rows is an error). Keys are pressed by a script when the demo waits on a screen;
then the card's picture is rendered to preview_<name>.png: 256x192 paper + 32 points of border
around, each point 2x2 (640x512).

The Layer 2 model follows src/rtl/video/layer2.v, independent of the demo's routines:
  #123B D4 = 0: D0 mapping, D1 visible, D3 shadow, D7..D6 third (3 = error here); D4 = 1: bank offset
  NextReg #12 #13 #14 #16 #17 #18 #1C #40 #41 #43 #44 #69 #70 as the card (palette writes only with
  #43 D6..D4 = 001 / 101, 9th bit of #41 = B1 | B0); mapped write: bank (#13 if D3 else #12) +
  offset + third, byte (a & #3FFF); picture line y: source line (y + #17) mod 192 of bank #12 +
  line / 64, source point s -> output x = s - #16, colour = palette[sel][(byte + #70 * 16) & 255],
  transparent (ULA) if its RRRGGGBB = #14 or outside the clip window.

Also checks: writes into #0000-#3FFF only with the mapping on, never third 3, banks <= 111;
writes outside the intended areas (system variables, code); only the ports #FE (OUT), #123B,
#243B, #253B used; every NextReg number known; in the animated screens (3, 4, 5) every write that
changes the picture (NextRegs except #13 / #1C / #40, #123B D1) before host line 80 (T 17920, the
card fetches layer line 0 there) and no pixel write into the banks shown; the frame work time
(T from INT to the next HALT); screen 3: the palette = the demo's tables rotated by its phase,
#70 as the demo says; screen 4: #16 / #17 as the demo says; screen 5: every frame both buffers
= background + balls exactly where the demo's lists say; every shown pixel was written; the clean
return to BASIC (Layer 2 hidden, mapping off, SP, H'L', IM1 and I = #3F).
Keyboard: every IN from port #FE must read one allowed half row (high byte #FD #FB #DF #BF,
never the rows of the card's OSD keys CS SS M 5..8), no instruction may run with interrupts on
in IM1 or in the ROM.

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
LINE_T = 224
PAPER_V = 80                    # the card fetches layer line y at host line PAPER_V + y, T 0
ALLOWED_ROWS = {0xFD, 0xFB, 0xDF, 0xBF}
KEYS = {"enter": (0xBF, 0), "q": (0xFB, 0), "a": (0xFD, 0), "p": (0xDF, 0), "w": (0xFB, 1),
        "h": (0xBF, 4)}
IM2_T = 4 + 19 + 10     # HALT NOP end + IM2 acknowledge + the handler (RET)
OUT_T = 12              # a port write counted at the start of its instruction + this
NREGS = {0x12, 0x13, 0x14, 0x16, 0x17, 0x18, 0x1C, 0x40, 0x41, 0x43, 0x44, 0x69, 0x70}
NO_PICTURE = {0x13, 0x1C, 0x40}     # NextRegs that do not change the picture by themselves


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
        self.rom_write = None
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
            self.rom_write(a, v & 0xFF, self.t)    # Layer 2 write mapping (or an error)
            return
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
        if op & 0xC7 == 0x41:                      # out (c),r
            r = (op >> 3) & 7
            self.port_out(self.getrp(0), 0 if r == 6 else self.getr(r)); return 12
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
# Layer 2 (as layer2.v)
class Layer2:
    def __init__(self):
        self.mem = {}
        self.wrote = {}
        self.reset()
        self.pal = [((i & 0xFF) << 1) | ((i >> 1) & 1 | i & 1) for i in range(512)]

    def reset(self):
        self.wmap = self.vis = self.shadow = 0
        self.seg = self.boff = self.nsel = 0
        self.nr12, self.nr13, self.nr14, self.nr16, self.nr17 = 8, 11, 0xE3, 0, 0
        self.nr43 = self.pidx = self.hold44 = self.ph44 = self.poff = 0
        self.clip = [0, 255, 0, 191]
        self.ci = 0

    def bank(self, b):
        if b > 111:
            raise RuntimeError("bank %d > 111" % b)
        if b not in self.mem:
            self.mem[b] = bytearray(0x4000)
            self.wrote[b] = bytearray(0x4000)
        return self.mem[b]

    def out(self, port, v):
        """returns True if the write may change the picture"""
        if port == 0x123B:
            if v & 0x10:
                self.boff = v & 7
                return False
            old = self.vis
            self.wmap, self.vis, self.shadow, self.seg = v & 1, v >> 1 & 1, v >> 3 & 1, v >> 6
            if self.wmap and self.seg == 3:
                raise RuntimeError("#123B = #%02X: third 3 maps #4000-#BFFF too" % v)
            return old != self.vis
        if port == 0x243B:
            self.nsel = v
            return False
        n = self.nsel
        if n not in NREGS:
            raise RuntimeError("NextReg #%02X written" % n)
        ok = (self.nr43 >> 4 & 7) in (1, 5)
        sel = self.nr43 >> 6 & 1
        if n == 0x12:
            self.nr12 = v & 0x7F
        elif n == 0x13:
            self.nr13 = v & 0x7F
        elif n == 0x14:
            self.nr14 = v
        elif n == 0x16:
            self.nr16 = v
        elif n == 0x17:
            self.nr17 = v
        elif n == 0x18:
            self.clip[self.ci] = v
            self.ci = (self.ci + 1) & 3
        elif n == 0x1C:
            if v & 1:
                self.ci = 0
        elif n == 0x40:
            self.pidx, self.ph44 = v, 0
        elif n == 0x41:
            if ok:
                self.pal[sel << 8 | self.pidx] = v << 1 | ((v >> 1 | v) & 1)
            if not self.nr43 & 0x80:
                self.pidx = (self.pidx + 1) & 0xFF
            self.ph44 = 0
        elif n == 0x43:
            self.nr43, self.ph44 = v, 0
        elif n == 0x44:
            if not self.ph44:
                self.hold44, self.ph44 = v, 1
                return False
            if ok:
                self.pal[sel << 8 | self.pidx] = self.hold44 << 1 | (v & 1)
            if not self.nr43 & 0x80:
                self.pidx = (self.pidx + 1) & 0xFF
            self.ph44 = 0
        elif n == 0x69:
            self.vis = v >> 7
        elif n == 0x70:
            self.poff = v & 15
        return n not in NO_PICTURE

    def write(self, a, v):
        """host write into #0000-#3FFF: the mapped bank, or None without the mapping"""
        if not self.wmap:
            return None
        b = (self.nr13 if self.shadow else self.nr12) + self.boff + self.seg
        self.bank(b)[a & 0x3FFF] = v
        self.wrote[b][a & 0x3FFF] = 1
        return b

    def line(self, y):
        """output line y: list of 256 (rgb or None = transparent), count of unwritten points"""
        yt = y + self.nr17
        ys = yt - 384 if yt >= 384 else yt - 192 if yt >= 192 else yt
        b = self.nr12 + (ys >> 6)
        src = self.bank(b)
        wr = self.wrote[b]
        o = (ys & 63) * 256
        out = [None] * 256
        unwritten = 0
        x1, x2, y1, y2 = self.clip
        yin = y1 <= y <= y2
        sel = self.nr43 >> 2 & 1
        for s in range(256):
            c = self.pal[sel << 8 | (src[o + s] + (self.poff << 4)) & 0xFF]
            dx = (s - self.nr16) & 0xFF
            if c >> 1 == self.nr14 or not (x1 <= dx <= x2) or not yin:
                continue
            if not wr[o + s]:
                unwritten += 1
            out[dx] = rgb9(c)
        return out, unwritten


def rgb9(c):
    def ch(v):
        return ((v << 1) | (v >> 2)) * 17
    return (ch(c >> 6), ch(c >> 3 & 7), ch(c & 7))


def zx_rgb(i, bright):
    v = 0xFF if bright else 0xC0
    return ((v if i & 2 else 0), (v if i & 4 else 0), (v if i & 1 else 0))


def picture(mem, l2, border):
    """the card's picture: 32 points of border around the 256x192 paper, Layer 2 over the ULA"""
    bc = zx_rgb(border, False)
    rows = [[bc] * 320 for _ in range(32)]
    unwritten = 0
    for y in range(192):
        ao = 0x5800 + (y >> 3) * 32
        po = 0x4000 | (y & 0xC0) << 5 | (y & 7) << 8 | (y & 0x38) << 2
        ula = []
        for c in range(32):
            p, a = mem[po + c], mem[ao + c]
            for b in range(8):
                col = a & 7 if p >> (7 - b) & 1 else a >> 3 & 7
                ula.append(zx_rgb(col, a & 0x40))
        if l2.vis:
            lay, u = l2.line(y)
            unwritten += u
            ula = [lc if lc is not None else uc for lc, uc in zip(lay, ula)]
        rows.append([bc] * 32 + ula + [bc] * 32)
    rows += [[bc] * 320 for _ in range(32)]
    return rows, unwritten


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
    for ln in open(os.path.join(HERE, "l2demo.sym")):
        name, _, val = ln.partition(": EQU ")
        sym[name.strip()] = int(val, 16)
    mem = bytearray(65536)
    mem[0:0x4000] = open(rom, "rb").read()[:0x4000]
    code = open(os.path.join(HERE, "l2demo.bin"), "rb").read()
    mem[0x8000:0x8000 + len(code)] = code

    st = {"border": 7, "key": None}
    l2 = Layer2()
    rows_read = {}
    ports = set()
    regs_used = set()

    def port_in(port):
        if port & 1:
            return 0xFF
        hi = port >> 8
        if port & 0xFF == 0xFE:
            rows_read[hi] = rows_read.get(hi, 0) + 1
        v = 0xFF
        if st["key"]:
            row, bit = KEYS[st["key"]]
            if not hi & ~row & 0xFF:
                v &= ~(1 << bit) & 0xFF
        return v

    cpu = None
    fr = {"anim": None, "t0": 0, "late_regs": 0, "worst_reg": {}, "shown_writes": 0,
          "f_late": 0, "f_worst": 0, "f_shown": 0}     # f_*: this frame, counted if it ends in the loop

    def port_out(port, v):
        if port in (0x123B, 0x243B, 0x253B):
            ports.add(port)
            if port == 0x253B:
                regs_used.add(l2.nsel)
            try:
                pic = l2.out(port, v)
            except RuntimeError as e:
                sys.exit("%s (pc %04X)" % (e, cpu.pc))
            if pic and fr["anim"]:
                t = cpu.t + OUT_T - fr["t0"]
                fr["f_worst"] = max(fr["f_worst"], t)
                if t >= PAPER_V * LINE_T:
                    fr["f_late"] += 1
        elif port & 0xFF == 0xFE:
            ports.add(0xFE)
            st["border"] = v & 7
        else:
            sys.exit("OUT (#%04X),#%02X (pc %04X)" % (port, v, cpu.pc))

    cpu = Z80(mem, port_in, port_out)
    unmapped = []

    def rom_write(a, v, t):
        b = l2.write(a, v)
        if b is None:
            if len(unmapped) < 5:
                unmapped.append((a, cpu.pc))
            return
        if fr["anim"] and l2.nr12 <= b < l2.nr12 + 3:
            fr["f_shown"] += 1
    cpu.rom_write = rom_write

    cpu.t = 0
    cpu.sp = 0x7FF0
    cpu.push(0x2D2B)                 # a fake return address into the ROM
    cpu.alt[6], cpu.alt[7] = 0x10, 0x2E
    cpu.iy = 0x5C3A
    cpu.pc = sym["start"]
    ret_sp = cpu.sp + 2

    bad = []

    def hook(a, t):
        ok = (0x4000 <= a < 0x5B00 or 0x7E00 <= a < 0x8000 or
              sym["vars"] <= a < sym["code_end"] or sym["BUF"] <= a < sym["BUF_END"] or
              0xBE00 <= a <= 0xBF00 or a == 0xBFBF)
        if not ok and len(bad) < 10:
            bad.append((a, cpu.pc))
    cpu.write_hook = hook

    def rb(n, k=0):
        return mem[sym[n] + k]

    # per-screen checks at the end of every animated frame
    chk = {"s3_frames": 0, "s3_bad": 0, "s3_toggles": set(), "s4_frames": 0, "s4_bad": 0,
           "s5_frames": 0, "s5_bad": 0, "s5_banks": set()}
    pal9 = [rb("pal9", 2 * i) << 1 | rb("pal9", 2 * i + 1) for i in range(112)]
    pal8 = [rb("pal8", i) << 1 | ((rb("pal8", i) >> 1 | rb("pal8", i)) & 1) for i in range(112)]

    def check_s3():
        chk["s3_frames"] += 1
        p = (rb("ph") - 1) % 112        # phase written this frame (ph is the next one)
        ok = all(l2.pal[i] == pal9[(i + p) % 112] for i in range(112)) and \
            all(l2.pal[128 + i] == pal8[(i + p) % 112] for i in range(112)) and \
            l2.poff == rb("p3_off") and l2.vis
        chk["s3_toggles"].add(l2.poff)
        if not ok:
            chk["s3_bad"] += 1

    def check_s4():
        chk["s4_frames"] += 1
        if l2.nr16 != (rb("sc_x") - 1) & 0xFF or l2.nr17 != (rb("sc_y") - 1) % 192 or not l2.vis:
            chk["s4_bad"] += 1

    def buffer_expected(lst):
        bgt = [rb("bgt", y) for y in range(192)]
        img = [bytearray([bgt[y]] * 256) for y in range(192)]
        if mem[sym[lst]]:
            for n in range(sym["BALLS"]):
                x, y = mem[sym[lst] + 1 + 2 * n], mem[sym[lst] + 2 + 2 * n]
                for j in range(16):
                    for i in range(16):
                        v = mem[sym["SPR"] + n * 256 + j * 16 + i]
                        if v:
                            img[y + j][x + i] = v
        return img

    def check_s5():
        chk["s5_frames"] += 1
        good = True
        for base, lst in ((8, "old0"), (11, "old1")):
            exp = buffer_expected(lst)
            for y in range(192):
                b = l2.bank(base + (y >> 6))
                o = (y & 63) * 256
                if bytes(b[o:o + 256]) != bytes(exp[y]):
                    good = False
                    break
        shown = 8 if rb("b5_buf") == 0 else 11
        chk["s5_banks"].add(l2.nr12)
        if l2.nr12 != shown or l2.nr13 != 19 - shown or not l2.vis:
            good = False
        if not good:
            chk["s5_bad"] += 1

    checks = {"s3": check_s3, "s4": check_s4, "s5": check_s5}
    halts = {sym["wait_key.w"] + 2: "wait", sym["s3_loop"] + 2: "s3", sym["s4_loop"] + 2: "s4",
             sym["s5_loop"] + 2: "s5"}
    script = [("wait", 5, "enter", "1_palette_clip"),
              ("wait", 5, "a", "2_transparency"),
              ("s3", 3, None, "3_cycle_a"),
              ("s3", 40, None, "3_cycle_b"),
              ("s3", 60, None, "3_cycle_c_offset8"),
              ("s3", 120, "p", None),
              ("s4", 3, None, "4_scroll_a"),
              ("s4", 60, None, "4_scroll_b"),
              ("s4", 140, None, "4_scroll_c"),
              ("s4", 10, "w", None),
              ("s5", 3, None, "5_dbuf_a"),
              ("s5", 31, None, "5_dbuf_b"),
              ("s5", 60, None, "5_dbuf_c"),
              ("s5", 100, "h", None),
              ("wait", 5, "q", "6_screen1_again")]
    ev = count = frame = 0
    press_end = -1
    pngs = []
    steps = 0
    work = {}                        # animated screen -> worst T from INT to the next HALT
    overruns = 0
    im1_risk = 0
    rom_pc = set()
    run_steps = 0
    unwritten_total = 0
    scr_entry = {sym["scr%d" % i]: i for i in range(1, 6)}
    setup = None
    setup_t = {}                     # screen -> T from its start to its first HALT (drawing)
    while True:
        if cpu.pc == 0x2D2B and cpu.sp == ret_sp:
            break
        if run_steps and cpu.iff and not cpu.ei_delay and cpu.im != 2:
            im1_risk += 1
        if cpu.pc < 0x4000:
            rom_pc.add(cpu.pc)
        run_steps += 1
        if cpu.pc in scr_entry:
            setup = (scr_entry[cpu.pc], cpu.t)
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
        cpu.iff = 0
        if setup:
            setup_t[setup[0]] = max(setup_t.get(setup[0], 0), cpu.t - setup[1])
            setup = None
        where = halts.get(cpu.pc, "other")
        if fr["anim"] and where == fr["anim"]:      # a whole frame of the animation loop
            el = cpu.t - fr["t0"]
            work[where] = max(work.get(where, 0), el)
            if el > FRAME_T:
                overruns += 1
            w = fr["worst_reg"]
            w[where] = max(w.get(where, 0), fr["f_worst"])
            fr["late_regs"] += fr["f_late"]
            fr["shown_writes"] += fr["f_shown"]
            checks[where]()
        fr["f_late"] = fr["f_worst"] = fr["f_shown"] = 0
        fr["anim"] = where if where in checks else None
        frame += 1
        cpu.t = (cpu.t // FRAME_T + 1) * FRAME_T
        fr["t0"] = cpu.t
        cpu.t += IM2_T
        if frame == press_end:
            st["key"] = None
        if ev < len(script) and where == script[ev][0] and st["key"] is None:
            count += 1
            if count >= script[ev][1]:
                _, _, key, name = script[ev]
                if name:
                    rows, unw = picture(mem, l2, st["border"])
                    unwritten_total += unw
                    path = os.path.join(HERE, "preview_%s.png" % name)
                    write_png(rows, path)
                    pngs.append((os.path.basename(path), l2.vis, l2.nr12, l2.nr16, l2.nr17,
                                 list(l2.clip), l2.poff, unw))
                if key:
                    st["key"] = key
                    press_end = frame + 5
                ev += 1
                count = 0
        if frame > 4000:
            sys.exit("no return to BASIC after 4000 frames (script event %d)" % ev)

    for p in pngs:
        print("%s  (visible %d, #12 = %d, scroll %d/%d, clip %s, #70 = %d, unwritten shown points %d)" % p)
    print("returned to BASIC at frame %d: Layer 2 visible %d, mapping %d, border %d, SP %s, H'L' %s, "
          "#5800 = #%02X" % (frame, l2.vis, l2.wmap, st["border"],
                             "ok" if cpu.sp == ret_sp else "BAD %04X" % cpu.sp,
                             "ok" if (cpu.alt[6], cpu.alt[7]) == (0x10, 0x2E) else "BAD", mem[0x5800]))
    print("ports written: %s; NextRegs written: %s" % (
        " ".join("#%04X" % p for p in sorted(ports)), " ".join("#%02X" % r for r in sorted(regs_used))))
    print("writes into #0000-#3FFF without the mapping: %s; banks written: %s" % (
        "none" if not unmapped else ", ".join("%04X (pc %04X)" % u for u in unmapped),
        " ".join(str(b) for b in sorted(l2.mem))))
    print("writes outside the intended areas: %s" % (
        "none" if not bad else ", ".join("%04X (pc %04X)" % b for b in bad)))
    print("animated frames: work from INT to the next HALT (IM2 %d T included), worst: %s of %d T; "
          "frames over a frame: %d" % (IM2_T, ", ".join("%s %d T" % kv for kv in sorted(work.items())),
                                       FRAME_T, overruns))
    print("picture writes (NextRegs / #123B D1) in animated frames: latest %s, limit %d T (host line %d); "
          "late: %d; pixel writes into the shown banks: %d" % (
              ", ".join("%s %d T" % kv for kv in sorted(fr["worst_reg"].items())), PAPER_V * LINE_T,
              PAPER_V, fr["late_regs"], fr["shown_writes"]))
    print("screen set-up (Layer 2 hidden, drawing) T: %s" % ", ".join(
        "%d: %d (%.1f frames)" % (k, v, v / FRAME_T) for k, v in sorted(setup_t.items())))
    print("screen 3: %d frames, palette / #70 wrong in %d, #70 values seen %s" % (
        chk["s3_frames"], chk["s3_bad"], sorted(chk["s3_toggles"])))
    print("screen 4: %d frames, scroll registers wrong in %d" % (chk["s4_frames"], chk["s4_bad"]))
    print("screen 5: %d frames, buffers / #12 / #13 wrong in %d, banks shown %s" % (
        chk["s5_frames"], chk["s5_bad"], sorted(chk["s5_banks"])))
    print("unwritten Layer 2 points shown in the previews: %d" % unwritten_total)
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
