"""DivGMX rev A schematic, transcribed by hand from docs/divgmx_sch_rev_a.pdf (MVV, 2016).

Every pin of every part is listed with its net. gen_kicad.py turns this table into the KiCad
project, check.py compares the KiCad netlist with it and the FPGA pins with src/divgmx_zxvideo.qsf.

Net names are those of the PDF. Nets drawn only as wires in the PDF got names here
(see UNNAMED_NOTE). None = pin not connected (no-connect flag in KiCad).
Positions are in pixels of the PDF page rendered at 100 dpi (sheet 2 = PDF page 2, etc.).
"""

UNNAMED_NOTE = ("Nets drawn as plain wires in the PDF are labelled here: CLK_R3, DRAM_CKE, FLASH_Q, "
                "FLASH_WP_HOLD, IORQGE_DRV, ROMOE_DRV, ROMOE2_JP, USB1_DM/DP, USB1_DM_R/DP_R, USB2_..., "
                "VNC_XTIN/XTOUT, VNC_VCCPLL, VNC_VREGOUT, HDMI_*, AUDIO_L/R, RTC_X1/X2, RTC_VBAT, SD_VDD, SD_DAT1")

# ---------------------------------------------------------------------------------------------
# Symbols. ic: pins per side, listed top->bottom (left/right) or left->right (top/bottom);
# None = empty slot. A pin is (number, name).
# ---------------------------------------------------------------------------------------------


def _seq(first, names):
    return [(str(first + i), n) for i, n in enumerate(names)]


def _rep(name, n):
    return [name] * n


U1_LEFT = _seq(1, ["IO", "IO", "IO", "GND", "VCCINT", "IO(ASDO)", "IO", "IO(NCSO)", "NSTATUS", "IO", "IO",
                   "IO(DCLK)", "IO(DATA0)", "NCONFIG", "TDI", "TCK", "VCCIO1", "TMS", "GND", "TDO", "NCE", "GND",
                   "CLK1", "CLK2", "CLK3", "VCCIO2", "GND", "IO", "VCCINT", "IO", "IO", "IO(RUP1)", "IO(RDN1)",
                   "IO", "VCCA1", "GNDA1"])
U1_BOTTOM = _seq(37, ["VCCD_PLL1", "IO", "IO", "VCCIO3", "GND", "IO", "IO(PLL1_CLKOUTP)", "IO(PLL1_CLKOUTN)",
                      "VCCINT", "IO", "VCCIO3", "GND"] + _rep("IO", 7) +
                 ["VCCIO4", "GND", "IO", "IO", "IO", "VCCINT", "VCCIO4", "GND", "IO", "IO", "IO(RUP2)", "IO(RDN2)"] +
                 _rep("IO", 5)) + [None, ("E", "GND")]
U1_RIGHT = list(reversed(_seq(73, ["IO", "IO", "IO", "IO(RUP3)", "IO(RDN3)", "VCCINT", "GND", "IO", "VCCIO5", "GND",
                                   "IO", "IO", "IO", "IO(DEV_OE)", "IO(DEV_CLRN)", "CLK7", "CLK6", "CLK5", "CLK4",
                                   "CONF_DONE", "VCCIO6", "MSEL0", "GND", "MSEL1", "MSEL2", "IO(INT_DONE)",
                                   "IO(CRC_ERROR)", "IO", "IO(NCEO)", "VCCINT", "IO(CLKUSR)", "IO", "IO", "IO",
                                   "VCCA2", "GNDA2"])))
U1_TOP = list(reversed(_seq(109, ["VCCD_PLL2", "IO", "IO", "IO(PLL2_CLKOUTN)", "IO(PLL2_CLKOUTP)", "IO(RUP4)",
                                  "IO(RDN4)", "VCCINT", "VCCIO7", "GND", "IO", "IO", "IO", "VCCIO7", "GND"] +
                       _rep("IO", 6) + ["VCCIO8", "GND", "IO", "IO", "VCCINT"] + _rep("IO", 4) +
                       ["VCCIO8", "GND"] + _rep("IO", 4))))

SYMBOLS = {
    # name: dict(kind, ...)
    "EP3C10E144": dict(kind="ic", left=U1_LEFT, right=U1_RIGHT, top=U1_TOP, bottom=U1_BOTTOM, ref="U",
                       title=["EP3C10E144C8N", "EP4CE6/EP4CE10", "EP3C5/EP3C10"], w=40, h=38),
    "VNC2-32L1B": dict(kind="ic", ref="U",
                       left=[("18", "USB1DM"), ("17", "USB1DP"), None, ("21", "USB2DM"), ("20", "USB2DP"), None,
                             ("4", "XTIN"), ("5", "XTOUT"), None, ("10", "~{RESET}"), None, ("9", "~{PROG}"), None,
                             ("8", "TEST")],
                       right=[("7", "VREGOUT"), None, ("11", "IOBUS0"), ("12", "IOBUS1"), ("14", "IOBUS2"),
                              ("15", "IOBUS3"), ("23", "IOBUS4"), ("24", "IOBUS5"), ("25", "IOBUS6"),
                              ("26", "IOBUS7"), ("29", "IOBUS8"), ("30", "IOBUS9"), ("31", "IOBUS10"),
                              ("32", "IOBUS11")],
                       top=[("2", "VREG"), ("28", "VCCIO"), ("13", "VCCIO"), ("22", "VCCIO"), ("3", "VCCPLL")],
                       bottom=[("16", "GNDIO"), ("1", "GND"), ("19", "GND"), ("27", "GND"), ("6", "GNDPLL")],
                       w=16),
}

# ---------------------------------------------------------------------------------------------
# Parts: (ref, symbol, value, footprint, package as in the PDF BOM, sheet, (x, y) px, rot, pins)
# rot for two-pin parts: "v" (pin 1 on top) / "h" (pin 1 left); gates: unit 1/2/3 in ref "U6:1".
# ---------------------------------------------------------------------------------------------

FP_R = "Resistor_SMD:R_0603_1608Metric"
FP_C = "Capacitor_SMD:C_0603_1608Metric"
FP_CT35 = "Capacitor_Tantalum_SMD:CP_EIA-3528-21_Kemet-B"
FP_CT60 = "Capacitor_Tantalum_SMD:CP_EIA-6032-28_Kemet-C"
FP_SC70 = "Package_TO_SOT_SMD:SOT-363_SC-70-6"
FP_SOT223 = "Package_TO_SOT_SMD:SOT-223-3_TabPin2"

PARTS = []


def P(ref, sym, value, fp, pkg, sheet, pos, rot, pins):
    PARTS.append(dict(ref=ref, sym=sym, value=value, fp=fp, pkg=pkg, sheet=sheet, pos=pos, rot=rot, pins=pins))


def R(ref, value, sheet, pos, rot, n1, n2):
    P(ref, "Device:R", value, FP_R, "R0603", sheet, pos, rot, {"1": n1, "2": n2})


def C(ref, value, sheet, pos, n1, n2="GND", rot="v", pol=False):
    if pol:
        fp, pkg = (FP_CT35, "CT3528") if value.startswith("4.7") else (FP_CT60, "CT6032")
        P(ref, "Device:C_Polarized", value, fp, pkg, sheet, pos, rot, {"1": n1, "2": n2})
    else:
        P(ref, "Device:C", value, FP_C, "C0603", sheet, pos, rot, {"1": n1, "2": n2})


# ---- sheet 2: FPGA, SDRAM, configuration flash, bus buffers, ZX bus --------------------------

U1_NETS = (
    "BUS_D0 BUS_D1 BUS_D2 GND +1V2 ASDO DRAM_DQ0 NCSO NSTATUS BUS_D6 BUS_D5 DCLK DATA0 NCONFIG TDI TCK +3V3 TMS "
    "GND TDO GND GND CLK_50MHZ BUF_NINT BUF_NNMI +3V3 GND BUS_D4 +1V2 DRAM_DQ6 DRAM_DQ7 BUS_D3 BUF_DIR1 BUS_NINT "
    "+2V5 GND "                                                                            # 1..36
    "+1V2 BUS_NBUSRQ BUS_NROMOE +3V3 GND BUS_NIORQGE DRAM_CLK DRAM_DQ5 +1V2 DRAM_DQ4 +3V3 GND BUS_CLK BUS_NMREQ "
    "BUS_NIORQ BUS_NRD BUS_NWR DRAM_DQM BUS_A7 +3V3 GND BUS_A6 BUS_A5 BUS_A4 +1V2 +3V3 GND BUS_NBUSACK BUS_A9 "
    "DRAM_A12 DRAM_A9 DRAM_A11 BUS_A11 BUS_NM1 BUS_NRFSH BUS_A8 "                           # 37..72
    "BUS_A10 USB_RXD SD_NCS DRAM_A4 DRAM_A5 +1V2 GND DRAM_A6 +3V3 GND BUS_NWAIT DRAM_A7 DRAM_A8 DRAM_A1 DRAM_A2 "
    "SD_NDET USB_IO3 USB_TXD BUF_NRESET CONF_DONE +3V3 GND GND +2V5 GND DRAM_A0 DRAM_A10 DRAM_BA1 DRAM_BA0 +1V2 "
    "DRAM_NRAS DRAM_NWE DRAM_A3 DRAM_NCAS +2V5 GND "                                       # 73..108
    "+1V2 OUT_L OUT_R TMDS0 TMDS1 I2C_SDA I2C_SCL +1V2 +3V3 GND BUF_DIR0 BUS_A12 BUS_A14 +3V3 GND BUS_A15 BUS_A13 "
    "BUS_A1 DRAM_DQ3 TMDS2 TMDS3 +3V3 GND TMDS4 TMDS5 +1V2 DRAM_DQ2 DRAM_DQ1 BUS_A0 BUS_A2 +3V3 GND BUS_A3 BUS_D7 "
    "TMDS6 TMDS7"                                                                           # 109..144
).split()
assert len(U1_NETS) == 144
_u1 = {str(i + 1): n for i, n in enumerate(U1_NETS)}
_u1["E"] = "GND"
P("U1", "divgmx:EP3C10E144", "EP4CE10E22C8N", "Package_QFP:EQFP-144-1EP_20x20mm_P0.5mm_EP4x4mm", "EQFP144", 2,
  (300, 290), 0, _u1)

R("R25", "10K", 2, (560, 62), "h", "CONF_DONE", "+3V3")
R("R26", "10K", 2, (590, 72), "h", "NCONFIG", "+3V3")
R("R27", "10K", 2, (560, 82), "h", "NSTATUS", "+3V3")

_u2 = {"23": "DRAM_A0", "24": "DRAM_A1", "25": "DRAM_A2", "26": "DRAM_A3", "29": "DRAM_A4", "30": "DRAM_A5",
       "31": "DRAM_A6", "32": "DRAM_A7", "33": "DRAM_A8", "34": "DRAM_A9", "22": "DRAM_A10", "35": "DRAM_A11",
       "36": "DRAM_A12", "20": "DRAM_BA0", "21": "DRAM_BA1", "38": "DRAM_CLK", "37": "DRAM_CKE",
       "17": "DRAM_NCAS", "18": "DRAM_NRAS", "16": "DRAM_NWE", "19": "GND",
       "2": "DRAM_DQ0", "5": "DRAM_DQ1", "8": "DRAM_DQ2", "11": "DRAM_DQ3", "44": "DRAM_DQ4", "47": "DRAM_DQ5",
       "50": "DRAM_DQ6", "53": "DRAM_DQ7", "39": "DRAM_DQM"}
for n in ("4", "7", "10", "13", "15", "42", "45", "48", "51", "40"):
    _u2[n] = None
for n in ("1", "14", "27", "3", "9", "43", "49"):
    _u2[n] = "+3V3"
for n in ("28", "41", "54", "6", "12", "46", "52"):
    _u2[n] = "GND"
P("U2", "Memory_RAM:MT48LC32M8A2TG", "MT48LC32M8A2", "Package_SO:TSOP-II-54_22.2x10.16mm_P0.8mm", "TSOP54-400", 2,
  (745, 200), 0, _u2)
R("R28", "10K", 2, (612, 270), "v", "+3V3", "DRAM_CKE")


def _buf(left, right):
    """left: nets of pins 1..24, right: nets of pins 25..48."""
    d = {str(i + 1): n for i, n in enumerate(left)}
    d.update({str(25 + i): n for i, n in enumerate(right)})
    return d


_u3 = _buf("BUF_DIR0 A12 A14 GND A15 A13 +5V A1 A0 GND A2 A3 D7 D0 GND D1 D2 +5V D6 D5 GND D3 D4 BUF_DIR1".split(),
           ("GND BUS_D4 BUS_D3 GND BUS_D5 BUS_D6 +3V3 BUS_D2 BUS_D1 GND BUS_D0 BUS_D7 BUS_A3 BUS_A2 GND BUS_A0 "
            "BUS_A1 +3V3 BUS_A13 BUS_A15 GND BUS_A14 BUS_A12 GND").split())
_u4 = _buf(("BUF_DIR0 CLK_R3 MREQ# GND IORQ# RD# +5V WR# A7 GND A6 A5 A4 BUSACK# GND A9 A11 +5V M1# RFSH# GND A8 "
            "A10 BUF_DIR0").split(),
           ("GND BUS_A10 BUS_A8 GND BUS_NRFSH BUS_NM1 +3V3 BUS_A11 BUS_A9 GND BUS_NBUSACK BUS_A4 BUS_A5 BUS_A6 GND "
            "BUS_A7 BUS_NWR +3V3 BUS_NRD BUS_NIORQ GND BUS_NMREQ BUS_CLK GND").split())
P("U3", "74xx:74ALVC164245", "74ALVC164245DGG", "Package_SO:TSSOP-48_6.1x12.5mm_P0.5mm", "TSSOP48DGG", 2,
  (910, 150), 0, _u3)
P("U4", "74xx:74ALVC164245", "74ALVC164245DGG", "Package_SO:TSSOP-48_6.1x12.5mm_P0.5mm", "TSSOP48DGG", 2,
  (910, 385), 0, _u4)
R("R29", "10K", 2, (985, 262), "h", "GND", "BUF_DIR1")
R("R30", "10K", 2, (985, 478), "h", "GND", "BUF_DIR0")
R("R3", "27R", 2, (830, 300), "h", "CLK", "CLK_R3")

_x1 = {"A1": "A14", "A2": "A12", "A3": "+5V", "A4": None, "A6": "GND", "A7": "GND", "A8": "CLK", "A9": "A0",
       "A10": "A1", "A11": "A2", "A12": "A3", "A13": "IORQGE", "A14": "GND", "A15": "ROMOE2#", "A16": None,
       "A17": None, "A18": None, "A19": "BUSRQ#", "A20": "RESET#", "A21": "A7", "A22": "A6", "A23": "A5",
       "A24": "A4", "A25": "ROMOE1#", "A26": "BUSACK#", "A27": "A9", "A28": "A11",
       "B1": "A15", "B2": "A13", "B3": "D7", "B4": None, "B6": "D0", "B7": "D1", "B8": "D2", "B9": "D6",
       "B10": "D5", "B11": "D3", "B12": "D4", "B13": "INT#", "B14": "NMI#", "B15": None, "B16": "MREQ#",
       "B17": "IORQ#", "B18": "RD#", "B19": "WR#", "B20": None, "B21": "WAIT#", "B22": None, "B23": None,
       "B24": "M1#", "B25": "RFSH#", "B26": "A8", "B27": "A10", "B28": None}
_x1 = {k.lower(): v for k, v in _x1.items()}
_x1["a5"] = _x1["b5"] = None  # key slot
P("X1", "Connector_Generic:Conn_02x28_Row_Letter_First", "ZXBUS", "", "SP64", 2, (1015, 600), 0, _x1)

GATE_FP = FP_SC70
P("U6:1", "74xGxx:74LVC2G34", "74LVC2G34DCK", GATE_FP, "DCK_R-PDSO-G6", 2, (650, 360), 0, {"1": "NMI#", "6": "BUF_NNMI"})
P("U6:2", "74xGxx:74LVC2G34", "74LVC2G34DCK", GATE_FP, "DCK_R-PDSO-G6", 2, (650, 402), 0, {"3": "INT#", "4": "BUF_NINT"})
P("U7:1", "74xGxx:74LVC2G07", "74LVC2G07DCK", GATE_FP, "DCK_R-PDSO-G6", 2, (650, 444), 0, {"1": "BUS_NINT", "6": "INT#"})
P("U7:2", "74xGxx:74LVC2G07", "74LVC2G07DCK", GATE_FP, "DCK_R-PDSO-G6", 2, (650, 486), 0,
  {"3": "BUS_NBUSRQ", "4": "BUSRQ#"})
P("U8:1", "74xGxx:74LVC2G07", "74LVC2G07DCK", GATE_FP, "DCK_R-PDSO-G6", 2, (650, 528), 0, {"1": "BUS_NWAIT", "6": "WAIT#"})
P("U8:2", "74xGxx:74LVC2G07", "74LVC2G07DCK", GATE_FP, "DCK_R-PDSO-G6", 2, (650, 570), 0,
  {"3": "RESET#", "4": "BUF_NRESET"})
P("U9:1", "74xGxx:74LVC2G07", "74LVC2G07DCK", GATE_FP, "DCK_R-PDSO-G6", 2, (650, 612), 0,
  {"1": "BUS_NIORQGE", "6": "IORQGE_DRV"})
P("U9:2", "74xGxx:74LVC2G07", "74LVC2G07DCK", GATE_FP, "DCK_R-PDSO-G6", 2, (650, 654), 0,
  {"3": "BUS_NROMOE", "4": "ROMOE_DRV"})
R("R31", "10K", 2, (770, 437), "h", "INT#", "+5V")
R("R32", "10K", 2, (770, 479), "h", "BUSRQ#", "+5V")
R("R33", "10K", 2, (770, 521), "h", "WAIT#", "+5V")
R("R34", "10K", 2, (770, 563), "h", "BUF_NRESET", "+3V3")
R("R35", "10K", 2, (715, 603), "h", "IORQGE_DRV", "+5V")
R("R36", "10K", 2, (715, 645), "h", "ROMOE_DRV", "+5V")
P("T3", "Transistor_BJT:BC846", "BC846", "Package_TO_SOT_SMD:SOT-23", "SOT23", 2, (790, 612), 0,
  {"1": "IORQGE_DRV", "3": "+5V", "2": "IORQGE"})
P("T1", "Transistor_BJT:BC846", "BC846", "Package_TO_SOT_SMD:SOT-23", "SOT23", 2, (720, 680), 0,
  {"1": "ROMOE_DRV", "3": "+5V", "2": "ROMOE1#"})
P("T2", "Transistor_BJT:BC846", "BC846", "Package_TO_SOT_SMD:SOT-23", "SOT23", 2, (790, 680), 0,
  {"1": "ROMOE_DRV", "3": "+5V", "2": "ROMOE2_JP"})
P("JP1", "Jumper:Jumper_2_Open", "ROMOE (Spectrum +2A, +3)", "Connector_PinHeader_2.54mm:PinHeader_1x02_P2.54mm_Vertical",
  "JP4Q", 2, (850, 693), "h", {"1": "ROMOE2_JP", "2": "ROMOE2#"})

R("R37", "10K", 2, (530, 560), "v", "+5V", "NMI#")
P("S1", "Switch:SW_Push_Dual", "NMI", "", "TACT-613N-F", 2, (555, 610), 0, {"3": "NMI#", "4": "NMI#", "1": "GND", "2": "GND"})

P("X3", "Connector_Generic:Conn_02x05_Odd_Even", "JTAG", "Connector_IDC:IDC-Header_2x05_P2.54mm_Vertical", "BH-10", 2, (105, 705), 0,
  {"1": "TCK", "2": "GND", "3": "TDO", "4": "+3V3", "5": "TMS", "6": None, "7": None, "8": None, "9": "TDI",
   "10": "GND"})
R("R18", "2K4", 2, (150, 650), "v", "+3V3", "TMS")
R("R19", "2K4", 2, (170, 650), "v", "+3V3", "TDI")
R("R20", "2K4", 2, (205, 760), "v", "TCK", "GND")

P("U5", "Memory_Flash:W25Q32JVSS", "W25Q64FVSSIG", "Package_SO:SOIC-8_3.9x4.9mm_P1.27mm", "SO8_150", 2, (320, 690), 0,
  {"1": "NCSO", "2": "FLASH_Q", "3": "FLASH_WP_HOLD", "4": "GND", "8": "+3V3", "7": "FLASH_WP_HOLD",
   "6": "DCLK", "5": "ASDO"})
R("R2", "27R", 2, (245, 700), "h", "DATA0", "FLASH_Q")
R("R38", "10K", 2, (400, 650), "v", "+3V3", "FLASH_WP_HOLD")
C("C9", "100nF", 2, (450, 700), "+3V3")
P("QG1", "Oscillator:ASE-xxxMHz", "50MHz", "", "KXO-V97", 2, (520, 700), 0,
  {"4": "+3V3", "1": "+3V3", "2": "GND", "3": "CLK_50MHZ"})

# ---- sheet 3: USB host, HDMI, RTC, microSD, audio, power -------------------------------------

USB_FP = ""
for ref, y, dm, dp in (("USB1", 75, "USB1_DM", "USB1_DP"), ("USB2", 190, "USB2_DM", "USB2_DP")):
    P(ref, "Connector:USB_A", "CON-USB-F-2PB", USB_FP, "USBA-G-SMD", 3, (200, y), 0,
      {"4": "GND", "1": "+5V", "2": dm, "3": dp, "SH": "GND"})
R("R4", "27R", 3, (345, 70), "h", "USB1_DM", "USB1_DM_R")
R("R5", "27R", 3, (345, 95), "h", "USB1_DP", "USB1_DP_R")
R("R6", "27R", 3, (345, 185), "h", "USB2_DM", "USB2_DM_R")
R("R7", "27R", 3, (345, 210), "h", "USB2_DP", "USB2_DP_R")
C("C3", "47pF", 3, (262, 120), "USB1_DP")
C("C4", "47pF", 3, (292, 120), "USB1_DM")
C("C5", "47pF", 3, (262, 235), "USB2_DP")
C("C6", "47pF", 3, (292, 235), "USB2_DM")

P("U10", "divgmx:VNC2-32L1B", "VNC2-32L1B", "Package_QFP:LQFP-32_7x7mm_P0.8mm", "QFP80-33N", 3, (530, 245), 0,
  {"18": "USB1_DM_R", "17": "USB1_DP_R", "21": "USB2_DM_R", "20": "USB2_DP_R", "4": "VNC_XTIN",
   "5": "VNC_XTOUT", "10": "USB_NRESET", "9": "USB_NPROG", "8": "GND", "7": "VNC_VREGOUT",
   "11": "USB_DBG", "12": "USB_IO1", "14": "USB_IO2", "15": "USB_IO3", "23": "USB_TXD", "24": "USB_RXD",
   "25": None, "26": None, "29": "USB_IO8", "30": "USB_IO9", "31": "USB_IO10", "32": "USB_IO11",
   "2": "+3V3", "28": "+3V3", "13": "+3V3", "22": "+3V3", "3": "VNC_VCCPLL",
   "16": "GND", "1": "GND", "19": "GND", "27": "GND", "6": "GND"})
P("L1", "Device:L", "10NH", "Inductor_SMD:L_0805_2012Metric", "I0805", 3, (560, 70), "h",
  {"1": "VNC_VCCPLL", "2": "VNC_VREGOUT"})
C("C10", "100nF", 3, (515, 100), "VNC_VCCPLL")
C("C35", "4.7mF", 3, (625, 100), "VNC_VREGOUT", pol=True)
P("Q2", "Device:Crystal", "12MHz", "Crystal:Crystal_HC49-4H_Vertical", "HC49S", 3, (350, 255), "h",
  {"1": "VNC_XTIN", "2": "VNC_XTOUT"})
C("C1", "24pF", 3, (322, 280), "VNC_XTIN")
C("C2", "24pF", 3, (385, 280), "VNC_XTOUT")
R("R39", "10K", 3, (270, 300), "v", "+3V3", "USB_NRESET")
R("R40", "10K", 3, (290, 300), "v", "+3V3", "USB_NPROG")
P("X6", "Connector_Generic:Conn_02x06_Odd_Even", "GPIO", "Connector_PinHeader_2.54mm:PinHeader_2x06_P2.54mm_Vertical", "MA-06-2", 3,
  (660, 325), 0,
  {"1": "GND", "2": "RESET#", "3": "USB_NPROG", "4": "USB_NRESET", "5": "USB_DBG", "6": "USB_IO2", "7": "USB_IO1",
   "8": "USB_IO9", "9": "USB_IO11", "10": "USB_IO8", "11": "USB_IO10", "12": "GND"})

R("R21", "2K4", 3, (770, 220), "v", "+3V3", "I2C_SCL")
R("R22", "2K4", 3, (790, 220), "v", "+3V3", "I2C_SDA")
P("D1", "Device:D", "1N4148W", "Diode_SMD:D_SOD-323", "SOD323-R", 3, (830, 185), 180,
  {"2": "+3V3", "1": "+5V_POWER"})
C("C11", "100nF", 3, (870, 215), "+5V_POWER")
R("R8", "27R", 3, (830, 255), "h", "I2C_SCL", "SCL")
R("R9", "27R", 3, (830, 280), "h", "I2C_SDA", "SDA")

_x4 = {"1": "HDMI_D2+", "3": "HDMI_D2-", "4": "HDMI_D1+", "6": "HDMI_D1-", "7": "HDMI_D0+", "9": "HDMI_D0-",
       "10": "HDMI_CK+", "12": "HDMI_CK-", "13": None, "15": "SCL", "16": "SDA", "18": "+5V_POWER", "19": None}
for n in ("2", "5", "8", "11", "14", "17", "SH"):
    _x4[n] = "GND"
P("X4", "Connector:HDMI_A", "HDMI", "", "HDMI-GK", 3, (1065, 175), 0, _x4)
for i, (ref, tmds, hd) in enumerate((("R10", "TMDS7", "HDMI_D2+"), ("R11", "TMDS6", "HDMI_D2-"),
                                     ("R12", "TMDS5", "HDMI_D1+"), ("R13", "TMDS4", "HDMI_D1-"),
                                     ("R14", "TMDS3", "HDMI_D0+"), ("R15", "TMDS2", "HDMI_D0-"),
                                     ("R16", "TMDS1", "HDMI_CK+"), ("R17", "TMDS0", "HDMI_CK-"))):
    R(ref, "270R", 3, (985 - 25 * (i % 2), 50 + 25 * i), "h", tmds, hd)

R("R23", "3K3", 3, (340, 368), "h", "OUT_R", "AUDIO_R")
R("R24", "3K3", 3, (340, 390), "h", "OUT_L", "AUDIO_L")
C("C7", "4n7", 3, (375, 420), "AUDIO_R")
C("C8", "4n7", 3, (400, 420), "AUDIO_L")
P("X2", "Connector_Audio:AudioJack3", "Audio", "", "AUB-13", 3, (450, 380), 0, {"R": "AUDIO_R", "T": "AUDIO_L", "S": "GND"})

P("U11", "Timer_RTC:DS1307Z+", "DS1338Z-33+", "Package_SO:SOIC-8_3.9x4.9mm_P1.27mm", "SO8_150", 3, (390, 540), 0,
  {"1": "RTC_X1", "2": "RTC_X2", "3": "RTC_VBAT", "4": "GND", "8": "+3V3", "7": "SQW", "6": "I2C_SCL",
   "5": "I2C_SDA"})
P("Q1", "Device:Crystal", "32.768kHz", "Crystal:Crystal_C38-LF_D3.0mm_L8.0mm_Horizontal", "TC38H", 3, (300, 505), "h",
  {"1": "RTC_X1", "2": "RTC_X2"})
P("X7", "Jumper:Jumper_2_Open", "BAT", "Connector_PinHeader_2.54mm:PinHeader_1x02_P2.54mm_Vertical", "jumper", 3,
  (240, 565), "h", {"2": "GND", "1": "RTC_VBAT"})
C("C12", "100nF", 3, (305, 575), "RTC_VBAT")
R("R41", "10K", 3, (470, 505), "v", "+3V3", "SQW")
P("X8", "Connector_Generic:Conn_01x04", "I2C", "Connector_PinHeader_2.54mm:PinHeader_1x04_P2.54mm_Vertical", "MA-04-1", 3,
  (290, 640), 0, {"4": "GND", "3": "SQW", "2": "I2C_SCL", "1": "I2C_SDA"})

P("X5", "Connector:Micro_SD_Card_Det2", "SDMICRO", "", "MCC-SDMICRO/2", 3, (960, 470), 0,
  {"1": None, "2": "SD_NCS", "3": "ASDO", "4": "SD_VDD", "5": "DCLK", "6": "GND", "7": "DATA0", "8": "SD_DAT1",
   "9": "GND", "10": "SD_NDET", "SH": "GND"})
R("R42", "10K", 3, (845, 420), "v", "+3V3", "SD_NCS")
R("R43", "10K", 3, (870, 420), "v", "+3V3", "SD_DAT1")
R("R1", "1R", 3, (895, 420), "v", "+3V3", "SD_VDD")
R("R44", "10K", 3, (1040, 425), "v", "+3V3", "SD_NDET")

C("C36", "10mF", 3, (575, 470), "+5V", pol=True)
for i, ref in enumerate(("C13", "C14", "C15")):
    C(ref, "100nF", 3, (605 + 28 * i, 470), "+5V")

for ref, v, y, caps in (("IC2", "LM1117-1.2V", 545, ["C16", "C37*", "C17", "C18", "C19", "C20", "C21", "C22",
                                                         "C23", "C24"]),
                        ("IC3", "LM1117-2.5V", 608, ["C25", "C38*", "C26", "C27"]),
                        ("IC1", "LM1117-3.3V", 668, ["C39*", "C28", "C29", "C30", "C31", "C32", "C33", "C34"])):
    out = {"IC2": "+1V2", "IC3": "+2V5", "IC1": "+3V3"}[ref]
    P(ref, {"IC2": "Regulator_Linear:LM1117DT-1.8", "IC3": "Regulator_Linear:LM1117DT-2.5", "IC1": "Regulator_Linear:LM1117DT-3.3"}[ref], v + "-0.8A", FP_SOT223, "SOT223", 3, (610, y), 0, {"3": "+5V", "1": "GND", "2": out})
    for i, c in enumerate(caps):
        if c.endswith("*"):
            C(c[:-1], "10mF", 3, (672 + 26 * i, y + 15), out, pol=True)
        else:
            C(c, "100nF", 3, (672 + 26 * i, y + 15), out)

for i, u in enumerate(("U6", "U7", "U8", "U9")):
    sym = "BUF_2G34" if u == "U6" else "BUF_2G07"
    val = "74LVC2G34DCK" if u == "U6" else "74LVC2G07DCK"
    P(u + ":3", "74xGxx:74LVC2G34" if u == "U6" else "74xGxx:74LVC2G07", val, GATE_FP, "DCK_R-PDSO-G6", 3, (370 + 45 * i, 735), 0, {"5": "+3V3", "2": "GND"})

POWER_NETS = {"+5V", "+3V3", "+2V5", "+1V2", "GND"}
# power nets without a power_out pin on them get a PWR_FLAG (sheet, net)
PWR_FLAGS = [(3, "+5V"), (3, "GND"), (3, "VNC_VCCPLL"), (3, "RTC_VBAT"), (3, "SD_VDD"), (3, "+5V_POWER")]

# USB host (VNC2) and everything around it, RTC: optional, the board works without it (user 2026-12-17).
# These parts get DNP + field "Optional" and a dashed frame on sheet 3.
OPTIONAL = {"U10", "USB1", "USB2", "R4", "R5", "R6", "R7", "C3", "C4", "C5", "C6", "L1", "C10", "C35", "Q2", "C1",
            "C2", "R39", "R40", "X6",
            # RTC DS1338 and its own parts (user 2026-12-17); I2C header X8 stays
            "U11", "Q1", "X7", "C12", "R41"}
# sheet, top-left px, bottom-right px, text
OPTIONAL_FRAMES = [
    (3, (150, 25), (755, 352), "OPTIONAL: USB host VNC2 (parts DNP, field Optional); not needed for the board to work"),
    (3, (195, 482), (500, 602), "OPTIONAL: RTC DS1338 (parts DNP, field Optional)"),
]

# text notes: (sheet, (x, y) px, text)
NOTES = [
    (2, (420, 765), "X1 not connected: A4 +9V, A5/B5 key, A16, A17, A18 DISROMACC, B4 ROM1OE#,\n"
                    "B15 HALT#, B20 -5V, B22 +12V, B23 ~12V, B28 ROMOFF"),
    (2, (120, 32), "U1: EP3C10E144C8N / EP4CE6 / EP4CE10 / EP3C5 (EQFP144); MSEL = 010 (AS)"),
    (3, (380, 455), "X2: PDF pins 1 = GND, 2 = L, 3 = R (here S, T, R)"),
    (3, (880, 520), "X5: PDF SD1 = 9 (GND), SD2 = 10 (SD_NDET), G1..G4 = SH"),
    (3, (560, 760), "Electrolytics: '10mF' / '4.7mF' as in the PDF BOM (= uF)"),
]
