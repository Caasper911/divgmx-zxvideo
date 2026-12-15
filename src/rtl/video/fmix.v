// Noflic by frame mixing (clk_sys): every point of the standard screen / Timex / multicolour and the border is shown
// as the mean of this frame and the last one (gigascreen, flicker effects, border too).
// Frame buffer in the SDRAM at BASE + {line, x}: one byte a host T state of the visible window (x = hpos - VIS_H0,
// 0..187): {entry of point 0, entry of point 1}, 4 bits each (Pentagon palette index). Every host line L (from
// its T 0, while on): 24 burst reads of line L + 1 of the last frame into the prefetch half of buf, then 24 burst
// writes of line L - 1 of this frame (rendered into the other half of buf). The renderer reads the byte of the
// last frame and writes this frame's byte at every T state; mix = the prefetch of this line was complete at its
// start (a line whose bursts came late is not mixed: SDRAM port c has the lowest priority).
// buf (one M9K, 1024 x 8): {0, line[0], x} the last frame (prefetch), {1, line[0], x} this frame.
// Detection (nmode Auto): on when
//   A: #7FFD D3 changed at least 6 times in the last 8 frames (counted between the host lines 160 of two frames,
//      away from INT where the screen is switched: jitter around INT does not matter), or
//   B: the picture flickers: per band of 32 host lines a 12-bit signature of the bytes; a band flickers in a frame
//      if its signature equals the one of two frames ago and differs from the last one (A B A B); on when some
//      band flickered in at least 6 of the last 8 frames (static pictures, FLASH, motion, 25 fps double buffering:
//      not);
// off after OFF_FR frames without A or B. nmode On: always on; Off: never. The renderer mixes from the frame after
// the one in which writing started (mix_en), so the buffer holds the last frame.
module fmix #(
	parameter VIS_H0 = 36,
	parameter VTOT = 320,
	parameter [21:0] BASE = 22'h100000,
	parameter OFF_FR = 25
) (
	input  wire        clk,
	input  wire        t_tick,
	input  wire [8:0]  hpos,
	input  wire [8:0]  line,
	input  wire        frame_tick,
	input  wire        locked,
	input  wire [1:0]  nmode,        // 0 Auto, 1 On, 2 Off
	input  wire        scr,          // #7FFD D3
	input  wire [7:0]  cur,          // the renderer's two points of this T state (with t_tick)
	output wire [7:0]  prev,         // the same T state of the last frame (valid the clock after t_tick)
	output reg         mix = 1'b0,   // mix this line
	output reg         on = 1'b0,    // noflic detected / forced (the frame buffer is written)
	// SDRAM burst port (sdram_port c)
	output reg         c_rd = 1'b0,
	output reg         c_we = 1'b0,
	output reg  [21:0] c_addr = 22'd0,
	output reg  [63:0] c_wdata = 64'd0,
	input  wire        c_done,
	input  wire [63:0] c_data,
	output reg  [15:0] late = 16'd0  // lines whose bursts were not done in time
);

wire vis = (hpos >= VIS_H0) && (hpos < 9'd224);
wire [8:0] hx9 = hpos - VIS_H0;
wire [7:0] hx = hx9[7:0];

// ---------------------------------------------------------------- buffer
reg [7:0] buf_m [0:1023];
reg [9:0] sd_ra = 10'd0;
wire [9:0] ra = t_tick ? {1'b0, line[0], hx} : sd_ra;   // the renderer first
reg [7:0] bq = 8'd0;
always @(posedge clk) bq <= buf_m[ra];
assign prev = bq;

reg tw = 1'b0, tw_par = 1'b0;
reg [7:0] tw_x = 8'd0, tw_d = 8'd0;
always @(posedge clk) begin
	tw <= t_tick && vis;
	if (t_tick) begin tw_par <= line[0]; tw_x <= hx; tw_d <= cur; end
end
reg sd_w = 1'b0;
reg [9:0] sd_wa = 10'd0;
reg [7:0] sd_wd = 8'd0;
wire bw = tw || sd_w;
wire [9:0] bwa = tw ? {1'b1, tw_par, tw_x} : sd_wa;
wire [7:0] bwd = tw ? tw_d : sd_wd;
always @(posedge clk) if (bw) buf_m[bwa] <= bwd;

// ---------------------------------------------------------------- line jobs
localparam S_IDLE = 3'd0, S_RQ = 3'd1, S_RW = 3'd2, S_RPUT = 3'd3, S_WA = 3'd4, S_WB = 3'd5, S_WRQ = 3'd6,
           S_WW = 3'd7;
reg [2:0] st = S_IDLE;
reg nl = 1'b0, pf_done = 1'b0, mix_en = 1'b0;
reg [8:0] nl_rl = 9'd0, nl_wl = 9'd0, rl = 9'd0, wl = 9'd0;
reg [5:0] k = 6'd0;                                  // burst: 0..23 reads, 24..47 writes
reg [2:0] i = 3'd0;
reg [63:0] dbuf = 64'd0;
wire [4:0] kw = k[4:0] - 5'd24;                      // write burst number (k 24..47)
wire lstart = t_tick && hpos == 9'd0;

always @(posedge clk) begin
	c_rd <= 1'b0;
	sd_w <= 1'b0;
	if (lstart) begin
		nl <= 1'b1;
		nl_rl <= (line == VTOT - 1) ? 9'd0 : line + 9'd1;
		nl_wl <= (line == 9'd0) ? VTOT - 1 : line - 9'd1;
		mix <= pf_done && mix_en;
		if (on && mix_en && !pf_done) late <= late + 16'd1;
	end
	case (st)
		S_IDLE: if (nl && !lstart) begin
			nl <= 1'b0; pf_done <= 1'b0; rl <= nl_rl; wl <= nl_wl; k <= 6'd0;
			if (on) st <= S_RQ;
		end
		S_RQ: if (nl) st <= S_IDLE;
		else begin
			c_rd <= 1'b1; c_we <= 1'b0; c_addr <= BASE | {5'd0, rl, k[4:0], 3'b000};
			st <= S_RW;
		end
		S_RW: if (c_done) begin dbuf <= c_data; i <= 3'd0; st <= S_RPUT; end
		S_RPUT: if (!t_tick) begin                   // the renderer writes buf at the clock after t_tick
			sd_w <= 1'b1; sd_wa <= {1'b0, rl[0], k[4:0], i}; sd_wd <= dbuf[7:0];
			dbuf <= {8'd0, dbuf[63:8]};
			i <= i + 3'd1;
			if (i == 3'd7) begin
				k <= k + 6'd1;
				if (k == 6'd23) begin
					pf_done <= 1'b1;
					sd_ra <= {1'b1, wl[0], 5'd0, 3'd0};
					st <= S_WA;
				end else st <= S_RQ;
			end
		end
		// gather 8 bytes of this frame's line wl: address in sd_ra, read at a clock without t_tick, taken next
		S_WA: if (nl && i == 3'd0) begin late <= late + 16'd1; st <= S_IDLE; end
		else if (!t_tick) st <= S_WB;
		S_WB: begin
			dbuf <= {bq, dbuf[63:8]};
			i <= i + 3'd1;
			sd_ra <= {1'b1, wl[0], kw, i + 3'd1};
			st <= (i == 3'd7) ? S_WRQ : S_WA;
		end
		S_WRQ: begin
			c_rd <= 1'b1; c_we <= 1'b1; c_addr <= BASE | {5'd0, wl, kw, 3'b000}; c_wdata <= dbuf;
			st <= S_WW;
		end
		default: if (c_done) begin                   // S_WW
			k <= k + 6'd1;
			sd_ra <= {1'b1, wl[0], kw + 5'd1, 3'd0};
			st <= (k == 6'd47) ? S_IDLE : S_WA;
		end
	endcase
end

// ---------------------------------------------------------------- detection
// A: #7FFD D3 changes per frame window (host line 160 to line 160), 0..3, the last 8 windows
reg scr_d = 1'b0;
reg [1:0] ca = 2'd0;
reg [15:0] ha = 16'd0;
wire mid = t_tick && hpos == 9'd0 && line == 9'd160;
always @(posedge clk) begin
	scr_d <= scr;
	if (mid) begin
		ha <= {ha[13:0], ca};
		ca <= (scr != scr_d) ? 2'd1 : 2'd0;
	end else if (scr != scr_d && ca != 2'd3) ca <= ca + 2'd1;
end
wire [4:0] sum_a = ha[1:0] + ha[3:2] + ha[5:4] + ha[7:6] + ha[9:8] + ha[11:10] + ha[13:12] + ha[15:14];
wire hit_a = (sum_a >= 5'd6);

// B: band signatures; the bands come in order 0..9 every frame, so the signatures of the last two frames are kept
// in two shift registers of 10 (the head is the band being closed)
reg [11:0] h = 12'd0;
// (registers: no block RAM for these shift registers, none is left)
(* altera_attribute = "-name AUTO_SHIFT_REGISTER_RECOGNITION OFF" *) reg [119:0] h1 = 120'd0;
(* altera_attribute = "-name AUTO_SHIFT_REGISTER_RECOGNITION OFF" *) reg [119:0] h2 = 120'd0;
reg fl_any = 1'b0;
reg [7:0] hb = 8'd0;
wire bclose = t_tick && hpos == 9'd0 && line[4:0] == 5'd0;
wire flick = (h == h2[11:0]) && (h != h1[11:0]);
always @(posedge clk) begin
	if (bclose) begin
		h <= 12'd0;
		h1 <= {h, h1[119:12]};
		h2 <= {h1[11:0], h2[119:12]};
		if (frame_tick) begin
			hb <= {hb[6:0], fl_any || flick};
			fl_any <= 1'b0;
		end else if (flick) fl_any <= 1'b1;
	end else if (tw)                                 // the byte latched at t_tick (tw_d), the clock after
		h <= {h[10:0], h[11]} ^ {4'd0, tw_d};
end
wire [3:0] pc_b = hb[0] + hb[1] + hb[2] + hb[3] + hb[4] + hb[5] + hb[6] + hb[7];
wire hit_b = (pc_b >= 4'd6);

reg [4:0] offc = 5'd0;
wire on_next = (nmode == 2'd1) ? 1'b1 : (nmode != 2'd0) ? 1'b0 : (hit_a || hit_b) ? 1'b1 :
	(on && offc != OFF_FR - 1);
always @(posedge clk) begin
	if (!locked) begin
		on <= 1'b0; mix_en <= 1'b0; offc <= 5'd0;
	end else if (frame_tick) begin
		on <= on_next;
		mix_en <= on && on_next;
		offc <= (hit_a || hit_b || !on) ? 5'd0 : offc + 5'd1;
	end
end

endmodule
