#!/usr/bin/env python3
"""Several bitstreams in one configuration flash (W25Q64 / EPCS64) of the DivGMX: the loader in bank 0
(rtl/boot/divgmx_loader.v, remote update factory image) and the slots 1..13 at slot * 512 KB, all compressed.

  python tools/mkmulti.py OUT.jic LOADER.sof 1=A.sof [2=B.sof ...]

Quartus 13.0 takes only one SOF page into an EPCS .jic, so every slot goes in as a hex block: the slot's .sof ->
.pof (compressed) -> .rpd (the flash bytes), trailing FF cut, each byte bit-reversed (quartus_cpf reverses hex data
on the way into the .pof; checked by a round trip .pof -> .rpd), at the slot address (relative hex + offset:
two absolute hex blocks make quartus_cpf report a false overlap with the SOF page). The result is checked the same
way: OUT as a .pof -> .rpd must hold the loader at 0 and every slot at its address. Work files next to OUT.
"""
import os
import subprocess
import sys

SLOT = 0x80000
SLOTS = 13
REV = bytes(int(f'{i:08b}'[::-1], 2) for i in range(256))

COF = '''<?xml version="1.0" encoding="US-ASCII" standalone="yes"?>
<cof>
	<eprom_name>EPCS64</eprom_name>
{loader}	<output_filename>{out}</output_filename>
	<n_pages>1</n_pages>
	<width>1</width>
	<mode>7</mode>
	<sof_data>
		<start_address>00000000</start_address>
		<user_name>Page_0</user_name>
		<page_flags>1</page_flags>
		<bit0>
			<sof_filename>{sof}<compress_bitstream>1</compress_bitstream></sof_filename>
		</bit0>
	</sof_data>
{hex}	<version>5</version>
	<create_cvp_file>0</create_cvp_file>
	<options>
		<map_file>1</map_file>
	</options>
</cof>
'''
HEX = '''	<hex_block>
		<hex_filename>{fn}</hex_filename>
		<hex_addressing>relative</hex_addressing>
		<hex_offset>{off}</hex_offset>
	</hex_block>
'''


def cpf(*args):
    r = subprocess.run(['quartus_cpf'] + list(args), capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit('quartus_cpf %s failed:\n%s' % (' '.join(args), r.stdout[-3000:]))


def ihex(data, base, fn):
    out, seg = [], None

    def rec(t, addr, d):
        b = [len(d), (addr >> 8) & 255, addr & 255, t] + list(d)
        out.append(':' + ''.join('%02X' % x for x in b) + '%02X' % (-sum(b) & 255))
    for o in range(0, len(data), 16):
        a = base + o
        if a >> 16 != seg:
            seg = a >> 16
            rec(4, 0, bytes([seg >> 8, seg & 255]))
        rec(0, a & 0xFFFF, data[o:o + 16])
    rec(1, 0, b'')
    with open(fn, 'w') as f:
        f.write('\n'.join(out) + '\n')


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    out, loader = sys.argv[1], sys.argv[2]
    work = os.path.dirname(os.path.abspath(out))
    os.makedirs(work, exist_ok=True)
    rel = lambda p: os.path.relpath(os.path.abspath(p), work).replace('\\', '/')
    hexes = []
    for arg in sys.argv[3:]:
        n, sof = arg.split('=', 1)
        n = int(n)
        if not 1 <= n <= SLOTS:
            sys.exit('slot %d: 1..%d' % (n, SLOTS))
        base = os.path.join(work, 'slot%d' % n)
        with open(base + '.cof', 'w') as f:
            f.write(COF.format(loader='', out='slot%d.pof' % n, sof=rel(sof), hex=''))
        cwd = os.getcwd()
        os.chdir(work)
        cpf('-c', 'slot%d.cof' % n)
        cpf('-c', 'slot%d.pof' % n, 'slot%d.rpd' % n)
        os.chdir(cwd)
        data = open(base + '.rpd', 'rb').read().rstrip(b'\xff')
        if len(data) > SLOT:
            sys.exit('slot %d: %d bytes, more than %d' % (n, len(data), SLOT))
        print('slot %2d at 0x%06X: %s, %d bytes compressed' % (n, n * SLOT, sof, len(data)))
        ihex(data.translate(REV), 0, base + '.hex')
        hexes.append(('slot%d.hex' % n, n * SLOT, data))
    name = os.path.basename(out)
    with open(os.path.join(work, 'multi.cof'), 'w') as f:
        f.write(COF.format(loader='\t<flash_loader_device>EP4CE10</flash_loader_device>\n', out=name,
                           sof=rel(loader), hex=''.join(HEX.format(fn=h, off=o) for h, o, _ in hexes)))
    with open(os.path.join(work, 'check.cof'), 'w') as f:
        f.write(COF.format(loader='', out='check.pof', sof=rel(loader),
                           hex=''.join(HEX.format(fn=h, off=o) for h, o, _ in hexes)))
    with open(os.path.join(work, 'loader.cof'), 'w') as f:
        f.write(COF.format(loader='', out='loader.pof', sof=rel(loader), hex=''))
    cwd = os.getcwd()
    os.chdir(work)
    cpf('-c', 'multi.cof')
    cpf('-c', 'check.cof')
    cpf('-c', 'check.pof', 'check.rpd')
    cpf('-c', 'loader.cof')
    cpf('-c', 'loader.pof', 'loader.rpd')
    img = open('check.rpd', 'rb').read()
    ld = open('loader.rpd', 'rb').read().rstrip(b'\xff')
    os.chdir(cwd)
    if len(ld) > SLOT or img[:len(ld)] != ld or img[len(ld):SLOT].strip(b'\xff'):
        sys.exit('check: the loader is not at 0 alone')
    for h, o, d in hexes:
        if img[o:o + len(d)] != d or img[o + len(d):o + SLOT].strip(b'\xff'):
            sys.exit('check: %s is not at 0x%06X' % (h, o))
    print('check: loader %d bytes at 0, slots in place' % len(ld))
    print(open(os.path.splitext(out)[0] + '.map').read().split('Notes')[0].strip())
    print('->', out)


if __name__ == '__main__':
    main()
