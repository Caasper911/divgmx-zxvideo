# DivGMX ZX video

A ZX Spectrum video card on the DivGMX board (Cyclone IV EP4CE10E22C8, Quartus II 13.0sp1): it listens to
the ZX bus (memory writes into video pages, port writes #FE #7FFD #FF #EFF7, keyboard reads of #FE) and shows the
host's screen over HDMI 720x576, frame-locked to the host INT (Pentagon frame = 640 HDMI lines of 32 us).

- Docs in Russian (README.md, docs/PLAN.md = decisions, numbers, phases with checkboxes, docs/ARCHITECTURE.md);
  code, comments and commit messages in English. Keep the docs in step with every change. README.md is the
  user-facing description (features, OSD keys and items, flashing): update it with every new function (user
  2026-12-13), not only a status line.
- Layout as karabas-go projects: `src/` = Quartus project (divgmx_zxvideo.qpf/.qsf/.sdc/.cof, Makefile),
  `src/rtl/` (Verilog), `src/sim/` (iverilog tests, `run_sim.sh`), `src/tools/`. `hw/divgmx_kicad/` = the board schematic in KiCad 10,
  generated from `tools/netlist.py` (hand transcription of the PDF) by `tools/gen_kicad.py`; `tools/check.py` = ERC +
  netlist vs the table + FPGA pins vs the .qsf. Edit netlist.py and regenerate, not the .kicad_sch.
- The card must never drive the bus unless a phase says so: BUF_DIR = 00, BUS_NROMOE = 0, BUS_NIORQGE = 0
  (1 there blocks the host ROM / ports), BUS_NINT / NWAIT / NBUSRQ = 1. The one exception (Ф4в, user 2026-12-12):
  an IN of the ULA+ data port #FF3B with ULA+ on in the OSD gets the byte (BUS_D, BUF_DIR(1) = 1,
  BUS_NIORQGE = 1, as divgmx_basic); MegaBuzz and its cards do not answer #FF3B (checked). Second exception (Ф4л,
  user 2026-12-14): BUS_NROMOE = 1 while /MREQ and /WR are low at #0000-#3FFF with the Layer 2 write mapping on
  (#123B D0) and Layer 2 on in the OSD: the user's Pentagon ROM drives the bus in writes too; Layer 2 must also work
  with /BUSRQ copiers (doomzx: /WR low 1 T at 3.5 MHz). The NMI button on the board pulls the
  host NMI: not usable as a card key.
- Host time comes from BUS_CLK (PIN_49) counted in clk_sys (108 MHz), frame position reset by /INT; the renderer
  works per host T state like the ULA (border effects, multicolour), the HDMI output lags one host line.
- Kit for the other PC (the user flashes there with the Quartus Programmer from the command line; openocd + SVF
  was too slow, not used): `make kit` -> build/divgmx_zxvideo/ + .zip (.sof, .jic, flash.bat [load] calling
  quartus_pgm -c USB-Blaster -m JTAG "p;.sof" / "pvi;.jic", README.txt, CHECK.txt = what to check on the board).
  Make a fresh kit after every bitstream change. msys make passes no Windows env: the Makefile exports
  LOCALAPPDATA / USERPROFILE / TMP (else python installs a runtime into the cwd).
- Several bitstreams in the flash (Ф6, user 2026-12-21): loader in bank 0 (`src/loader`, rtl/boot, remote update),
  slot n at n * 512 KB, boot record at 0x7E0000, OSD settings at 0x7F0000; switch = ZX-UNO #FC3B/#FD3B register #E0.
  Every slot bitstream needs `STRATIXIII_UPDATE_MODE REMOTE` and the switch port (else the slot sticks until the
  flash is rewritten). Board rev A: an FPGA reload blocks the host ROM / ports (pull-ups); rev B is safe.
- Build: `cd src && make` (quartus_sh --flow compile + quartus_cpf to .jic); `make sim`. iverilog: msys2 ucrt64 (run_sim.sh finds it). Simulation of a full frame at 108 MHz is slow in iverilog:
  use short frames in unit tests.
- Reference only (do not copy wholesale, VHDL): divgmx_basic (the user's local fork: SDRAM controller, DDIO,
  pins), github mvvproject/DivGMX (original, schematic). 16C format as in the karabas-go Pentagon 128 cores.
