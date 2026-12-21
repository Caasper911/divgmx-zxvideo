// DivGMX ZX video card: top level, board DivGMX rev.A (EP4CE10E22C8).
// The card listens on the ZX bus (buffers towards the FPGA, open-drain outputs released, ROM transistor off);
// the only output: the answer to an IN of the ULA+ data port #FF3B (with ULA+ on in the OSD). Pentagon / Timex / 16-colour screen + border, HDMI 720x576 (16C full screen: 1024x768) locked to the host
// frame; SDRAM = shadow of the host RAM.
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
	// SDRAM MT48LC32M8A2 (54 MHz, shadow of the host RAM)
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
	inout  wire [7:0]  BUS_D,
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

// ---------------------------------------------------------------- bus outputs, idle peripherals
// the card drives the bus only to answer the ULA+ data port read (#FF3B, ULA+ on in the OSD): data buffer
// towards the bus, /IORQGE blocks host ports for that cycle (as divgmx_basic does for its ports); and /ROMOE
// blocks the host ROM in Layer 2 mapped writes into #0000-#3FFF (Layer 2 on in the OSD)
wire ul_oe;
wire [7:0] ul_dout;
assign BUS_D       = ul_oe ? ul_dout : 8'hZZ;
assign BUF_DIR     = {ul_oe, 1'b0};   // 0 = towards the FPGA (both 74ALVC164245); [1] = data
assign BUS_NINT    = 1'b1;    // open drain (74LVC2G07): 1 = released
assign BUS_NWAIT   = 1'b1;
assign BUS_NBUSRQ  = 1'b1;
wire rom_blk;
assign BUS_NROMOE  = rom_blk; // 0: transistor off, host ROM enabled; 1 only in a Layer 2 mapped write (zx_core)
assign BUS_NIORQGE = ul_oe;   // 0 = transistor off: host ports enabled

assign SD_NCS = 1'b1;
assign I2C_SCL = 1'bz;  assign I2C_SDA = 1'bz;
assign OUT_L = 1'b0;  assign OUT_R = 1'b0;


// ---------------------------------------------------------------- clocks
wire clk_pix27, clk_tmds135, clk_sys, clk_sdr, clk_tmds270, locked;
pll u_pll (.clk50(CLK_50MHZ), .clk_pix(clk_pix27), .clk_tmds(clk_tmds135), .clk_sys(clk_sys), .clk_sdr(clk_sdr),
	.clk_tmds2(clk_tmds270), .locked(locked));

// HDMI clocks: 27 / 135 MHz (720x576), 54 / 270 MHz (16C 1024x768, full from zx_core), switched by the global
// clock control blocks (a glitch at the switch only breaks the picture the monitor resyncs to anyway)
wire full;
wire clk_pix, clk_tmds;
altclkctrl #(
	.clock_type("GLOBAL CLOCK"), .intended_device_family("Cyclone IV E"), .ena_register_mode("none"),
	.implement_in_les("OFF"), .number_of_clocks(2), .use_glitch_free_switch_over_implementation("OFF"),
	.width_clkselect(1), .lpm_type("altclkctrl")
) u_clk_pix (.inclk({clk_sdr, clk_pix27}), .clkselect(full), .ena(1'b1), .outclk(clk_pix));
altclkctrl #(
	.clock_type("GLOBAL CLOCK"), .intended_device_family("Cyclone IV E"), .ena_register_mode("none"),
	.implement_in_les("OFF"), .number_of_clocks(2), .use_glitch_free_switch_over_implementation("OFF"),
	.width_clkselect(1), .lpm_type("altclkctrl")
) u_clk_tmds (.inclk({clk_tmds270, clk_tmds135}), .clkselect(full), .ena(1'b1), .outclk(clk_tmds));

// DRAM_CLK = clk_sdr through a DDIO output (rising edge in the middle of the commands put out on the falling edge)
altddio_out #(
	.extend_oe_disable("OFF"), .intended_device_family("Cyclone IV E"), .invert_output("OFF"),
	.lpm_hint("UNUSED"), .lpm_type("altddio_out"), .oe_reg("UNREGISTERED"), .power_up_high("OFF"), .width(1)
) u_dram_clk (
	.datain_h(1'b1), .datain_l(1'b0), .outclock(clk_sdr), .dataout(DRAM_CLK),
	.aclr(1'b0), .aset(1'b0), .oe(1'b1), .oe_out(), .outclocken(1'b1), .sclr(1'b0), .sset(1'b0)
);

// ---------------------------------------------------------------- the card
wire [7:0] r, g, b;
wire hs, vs, de;
// configuration flash (W25Q64): the AS pins are regular I/O after configuration (qsf RESERVE_* "USE AS REGULAR
// IO"): settings of the OSD
wire spi_clk, spi_ncs, spi_mosi;
wire reboot;
assign DCLK = spi_clk;
assign NCSO = spi_ncs;
assign ASDO = spi_mosi;

zx_core u_core (
	.clk_sys(clk_sys), .clk_pix(clk_pix), .clk_sdr(clk_sdr),
	.dram_dq(DRAM_DQ), .dram_a(DRAM_A), .dram_ba(DRAM_BA), .dram_dqm(DRAM_DQM), .dram_nras(DRAM_NRAS),
	.dram_ncas(DRAM_NCAS), .dram_nwe(DRAM_NWE),
	.bus_clk(BUS_CLK), .bus_nint(BUF_NINT), .bus_a(BUS_A), .bus_d(BUS_D), .bus_nmreq(BUS_NMREQ),
	.bus_niorq(BUS_NIORQ), .bus_nwr(BUS_NWR), .bus_nrd(BUS_NRD), .bus_nm1(BUS_NM1), .bus_nreset(BUF_NRESET), .bus_nnmi(BUF_NNMI), .ul_oe(ul_oe), .ul_dout(ul_dout), .rom_blk(rom_blk),
	.spi_clk(spi_clk), .spi_ncs(spi_ncs), .spi_mosi(spi_mosi), .spi_miso(DATA0), .reboot(reboot),
	.r(r), .g(g), .b(b), .hs(hs), .vs(vs), .de(de), .full(full), .dbg_h(), .dbg_v(), .dbg_locked()
);

// bitstream switch: reboot (zx_core, the slot is already in the flash) reconfigures the FPGA into the loader in
// bank 0, which starts the slot (remote update; the block wants less than 20 MHz: CLK_50MHZ / 4)
reg [1:0] ru_div = 2'd0;
always @(posedge CLK_50MHZ) ru_div <= ru_div + 2'd1;
reg [1:0] reboot_s = 2'b00;
always @(posedge ru_div[1]) reboot_s <= {reboot_s[0], reboot};
ru_block u_ru (.clk(ru_div[1]), .param(3'd0), .source(2'd0), .rd(1'b0), .wr(1'b0), .din(22'd0), .dout(), .busy(),
	.reconfig(reboot_s[1]));

// BOOT_MARK = n (test builds for the flash slots, make multi): n white squares in the top left corner of the
// picture, so the slot that runs can be seen
`ifdef BOOT_MARK
reg [10:0] mk_x = 11'd0, mk_y = 11'd0;
reg mk_de = 1'b0, mk_vs = 1'b1;
always @(posedge clk_pix) begin
	mk_de <= de; mk_vs <= vs;
	mk_x <= de ? mk_x + 11'd1 : 11'd0;
	if (!vs && mk_vs) mk_y <= 11'd0;
	else if (!de && mk_de) mk_y <= mk_y + 11'd1;
end
wire [10:0] mk_dx = mk_x - 11'd16;
wire mk_on = de && mk_y >= 11'd16 && mk_y < 11'd48 && mk_x >= 11'd16 && mk_dx[5] == 1'b0 &&
	mk_dx < 11'd64 * `BOOT_MARK;
wire [7:0] r_o = mk_on ? 8'hFF : r, g_o = mk_on ? 8'hFF : g, b_o = mk_on ? 8'hFF : b;
`else
wire [7:0] r_o = r, g_o = g, b_o = b;
`endif

dvi_out u_dvi (
	.clk_pix(clk_pix), .clk_tmds(clk_tmds), .r(r_o), .g(g_o), .b(b_o), .hs(hs), .vs(vs), .de(de), .tmds(TMDS)
);

endmodule
