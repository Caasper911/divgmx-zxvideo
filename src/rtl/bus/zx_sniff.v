// ZX bus listener (clk_sys 108 MHz). Never drives the bus.
// A write is taken once per /WR low period, FILT samples after /WR and /MREQ (or /IORQ) went low: address and data
// are long valid by then (Z80 /WR low ~1.5 T = 430 ns at 3.5 MHz, ~100 ns at 14 MHz).
// Memory writes into pages 5 / 7 go to the video RAM: #4000-#7FFF = page 5, #C000-#FFFF = page #7FFD D2..D0.
// Ports (Pentagon 128 decoding): #FE (A0 = 0): border D2..D0, its brightness = ~A3 (#F6: bright border of the
// palette scheme, entries 8..15; used only with the palette on); #7FFD (A15 = 0, A1 = 0): paging, D5 locks it;
// Keyboard: every IN with A0 = 0 (#FE) goes out as {A15..A8, D4..D0} (data taken while /RD is low) for the OSD.
// #xxFF (A7..A0 = #FF, not in TR-DOS: the system port of the VG93 there): Timex screen mode (stored always, used
// when the OSD setting says Timex) and
// the palette write (Pentagon 4096 without #FF37: always; data ~{R: D1 D6 A9 A14, G: D4 D7 A12 A15,
// B: D0 D5 A8 A13}, the high bit first); #EFF7 (full decoding): D0 = Pentagon 16 colours. Cleared by /RESET (and by vid_rst, NMI reset, except #7FFD and TR-DOS).
// ULA+ (full decoding): #BF3B register (D7..D6 group: 00 palette, 01 mode; D5..D0 entry), #FF3B data: palette
// entry write (up_we) / mode D0 = palette on (ulap_on). Reads of #FF3B are answered in zx_core / the top (up_reg,
// up_mode, up_last give the byte).
// TR-DOS (as the Pentagon): on by an M1 fetch from #3Dxx with ROM 48 (#7FFD D4), off by an M1 fetch from #4000+.
// Every RAM write (#4000-#FFFF) also goes out as a shadow write {page, offset} for the SDRAM.
// Every memory write (mw_we) and OUT (io_we) also goes out raw: address w_a, data w_d. A memory write goes out once
// more when /WR ends (mw_end, address we_a, data we_d = the bus one sample before /WR went up): Layer 2 takes that
// byte (on the Pentagon of the user the host ROM drives the bus in writes into #0000-#3FFF too, until the card
// blocks it by BUS_NROMOE, which comes only with /WR).
module zx_sniff #(
	parameter FILT = 4
) (
	input  wire        clk,
	input  wire [15:0] bus_a,
	input  wire [7:0]  bus_d,
	input  wire        bus_nmreq,
	input  wire        bus_niorq,
	input  wire        bus_nwr,
	input  wire        bus_nrd,
	input  wire        bus_nm1,
	input  wire        bus_nreset,
	input  wire        vid_rst,      // video reset (NMI reset): as /RESET without #7FFD and TR-DOS
	// video RAM write port: {page 7, offset 13..0}
	output reg         vram_we = 1'b0,
	output reg  [14:0] vram_addr = 15'd0,
	output reg  [7:0]  vram_d = 8'd0,
	// mode registers
	output reg  [2:0]  border = 3'd0,
	output reg         border_bri = 1'b0,
	output reg  [7:0]  p7ffd = 8'd0,
	output reg  [7:0]  pff = 8'd0,
	output reg  [7:0]  peff7 = 8'd0,
	output reg         dos = 1'b0,
	output wire        host_reset,
	// palette write (the entry is the colour on the output, chosen by the renderer)
	output reg         pal_we = 1'b0,
	output reg  [11:0] pal_d = 12'd0,
	// ULA+
	output reg         up_we = 1'b0,
	output reg  [5:0]  up_idx = 6'd0,
	output reg  [7:0]  up_d = 8'd0,
	output reg         ulap_on = 1'b0,
	output reg  [7:0]  up_reg = 8'd0,    // the selected register
	output reg  [7:0]  up_mode = 8'd0,   // the last byte written to the mode register (#40)
	output reg  [7:0]  up_last = 8'd0,   // the last byte written to #FF3B
	// keyboard reads
	output reg         kb_we = 1'b0,
	output reg  [7:0]  kb_rows = 8'hFF,
	output reg  [4:0]  kb_d = 5'h1F,
	// shadow of the whole RAM (SDRAM): {page 2..0, offset 13..0}
	output reg         sh_we = 1'b0,
	output reg  [16:0] sh_addr = 17'd0,
	// raw writes
	output reg         mw_we = 1'b0,
	output reg         io_we = 1'b0,
	output reg  [15:0] w_a = 16'd0,
	output reg  [7:0]  w_d = 8'd0,
	output reg         mw_end = 1'b0,
	output reg  [15:0] we_a = 16'd0,
	output reg  [7:0]  we_d = 8'd0
);

reg [15:0] a1, a2;
reg [7:0] d1, d2;
reg [1:0] mreq_s = 2'b11, iorq_s = 2'b11, wr_s = 2'b11, rd_s = 2'b11, m1_s = 2'b11, rst_s = 2'b11;
always @(posedge clk) begin
	a1 <= bus_a; a2 <= a1;
	d1 <= bus_d; d2 <= d1;
	mreq_s <= {mreq_s[0], bus_nmreq};
	iorq_s <= {iorq_s[0], bus_niorq};
	wr_s   <= {wr_s[0], bus_nwr};
	rd_s   <= {rd_s[0], bus_nrd};
	m1_s   <= {m1_s[0], bus_nm1};
	rst_s  <= {rst_s[0], bus_nreset};
end
wire mreq = ~mreq_s[1], iorq = ~iorq_s[1], wr = ~wr_s[1], rd = ~rd_s[1], m1 = ~m1_s[1];

reg [3:0] wr_cnt = 4'd0;
always @(posedge clk) begin
	if (wr && (mreq || iorq)) begin
		if (wr_cnt != 4'd15) wr_cnt <= wr_cnt + 4'd1;
	end else
		wr_cnt <= 4'd0;
end
wire strobe = (wr_cnt == FILT);
// end of a memory write: the data of the last sample with /WR low
reg mw_on = 1'b0;
reg [7:0] d_last = 8'd0;
always @(posedge clk) begin
	mw_end <= 1'b0;
	if (wr && mreq) begin
		d_last <= d2;
		if (wr_cnt == FILT) begin mw_on <= 1'b1; we_a <= a2; end
	end else if (mw_on) begin
		mw_on <= 1'b0; mw_end <= 1'b1; we_d <= d_last;
	end
end

// IN cycle: data of the host (the keyboard of the Pentagon) taken on every sample while /IORQ and /RD are low,
// handed out when the cycle ends
reg [3:0] in_cnt = 4'd0;
reg [7:0] in_a = 8'hFF;
reg [4:0] in_d = 5'h1F;
reg in_lo = 1'b0;
always @(posedge clk) begin
	kb_we <= 1'b0;
	if (iorq && rd && !m1) begin
		if (in_cnt != 4'd15) in_cnt <= in_cnt + 4'd1;
		if (in_cnt >= FILT) begin in_d <= d2[4:0]; in_a <= a2[15:8]; in_lo <= !a2[0]; end
	end else begin
		if (in_cnt > FILT && in_lo) begin kb_we <= 1'b1; kb_rows <= in_a; kb_d <= in_d; end
		in_cnt <= 4'd0;
		in_lo <= 1'b0;
	end
end

// M1 opcode fetch (M1 with MREQ; M1 with IORQ is the interrupt acknowledge)
reg [3:0] f_cnt = 4'd0;
always @(posedge clk) begin
	if (m1 && mreq) begin
		if (f_cnt != 4'd15) f_cnt <= f_cnt + 4'd1;
	end else
		f_cnt <= 4'd0;
end
wire fetch = (f_cnt == FILT);

reg [3:0] rst_cnt = 4'd0;
wire reset = (rst_cnt == 4'd15);
assign host_reset = reset;

always @(posedge clk) begin
	vram_we <= 1'b0;
	sh_we <= 1'b0;
	pal_we <= 1'b0;
	up_we <= 1'b0;
	mw_we <= 1'b0;
	io_we <= 1'b0;
	if (strobe) begin w_a <= a2; w_d <= d2; end
	if (!rst_s[1]) begin if (rst_cnt != 4'd15) rst_cnt <= rst_cnt + 4'd1; end else rst_cnt <= 4'd0;
	if (reset || vid_rst) begin
		if (reset) begin p7ffd <= 8'd0; dos <= 1'b0; end
		pff <= 8'd0;
		peff7 <= 8'd0;
		ulap_on <= 1'b0;
		up_mode <= 8'd0;
	end
	else if (fetch) begin
		if (a2[15:14] != 2'b00)
			dos <= 1'b0;
		else if (a2[13:8] == 6'h3D && p7ffd[4])
			dos <= 1'b1;
	end
	else if (strobe) begin
		if (mreq) begin
			mw_we <= 1'b1;
			vram_addr <= {a2[15], a2[13:0]};
			vram_d <= d2;
			sh_we <= (a2[15:14] != 2'b00);
			sh_addr <= {a2[15:14] == 2'b01 ? 3'd5 : a2[15:14] == 2'b10 ? 3'd2 : p7ffd[2:0], a2[13:0]};
			if (a2[15:14] == 2'b01)
				vram_we <= 1'b1;
			else if (a2[15:14] == 2'b11 && (p7ffd[2:0] == 3'd5 || p7ffd[2:0] == 3'd7)) begin
				vram_we <= 1'b1;
				vram_addr[14] <= p7ffd[1];      // 5 = 101 -> 0, 7 = 111 -> 1
			end
		end else if (iorq && !m1) begin
			io_we <= 1'b1;
			if (!a2[0]) begin border <= d2[2:0]; border_bri <= !a2[3]; end
			if (!a2[15] && !a2[1] && !p7ffd[5]) p7ffd <= d2;
			if (a2[7:0] == 8'hFF && !dos) begin
				pff <= d2;
				pal_we <= 1'b1;
				pal_d <= ~{d2[1], d2[6], a2[9], a2[14], d2[4], d2[7], a2[12], a2[15], d2[0], d2[5], a2[8], a2[13]};
			end
			if (a2 == 16'hEFF7) peff7 <= d2;
			if (a2 == 16'hBF3B) up_reg <= d2;
			if (a2 == 16'hFF3B) begin
				if (up_reg[7:6] == 2'b00) begin up_we <= 1'b1; up_idx <= up_reg[5:0]; up_d <= d2; end
				if (up_reg == 8'h40) begin ulap_on <= d2[0]; up_mode <= d2; end
				up_last <= d2;
			end
		end
	end
end

endmodule
