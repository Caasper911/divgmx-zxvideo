// ZX Spectrum Next Layer 2, 256x192 x 8 bits (clk_sys), for a plain Z80 host: writes only, the card never answers.
// Port #123B (full decoding): D4 = 0: D0 write mapping (host writes into #0000-#3FFF go to Layer 2), D1 visible,
// D3 the mapping uses the shadow bank (#13), D7..D6 the third mapped (3: all 48 KB at #0000-#BFFF: writes into
// #4000-#BFFF go to the host RAM too); D4 = 1: D2..D0 bank offset of the mapping (+0..+7).
// NextReg (select #243B, data #253B): #12 visible bank (16 KB banks, default 8), #13 shadow bank (11), #14
// transparent colour (RRRGGGBB, #E3), #16 / #17 scroll X / Y, #18 clip window (x1, x2, y1, y2 in turn, inclusive,
// default 0 255 0 191), #1C D0 = clip index 0, #40 palette index, #41 colour RRRGGGBB (9th bit = B1 | B0), #44
// 9-bit colour (two writes: RRRGGGBB, then D0 = B0), #43 D6..D4 palette written (001 Layer 2 first, 101 second,
// others ignored), D2 Layer 2 palette shown, D7 no index increment; #69 D7 = visible (as #123B D1); #70 D3..D0
// palette offset (added to the high nibble; the resolution bits are ignored: 256x192 only). /RESET: defaults, the
// palettes back to RRRGGGBB.
// The mapped write takes the byte at the end of /WR (mw_end, ea, ed): the host ROM may drive the bus until the card
// blocks it (rom_blk: zx_core drives BUS_NROMOE = 1 while /MREQ and /WR are low at #0000-#3FFF).
// Memory: bank k at SDRAM {1, k[6:0], offset 13..0}. 720x576: every host line (at T 0) the line is fetched for the
// output (one host line later, as the line buffer); 1024x768 (full): on every line request of the output (f_go,
// paper line f_y into half f_half, with full1024). A paper line of a shown layer = 32 bursts of 8 bytes, every byte
// through the palette; the output buffer gets {transparent, R G B 4 bits} at {half, 1, x} (through a small FIFO:
// fb_rdy); transparent: the colour is #14, or outside the clip window; other lines (or the layer off) are filled
// transparent.
module layer2 #(
	parameter PAPER_V = 80
) (
	input  wire        clk,
	input  wire        rst,          // host /RESET
	input  wire        en,           // OSD on, not 1024x768, host locked
	input  wire        io_we,        // OUT (pulse), address wa, data wd
	input  wire        mw_end,       // memory write ended (pulse), address ea, data ed
	input  wire [15:0] ea,
	input  wire [7:0]  ed,
	input  wire [15:0] wa,
	input  wire [7:0]  wd,
	output wire        wmap_on,      // write mapping on (the ROM block may be used)
	input  wire        t_tick,
	input  wire [8:0]  hpos,
	input  wire [8:0]  line,
	input  wire        full,         // 1024x768: lines on the requests of the output
	input  wire        f_go,
	input  wire [7:0]  f_y,
	input  wire        f_half,
	input  wire        fb_rdy,       // the buffer FIFO takes 3 more writes
	// SDRAM write of a mapped host write
	output reg         sw = 1'b0,
	output reg  [21:0] sw_addr = 22'd0,
	output reg  [7:0]  sw_data = 8'd0,
	// SDRAM burst read (8 bytes, the first in [7:0]); hold b_addr until b_done
	output reg         b_rd = 1'b0,
	output reg  [21:0] b_addr = 22'd0,
	input  wire        b_done,
	input  wire [63:0] b_data,
	// output line buffer
	output reg         fb_we = 1'b0,
	output reg  [9:0]  fb_addr = 10'd0,
	output reg  [12:0] fb_data = 13'd0,
	output wire        shown,
	output wire        vis_o,        // visible by the program (whatever en)
	output reg  [15:0] late = 16'd0
);

// ---------------------------------------------------------------- registers
reg wmap = 1'b0, vis = 1'b0, shadow = 1'b0;
reg [1:0] seg = 2'd0;
reg [2:0] boff = 3'd0;
reg [7:0] nsel = 8'd0;
reg [6:0] nr12 = 7'd8, nr13 = 7'd11;
reg [7:0] nr14 = 8'hE3, nr16 = 8'd0, nr17 = 8'd0, nr43 = 8'd0, pidx = 8'd0, hold44 = 8'd0;
reg [7:0] cx1 = 8'd0, cx2 = 8'd255, cy1 = 8'd0, cy2 = 8'd191;
reg [1:0] ci = 2'd0;
reg [3:0] poff = 4'd0;
reg ph44 = 1'b0;
assign shown = vis && en;
assign vis_o = vis;
assign wmap_on = wmap;

// palette RAM: 2 x 256 x 9 ({R3 G3 B3}); written by NextReg or by the reset fill
reg [8:0] pal [0:511];
reg pw = 1'b0;
reg [8:0] pw_a = 9'd0, pw_d = 9'd0;
reg [9:0] init = 10'd0;                       // init[9] = 0: filling entry init[8:0]
always @(posedge clk) if (pw) pal[pw_a] <= pw_d;

wire pal_sel_ok = (nr43[6:4] == 3'b001) || (nr43[6:4] == 3'b101);
wire [1:0] ms = (seg == 2'd3) ? ea[15:14] : seg;
wire map_hit = wmap && ((seg == 2'd3) ? (ea[15:14] != 2'd3) : (ea[15:14] == 2'd0));
wire [6:0] mbank = (shadow ? nr13 : nr12) + {4'd0, boff} + {5'd0, ms};

always @(posedge clk) begin
	sw <= 1'b0;
	pw <= 1'b0;
	if (rst) begin
		wmap <= 1'b0; vis <= 1'b0; shadow <= 1'b0; seg <= 2'd0; boff <= 3'd0; nsel <= 8'd0;
		nr12 <= 7'd8; nr13 <= 7'd11; nr14 <= 8'hE3; nr16 <= 8'd0; nr17 <= 8'd0; nr43 <= 8'd0; pidx <= 8'd0;
		cx1 <= 8'd0; cx2 <= 8'd255; cy1 <= 8'd0; cy2 <= 8'd191; ci <= 2'd0; poff <= 4'd0; ph44 <= 1'b0;
		init <= 10'd0;
	end else if (!init[9]) begin
		pw <= 1'b1; pw_a <= init[8:0]; pw_d <= {init[7:0], init[1] | init[0]};
		init <= init + 10'd1;
	end else if (mw_end) begin
		if (map_hit) begin sw <= 1'b1; sw_addr <= {1'b1, mbank, ea[13:0]}; sw_data <= ed; end
	end else if (io_we) begin
		if (wa == 16'h123B) begin
			if (wd[4]) boff <= wd[2:0];
			else begin wmap <= wd[0]; vis <= wd[1]; shadow <= wd[3]; seg <= wd[7:6]; end
		end
		if (wa == 16'h243B) nsel <= wd;
		if (wa == 16'h253B)
			case (nsel)
				8'h12: nr12 <= wd[6:0];
				8'h13: nr13 <= wd[6:0];
				8'h14: nr14 <= wd;
				8'h16: nr16 <= wd;
				8'h17: nr17 <= wd;
				8'h18: begin
					case (ci) 2'd0: cx1 <= wd; 2'd1: cx2 <= wd; 2'd2: cy1 <= wd; default: cy2 <= wd; endcase
					ci <= ci + 2'd1;
				end
				8'h1C: if (wd[0]) ci <= 2'd0;
				8'h40: begin pidx <= wd; ph44 <= 1'b0; end
				8'h41: begin
					pw <= pal_sel_ok; pw_a <= {nr43[6], pidx}; pw_d <= {wd, wd[1] | wd[0]};
					if (!nr43[7]) pidx <= pidx + 8'd1;
					ph44 <= 1'b0;
				end
				8'h43: begin nr43 <= wd; ph44 <= 1'b0; end
				8'h44: if (!ph44) begin hold44 <= wd; ph44 <= 1'b1; end
				       else begin
						pw <= pal_sel_ok; pw_a <= {nr43[6], pidx}; pw_d <= {hold44, wd[0]};
						if (!nr43[7]) pidx <= pidx + 8'd1;
						ph44 <= 1'b0;
				       end
				8'h69: vis <= wd[7];
				8'h70: poff <= wd[3:0];
				default: ;
			endcase
	end
end

// ---------------------------------------------------------------- line fetch
// y = line - PAPER_V; source line (y + scroll Y) mod 192 of the shown bank; source x s -> output x s - scroll X
wire [8:0] yl = full ? {1'b0, f_y} : line - PAPER_V;
wire paper_l = full || ((line >= PAPER_V) && (line < PAPER_V + 192));
wire lstart = full ? f_go : (t_tick && hpos == 9'd0);
wire [8:0] yt = {1'b0, yl[7:0]} + {1'b0, nr17};
wire [8:0] ys = (yt >= 9'd384) ? yt - 9'd384 : (yt >= 9'd192) ? yt - 9'd192 : yt;
reg act = 1'b0, fill = 1'b0, half = 1'b0, yin = 1'b0;
reg [5:0] ysrc = 6'd0;
reg [6:0] lbank = 7'd0;
reg [5:0] kq = 6'd0;                          // bursts received
reg [63:0] bq = 64'd0;
reg [3:0] bn = 4'd0;                          // bytes of bq left to look up
reg [7:0] sx = 8'd0;                          // source x of the byte looked up
reg [8:0] fx = 9'd0;                          // fill counter
reg busy_b = 1'b0;
// look-up pipeline: stage 1 = palette read issued, stage 2 = colour
reg s1 = 1'b0;
reg [7:0] s1x = 8'd0;
reg [8:0] prd = 9'd0;
always @(posedge clk) prd <= pal[{nr43[2], bq[7:0] + {poff, 4'd0}}];
wire [7:0] dx1 = s1x - nr16;
wire cl_x = (dx1 >= cx1) && (dx1 <= cx2);
always @(posedge clk) begin
	fb_we <= 1'b0;
	s1 <= 1'b0;
	if (lstart) begin
		if (act || fill) late <= late + 16'd1;
		half <= full ? f_half : line[0];
		yin <= (yl[7:0] >= cy1) && (yl[7:0] <= cy2);
		ysrc <= ys[5:0];
		lbank <= nr12 + {5'd0, ys[7:6]};
		kq <= 6'd0; bn <= 4'd0; fx <= 9'd0;
		act <= shown && paper_l && init[9];
		fill <= !(shown && paper_l && init[9]);
	end else if (fill) begin
		if (fb_rdy) begin
		fb_we <= 1'b1; fb_addr <= {half, 1'b1, fx[7:0]}; fb_data <= 13'h1000;
		fx <= fx + 9'd1;
		if (fx == 9'd255) fill <= 1'b0;
		end
	end else if (act) begin
		// requests: the next burst when the 8 bytes of the last one are looked up
		if (!busy_b && !b_rd && kq != 6'd32 && bn == 4'd0) begin
			b_rd <= 1'b1; b_addr <= {1'b1, lbank, ysrc, kq[4:0], 3'd0}; busy_b <= 1'b1;
		end else b_rd <= 1'b0;
		if (b_done) begin
			busy_b <= 1'b0; bq <= b_data; bn <= 4'd8; sx <= {kq[4:0], 3'd0}; kq <= kq + 6'd1;
		end else if (bn != 4'd0 && fb_rdy) begin
			// the palette read of bq[7:0] is under way this clock (prd next clock)
			s1 <= 1'b1; s1x <= sx;
			sx <= sx + 8'd1; bq <= {8'd0, bq[63:8]}; bn <= bn - 4'd1;
		end
		if (kq == 6'd32 && bn == 4'd0 && !s1) act <= 1'b0;
	end
	if (s1) begin
		fb_we <= 1'b1;
		fb_addr <= {half, 1'b1, dx1};
		fb_data <= {prd[8:1] == nr14 || !cl_x || !yin,
			prd[8:6], prd[8], prd[5:3], prd[5], prd[2:0], prd[2]};
	end
end

endmodule
