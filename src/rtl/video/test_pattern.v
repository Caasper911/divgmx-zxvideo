// Ф0 test picture for 720x576:
// - white 1-pixel frame on the edges of the active area (shows the monitor's crop);
// - grey outline of the future ZX paper (512x384 at 104, 96) with the 8 ZX colours as bars
//   (upper half normal, lower half bright);
// - bus diagnostics: 7 rows at y 490 + 12 * k (9 high) of 20 squares, MSB first (white 1, grey 0), a colour
//   marker left of each row; CLK count between INTs over 64 frames (Pentagon 71680 = 0001 0001 1000 0000 0000):
//   0 raw min (dark red), 1 raw max (red), 2 INT-on-rise min (dark green), 3 max (green),
//   4 INT-on-fall min (dark blue), 5 max (blue); 6 /INT length in T states (white marker). Row 0 continues
//   with: INT blink (every 25 INTs), CLK alive, INT alive (green yes / red no), frame mode (white 640, dark 625).
// Inputs h / v are the counters of video_timing; the output is registered (aligned with its de / hs / vs).
module test_pattern (
	input  wire        clk,
	input  wire [9:0]  h,
	input  wire [9:0]  v,
	input  wire [19:0] row0,
	input  wire [19:0] row1,
	input  wire [19:0] row2,
	input  wire [19:0] row3,
	input  wire [19:0] row4,
	input  wire [19:0] row5,
	input  wire [19:0] row6,
	input  wire        int_blink,
	input  wire        clk_alive,
	input  wire        int_alive,
	input  wire        long_frame,
	output reg  [7:0]  r = 8'd0,
	output reg  [7:0]  g = 8'd0,
	output reg  [7:0]  b = 8'd0
);

localparam PX = 104, PY = 96, PW = 512, PH = 384;
localparam DY = 490, DX = 104, DP = 24, DW = 20, MX = 76;

wire edge_px = (h == 10'd0) || (h == 10'd719) || (v == 10'd0) || (v == 10'd575);

wire in_paper = (h >= PX) && (h < PX + PW) && (v >= PY) && (v < PY + PH);
wire paper_outline = ((h == PX - 1) || (h == PX + PW)) && (v >= PY - 1) && (v <= PY + PH) ||
                     ((v == PY - 1) || (v == PY + PH)) && (h >= PX - 1) && (h <= PX + PW);
wire [9:0] hp = h - PX;
wire [2:0] bar = hp[8:6];                 // 64-pixel bars, ZX colour order: 0 black .. 7 white
wire bright = (v >= PY + PH / 2);

// diagnostics rows: row k at DY + 12 k, 9 lines; square n (0..23) at DX + n * DP, DW wide
wire [9:0] dy = v - DY;
wire [3:0] row_n = dy / 12;               // constant divisor
wire [2:0] row = row_n[2:0];
wire in_drow = (v >= DY) && (row_n < 4'd7) && (dy - row_n * 12 < 9);
wire [9:0] dx = h - DX;
wire [4:0] sq = dx / DP;                  // constant divisor: synthesises to logic, fine at 27 MHz
wire [4:0] sx = dx - sq * DP;
wire in_sq = in_drow && (h >= DX) && (sq < (row == 3'd0 ? 5'd24 : 5'd20)) && (sx < DW);
wire in_mark = in_drow && (h >= MX) && (h < MX + 12);
reg [19:0] rv;
always @* case (row)
	3'd0: rv = row0;
	3'd1: rv = row1;
	3'd2: rv = row2;
	3'd3: rv = row3;
	3'd4: rv = row4;
	3'd5: rv = row5;
	default: rv = row6;
endcase

reg [7:0] cr, cg, cb;
always @* begin
	cr = 8'd0; cg = 8'd0; cb = 8'd0;
	if (edge_px) begin
		cr = 8'hFF; cg = 8'hFF; cb = 8'hFF;
	end else if (in_paper) begin
		cb = bar[0] ? (bright ? 8'hFF : 8'hD7) : 8'd0;
		cr = bar[1] ? (bright ? 8'hFF : 8'hD7) : 8'd0;
		cg = bar[2] ? (bright ? 8'hFF : 8'hD7) : 8'd0;
	end else if (paper_outline) begin
		cr = 8'h80; cg = 8'h80; cb = 8'h80;
	end else if (in_mark) begin
		case (row)
			3'd0: cr = 8'h80;
			3'd1: cr = 8'hFF;
			3'd2: cg = 8'h80;
			3'd3: cg = 8'hFF;
			3'd4: cb = 8'h80;
			3'd5: cb = 8'hFF;
			default: begin cr = 8'hFF; cg = 8'hFF; cb = 8'hFF; end
		endcase
	end else if (in_sq) begin
		if (sq < 5'd20) begin
			if (rv[5'd19 - sq]) begin cr = 8'hFF; cg = 8'hFF; cb = 8'hFF; end
			else begin cr = 8'h30; cg = 8'h30; cb = 8'h30; end
		end else case (sq)
			5'd20: if (int_blink) begin cr = 8'hFF; cg = 8'hFF; end else cb = 8'hFF;
			5'd21: if (clk_alive) cg = 8'hFF; else cr = 8'hFF;
			5'd22: if (int_alive) cg = 8'hFF; else cr = 8'hFF;
			default: if (long_frame) begin cr = 8'hFF; cg = 8'hFF; cb = 8'hFF; end
			         else begin cr = 8'h10; cg = 8'h10; cb = 8'h10; end
		endcase
	end
end

always @(posedge clk) begin
	r <= cr; g <= cg; b <= cb;
end

endmodule
