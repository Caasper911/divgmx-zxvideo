#!/usr/bin/env python3
"""Preview of mc8demo without hardware.

Runs the real code (mc8demo.bin at #8000, labels from mc8demo.sym) in a small
Z80 interpreter (only the instructions the demo uses), with a 48K ROM loaded
for the font at #3D00. HALT = one frame; the interrupt there must go through
the demo's IM2 table to a bare RET (an IM1 interrupt = the ROM handler with its
KEY-SCAN of all rows is an error). Keys are pressed by a script; before every key press the
screen is rendered to preview_<n>.png with the multicolour 8x1 rule
(pixel bit 1 = INK, 0 = PAPER of the attribute at pixel address + #2000) when
#EFF7 bit 5 is set, else with the standard 8x8 attributes.

Also checks the timing of the per-frame attribute rewrite of page 4 against
the beam (Pentagon: screen line 0 starts 17988 T after INT, 224 T a line) and
the clean return to BASIC (#EFF7 = 0, SP and H'L' restored, IM1 and I = #3F
again), that every IN from port #FE reads one allowed half row (#FD #FB #DF
#BF: never the rows of the card's OSD keys CS SS M 5..8), and that no
instruction runs with interrupts on in IM1 or in the ROM while the demo runs.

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
IM2_T = 4 + 19 + 10     # HALT NOP end + IM2 acknowledge + the handler (RET)
ALLOWED_ROWS = {0xFD, 0xFB, 0xDF, 0xBF}
KEYS = {"enter": (0xBF, 0), "q": (0xFB, 0), "a": (0xFD, 0), "p": (0xDF, 0), "w": (0xFB, 1)}
SCREEN_T0 = 17988       # Pentagon: T from INT to the first pixel of line 0
LINE_T = 224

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
        self.iff = 1
        self.im = 1
        self.i = 0x3F
        self.ei_delay = False       # no interrupt right after EI

    # memory
    def rd(self, a):
        return self.m[a & 0xFFFF]

    def wr(self, a, v):
        a &= 0xFFFF
        if a < 0x4000:
            raise RuntimeError("write to ROM at %04X (pc %04X)" % (a, self.pc))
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

    # register pairs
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
def zx_rgb(i, bright):
    v = 0xFF if bright else 0xC0
    return ((v if i & 2 else 0), (v if i & 4 else 0), (v if i & 1 else 0))


def render(scr, mc, border, path, scale=2, bw=32):
    """scr = 64K memory image; mc = multicolour mode on"""
    w, h = 256 + 2 * bw, 192 + 2 * bw
    bc = zx_rgb(border, False)
    rows = []
    for yy in range(h):
        row = []
        y = yy - bw
        for xx in range(w):
            x = xx - bw
            if 0 <= x < 256 and 0 <= y < 192:
                pa = 0x4000 | (y & 0xC0) << 5 | (y & 7) << 8 | (y & 0x38) << 2 | x >> 3
                attr = scr[pa + 0x2000] if mc else scr[0x5800 + (y >> 3) * 32 + (x >> 3)]
                bit = scr[pa] >> (7 - (x & 7)) & 1
                col = attr & 7 if bit else attr >> 3 & 7
                row.append(zx_rgb(col, attr & 0x40))
            else:
                row.append(bc)
        line = b"".join(bytes(c) * scale for c in row)
        rows.extend([line] * scale)
    raw = b"".join(b"\0" + r for r in rows)

    def chunk(tag, data):
        c = tag + data
        return struct.pack(">I", len(data)) + c + struct.pack(">I", zlib.crc32(c) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w * scale, h * scale, 8, 2, 0, 0, 0)) + \
        chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def main():
    rom = sys.argv[1] if len(sys.argv) > 1 else next((r for r in ROMS if os.path.exists(r)), None)
    if not rom:
        sys.exit("48K ROM not found (font at #3D00): give its path")
    sym = {}
    for ln in open(os.path.join(HERE, "mc8demo.sym")):
        name, _, val = ln.partition(": EQU ")
        sym[name.strip()] = int(val, 16)
    mem = bytearray(65536)
    mem[0:0x4000] = open(rom, "rb").read()[:0x4000]
    code = open(os.path.join(HERE, "mc8demo.bin"), "rb").read()
    mem[0x8000:0x8000 + len(code)] = code

    st = {"eff7": 0, "border": 7, "key": None}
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

    def port_out(port, v):
        if port == 0xEFF7:
            st["eff7"] = v
        elif not port & 1:
            st["border"] = v & 7

    cpu = Z80(mem, port_in, port_out)
    # as RANDOMIZE USR 32768 from BASIC: return address on the stack, H'L' set
    cpu.sp = 0x7FF0
    cpu.push(0x2D2B)                 # a fake return address into the ROM
    cpu.alt[6], cpu.alt[7] = 0x10, 0x2E
    cpu.iy = 0x5C3A
    cpu.pc = sym["start"]
    ret_sp = cpu.sp + 2

    # timing check of the attribute writes vs the beam (page 4 frames)
    late = {"worst": None, "frames": 0}
    frame_t0 = [0]

    def hook(a, t):
        if 0x6000 <= a < 0x7800 and sym["fill_bars"] <= cpu.pc < sym["print_list"]:
            o = a - 0x6000
            y = (o >> 5 & 0xC0) | (o >> 8 & 7) | (o >> 2 & 0x38)
            margin = SCREEN_T0 + y * LINE_T - (t - frame_t0[0])
            if late["worst"] is None or margin < late["worst"][0]:
                late["worst"] = (margin, y)
    cpu.write_hook = hook

    # script: frame -> (action, name). Snapshot first, then press.
    script = {10: ("enter", "1_dashes"), 30: ("a", "2_bars"), 50: ("p", "3_text"),
              70: (None, "4_anim_a"), 76: (None, "4_anim_b"), 82: ("w", "4_anim_c"),
              100: ("q", "5_page1_again")}
    frame = 0
    press_end = -1
    pngs = []
    steps = 0
    im1_risk = 0                     # instructions with an interrupt possible in IM1
    rom_pc = set()                   # ROM addresses run by the demo
    while True:
        if cpu.pc == 0x2D2B and cpu.sp == ret_sp:
            break
        if steps and cpu.iff and not cpu.ei_delay and cpu.im != 2:   # (before the first DI: BASIC)
            im1_risk += 1
        if cpu.pc < 0x4000:
            rom_pc.add(cpu.pc)
        cpu.step()
        steps += 1
        if steps > 50_000_000:
            sys.exit("runaway")
        if cpu.halted:
            cpu.halted = False
            if not cpu.iff:
                sys.exit("HALT with interrupts off at %04X: hangs" % (cpu.pc - 1))
            if cpu.im != 2:
                sys.exit("interrupt in IM%d at %04X: the ROM IM1 handler (KEY-SCAN) would run" % (
                    cpu.im, cpu.pc - 1))
            vec = cpu.rw(cpu.i << 8 | 0xFF)
            if vec < 0x4000 or cpu.rd(vec) != 0xC9:
                sys.exit("IM2 vector %04X is not a RET" % vec)
            cpu.iff = 0                      # the handler is a bare RET
            frame += 1
            cpu.t = (cpu.t // FRAME_T + 1) * FRAME_T
            frame_t0[0] = cpu.t
            cpu.t += IM2_T
            st["anim"] = sym["anim"] <= cpu.pc < sym["exit"]
            if st["anim"]:
                late["frames"] += 1
            if frame == press_end:
                st["key"] = None
            if frame in script:
                key, name = script[frame]
                path = os.path.join(HERE, "preview_%s.png" % name)
                render(mem, st["eff7"] & 0x20, st["border"], path)
                pngs.append((path, st["eff7"]))
                if key:
                    st["key"] = key
                    press_end = frame + 5
        if frame > 200:
            sys.exit("no return to BASIC after 200 frames")

    for p, e in pngs:
        print("%s  (#EFF7 = #%02X)" % (p, e))
    print("returned to BASIC at frame %d: #EFF7 = #%02X, border %d, SP %s, H'L' %s, #5800 = #%02X" % (
        frame, st["eff7"], st["border"], "ok" if cpu.sp == ret_sp else "BAD %04X" % cpu.sp,
        "ok" if (cpu.alt[6], cpu.alt[7]) == (0x10, 0x2E) else "BAD", mem[0x5800]))
    print("IM / I at the return: IM%d, I = #%02X%s" % (cpu.im, cpu.i,
          "" if (cpu.im, cpu.i) == (1, 0x3F) else "  BAD"))
    print("keyboard rows read (IN from #FE, high byte: count): %s -> %s" % (
        ", ".join("#%02X: %d" % kv for kv in sorted(rows_read.items())),
        "ok (only #FD #FB #DF #BF)" if set(rows_read) <= ALLOWED_ROWS else "BAD"))
    print("instructions with an interrupt possible in IM1: %d%s; ROM code run: %s" % (
        im1_risk, "" if im1_risk == 0 else "  BAD",
        "none" if not rom_pc else "BAD " + " ".join("%04X" % a for a in sorted(rom_pc)[:10])))
    m, y = late["worst"]
    print("page 4 attribute rewrite (%d frames, IM2 handler %d T): worst margin "
          "to the beam %d T (line %d)%s" % (late["frames"], IM2_T, m, y, "" if m > 0 else "  LATE!"))
    print("code %d bytes" % len(code))


if __name__ == "__main__":
    main()
