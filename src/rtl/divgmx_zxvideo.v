// DivGMX ZX video card: top level, board DivGMX rev.A (EP4CE10E22C8).
// The card is passive on the ZX bus: it only listens (all buffers towards the FPGA, open-drain outputs released,
// ROM / IORQGE transistors off). Ф0: 720x576 test picture + bus diagnostics (CLK count between INTs).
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

// ---------------------------------------------------------------- bus diagnostics (clk_sys)
wire [19:0] raw_min, raw_max, rise_min, rise_max, fall_min, fall_max, int_len;
wire upd, int_tick, clk_alive, int_alive;
zxbus_probe u_probe (
	.clk(clk_sys), .bus_clk(BUS_CLK), .bus_nint(BUF_NINT),
	.raw_min(raw_min), .raw_max(raw_max), .rise_min(rise_min), .rise_max(rise_max),
	.fall_min(fall_min), .fall_max(fall_max), .int_len(int_len),
	.upd(upd), .int_tick(int_tick), .clk_alive(clk_alive), .int_alive(int_alive)
);

// to clk_pix: 2-FF synchronisers; the counts are stable for 64 frames when upd changes (int_len: a frame)
reg [2:0] upd_s = 3'd0, tick_s = 3'd0;
reg [1:0] calive_s = 2'd0, ialive_s = 2'd0;
reg [19:0] p_rmin = 0, p_rmax = 0, p_smin = 0, p_smax = 0, p_fmin = 0, p_fmax = 0, p_len = 0;
reg [4:0] tick_n = 5'd0;
reg blink = 1'b0;
always @(posedge clk_pix) begin
	upd_s <= {upd_s[1:0], upd};
	tick_s <= {tick_s[1:0], int_tick};
	calive_s <= {calive_s[0], clk_alive};
	ialive_s <= {ialive_s[0], int_alive};
	if (upd_s[2] != upd_s[1]) begin
		p_rmin <= raw_min; p_rmax <= raw_max; p_smin <= rise_min; p_smax <= rise_max;
		p_fmin <= fall_min; p_fmax <= fall_max; p_len <= int_len;
	end
	if (tick_s[2] != tick_s[1]) begin
		if (tick_n == 5'd24) begin
			tick_n <= 5'd0;
			blink <= ~blink;
		end else
			tick_n <= tick_n + 5'd1;
	end
end
wire host_alive = ialive_s[1];

// ---------------------------------------------------------------- video
wire [9:0] h, v;
wire hs, vs, de, frame_start;
video_timing u_timing (
	.clk(clk_pix), .long_frame(host_alive), .h(h), .v(v), .hs(hs), .vs(vs), .de(de), .frame_start(frame_start)
);

wire [7:0] r, g, b;
test_pattern u_pattern (
	.clk(clk_pix), .h(h), .v(v), .row0(p_rmin), .row1(p_rmax), .row2(p_smin), .row3(p_smax), .row4(p_fmin), .row5(p_fmax), .row6(p_len), .int_blink(blink),
	.clk_alive(calive_s[1]), .int_alive(host_alive), .long_frame(host_alive),
	.r(r), .g(g), .b(b)
);

dvi_out u_dvi (
	.clk_pix(clk_pix), .clk_tmds(clk_tmds), .r(r), .g(g), .b(b), .hs(hs), .vs(vs), .de(de), .tmds(TMDS)
);

endmodule
