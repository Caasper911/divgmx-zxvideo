// 1024x768 timing at 54 MHz for 16 colours full screen. Line 1280 pixels (23.7 us), frame 864 lines =
// 1 105 920 clocks = 20.48 ms = one Pentagon frame (48.83 Hz). Active h < 1024, v < 768; sync negative.
// Genlock as video_timing: sync_ev should come at (TARGET_H, TARGET_V); |error| > JUMP: the counters jump, else
// line ADJ_LINE of the next frame is made error pixels longer (clamped to +-ADJ_MAX).
module video_timing_xga #(
	parameter TARGET_H = 0,
	parameter TARGET_V = 0,
	parameter ADJ_LINE = 800,
	parameter ADJ_MAX = 100,
	parameter JUMP = 600
) (
	input  wire        clk,
	input  wire        sync_ev,
	output reg  [10:0] h = 11'd0,
	output reg  [9:0]  v = 10'd0,
	output reg         hs = 1'b1,
	output reg         vs = 1'b1,
	output reg         de = 1'b0
);

localparam HACT = 1024, HFP = 24, HSW = 136, HBP = 96;   // 1280
localparam VACT = 768,  VFP = 3,  VSW = 6,   VBP = 87;   // 864
localparam HTOT = HACT + HFP + HSW + HBP;
localparam VTOT = VACT + VFP + VSW + VBP;
localparam FTOT = HTOT * VTOT;

wire [20:0] pos = v * HTOT + h;
wire signed [21:0] e_raw = $signed({1'b0, pos}) - $signed(TARGET_V * HTOT + TARGET_H);
wire signed [21:0] e = (e_raw > FTOT / 2) ? e_raw - FTOT : (e_raw < -FTOT / 2) ? e_raw + FTOT : e_raw;

reg signed [10:0] adj = 11'sd0;
wire signed [12:0] htot_now = (v == ADJ_LINE) ? HTOT + adj : HTOT;

always @(posedge clk) begin
	if (sync_ev && (e > JUMP || e < -JUMP)) begin
		h <= TARGET_H + 1;
		v <= TARGET_V;
		adj <= 11'sd0;
	end else begin
		if (sync_ev)
			adj <= (e > ADJ_MAX) ? ADJ_MAX : (e < -ADJ_MAX) ? -ADJ_MAX : e[10:0];
		if ({2'b00, h} == htot_now - 1) begin
			h <= 11'd0;
			if (v == ADJ_LINE && !sync_ev) adj <= 11'sd0;
			v <= (v == VTOT - 1) ? 10'd0 : v + 10'd1;
		end else
			h <= h + 11'd1;
	end
	de <= (h < HACT) && (v < VACT);
	hs <= ~((h >= HACT + HFP) && (h < HACT + HFP + HSW));
	vs <= ~((v >= VACT + VFP) && (v < VACT + VFP + VSW));
end

endmodule
