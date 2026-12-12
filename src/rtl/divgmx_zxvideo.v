// DivGMX ZX video card: top level, board DivGMX rev.A (EP4CE10E22C8).
// The card is passive on the ZX bus: it only listens (all buffers towards the FPGA, open-drain outputs released,
// ROM / IORQGE transistors off). Ф1: Pentagon screen + border, HDMI 720x576 locked to the host frame.
module divgmx_zxvideo (
	input  wire        CLK_50MHZ,
	// HDMI
	output wire [7:0]  TMDS,
	// USB host VNC2 (unused)
	input  wire        USB_IO3,
	input  wire        USB_TXD,
	// SPI flash W25Q64 / SD (unused, deselected)
	input  wire        DATA0,
	output wire        ASDO,
	output wire        DCLK,
	output wire        NCSO,
	input  wire        SD_NDET,
	output wire        SD_NCS,
	// I2C (HDMI DDC / RTC, unused)
	inout  wire        I2C_SCL,
	inout  wire        I2C_SDA,
	// SDRAM MT48LC32M8A2 (idle in Ф0)
	inout  wire [7:0]  DRAM_DQ,
	output wire [12:0] DRAM_A,
	output wire [1:0]  DRAM_BA,
	output wire        DRAM_DQM,
	output wire        DRAM_CLK,
	output wire        DRAM_NWE,
	output wire        DRAM_NCAS,
	output wire        DRAM_NRAS,
	// Audio (unused)
	output wire        OUT_L,
	output wire        OUT_R,
	// ZX bus
	input  wire        BUF_NINT,
	input  wire        BUF_NNMI,
	input  wire        BUF_NRESET,
	output wire [1:0]  BUF_DIR,
	input  wire        BUS_CLK,
	input  wire [7:0]  BUS_D,
	input  wire [15:0] BUS_A,
	input  wire        BUS_NMREQ,
	input  wire        BUS_NIORQ,
	input  wire        BUS_NRD,
	input  wire        BUS_NWR,
	input  wire        BUS_NM1,
	input  wire        BUS_NRFSH,
	input  wire        BUS_NBUSACK,
	output wire        BUS_NINT,
	output wire        BUS_NWAIT,
	output wire        BUS_NBUSRQ,
	output wire        BUS_NROMOE,
	output wire        BUS_NIORQGE
);

// ---------------------------------------------------------------- passive bus, idle peripherals
assign BUF_DIR     = 2'b00;   // 0 = data towards the FPGA (both 74ALVC164245)
assign BUS_NINT    = 1'b1;    // open drain (74LVC2G07): 1 = released
assign BUS_NWAIT   = 1'b1;
assign BUS_NBUSRQ  = 1'b1;
assign BUS_NROMOE  = 1'b0;    // transistor off: host ROM enabled
assign BUS_NIORQGE = 1'b0;    // transistor off: host ports enabled

assign NCSO = 1'b1;  assign ASDO = 1'b0;  assign DCLK = 1'b0;  assign SD_NCS = 1'b1;
assign I2C_SCL = 1'bz;  assign I2C_SDA = 1'bz;
assign OUT_L = 1'b0;  assign OUT_R = 1'b0;

assign DRAM_DQ = 8'hzz;  assign DRAM_A = 13'd0;  assign DRAM_BA = 2'd0;  assign DRAM_DQM = 1'b1;
assign DRAM_CLK = 1'b0;  assign DRAM_NWE = 1'b1;  assign DRAM_NCAS = 1'b1;  assign DRAM_NRAS = 1'b1;

// ---------------------------------------------------------------- clocks
wire clk_pix, clk_tmds, clk_sys, locked;
pll u_pll (.clk50(CLK_50MHZ), .clk_pix(clk_pix), .clk_tmds(clk_tmds), .clk_sys(clk_sys), .locked(locked));

// ---------------------------------------------------------------- the card
wire [7:0] r, g, b;
wire hs, vs, de;
zx_core u_core (
	.clk_sys(clk_sys), .clk_pix(clk_pix),
	.bus_clk(BUS_CLK), .bus_nint(BUF_NINT), .bus_a(BUS_A), .bus_d(BUS_D), .bus_nmreq(BUS_NMREQ),
	.bus_niorq(BUS_NIORQ), .bus_nwr(BUS_NWR), .bus_nm1(BUS_NM1), .bus_nreset(BUF_NRESET),
	.r(r), .g(g), .b(b), .hs(hs), .vs(vs), .de(de), .dbg_h(), .dbg_v(), .dbg_locked()
);

dvi_out u_dvi (
	.clk_pix(clk_pix), .clk_tmds(clk_tmds), .r(r), .g(g), .b(b), .hs(hs), .vs(vs), .de(de), .tmds(TMDS)
);

endmodule
