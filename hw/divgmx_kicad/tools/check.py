"""Check the generated KiCad project: ERC, netlist == netlist.py, FPGA pins == src/divgmx_zxvideo.qsf.

  python check.py      (needs kicad-cli; KICAD_CLI overrides the path)
"""
import os
import re
import subprocess
import sys
import tempfile

import netlist as N
from sexp import parse, find, findall

HERE = os.path.dirname(os.path.abspath(__file__))
PRJ = os.path.normpath(os.path.join(HERE, ".."))
QSF = os.path.normpath(os.path.join(PRJ, "..", "..", "src", "divgmx_zxvideo.qsf"))
CLI = os.environ.get("KICAD_CLI", "C:/Program Files/KiCad/10.0/bin/kicad-cli.exe")


def run(*args):
    p = subprocess.run([CLI] + list(args), capture_output=True, text=True, encoding="utf-8", errors="replace")
    return p.returncode, p.stdout + p.stderr


def main():
    tmp = tempfile.mkdtemp()
    ok = True
    rc, out = run("sch", "erc", "--severity-all", "-o", os.path.join(tmp, "erc.rpt"),
                  os.path.join(PRJ, "divgmx.kicad_sch"))
    rpt = open(os.path.join(tmp, "erc.rpt"), encoding="utf-8").read()
    m = re.search(r"ERC messages: (\d+)\s+Errors (\d+)\s+Warnings (\d+)", rpt)
    print("ERC: messages %s, errors %s, warnings %s" % m.groups())
    if m.group(1) != "0":
        print(rpt)
        ok = False

    net = os.path.join(tmp, "divgmx.net")
    rc, out = run("sch", "export", "netlist", "--format", "kicadsexpr", "-o", net,
                  os.path.join(PRJ, "divgmx.kicad_sch"))
    root = parse(open(net, encoding="utf-8").read())
    got = {}
    for n in findall(find(root, "nets"), "net"):
        name = find(n, "name")[1]
        nodes = frozenset("%s.%s" % (find(x, "ref")[1], find(x, "pin")[1]) for x in findall(n, "node"))
        got[nodes] = name
    want = {}
    for p in N.PARTS:
        ref = p["ref"].split(":")[0]
        for pin, nn in p["pins"].items():
            if nn:
                want.setdefault(nn, set()).add("%s.%s" % (ref, pin))
    bad = 0
    for nn, nodes in sorted(want.items()):
        if frozenset(nodes) not in got:
            bad += 1
            print("net %s: not found as one KiCad net (%d pins)" % (nn, len(nodes)))
    used = {frozenset(v) for v in want.values()}
    for nodes, name in got.items():
        if nodes not in used and not name.startswith("unconnected-"):
            bad += 1
            print("extra KiCad net %s: %s" % (name, sorted(nodes)))
    comps = {find(c, "ref")[1] for c in findall(find(root, "components"), "comp")}
    refs = {p["ref"].split(":")[0] for p in N.PARTS}
    if comps != refs:
        bad += 1
        print("components differ:", sorted(comps ^ refs))
    print("netlist: %d nets, %d parts, %d mismatches" % (len(want), len(refs), bad))
    ok &= bad == 0

    u1 = next(p for p in N.PARTS if p["ref"] == "U1")["pins"]
    qbad = 0
    for line in open(QSF, encoding="utf-8", errors="replace"):
        m = re.match(r"\s*set_location_assignment\s+PIN_(\d+)\s+-to\s+(\S+)", line)
        if not m:
            continue
        pin, sig = m.groups()
        sig = re.sub(r"\[(\d+)\]", r"\1", sig)
        if u1.get(pin) != sig:
            qbad += 1
            print("qsf PIN_%s %s, schematic %s" % (pin, sig, u1.get(pin)))
    print("qsf: %d mismatches" % qbad)
    ok &= qbad == 0
    print("OK" if ok else "FAILED")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
