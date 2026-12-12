// 720x576p timing at 27 MHz. Line 864 pixels = 32 us = half a Pentagon line (224 T at 3.5 MHz).
// Frame 640 lines = 20.48 ms = one Pentagon frame (48.83 Hz), or the standard 625 lines (50.00 Hz).
// Counters: h 0..863, v 0..VTOTAL-1; active area h < 720, v < 576; then front porch, sync, back porch.
// The long / short frame choice is taken at the start of each frame.
//
// Genlock: sync_ev (one clk pulse per host frame, at a fixed host position) should come when the counters are
// at (TARGET_H, TARGET_V). The error e = position - target (in pixels, wrapped to +-half a frame):
// |e| > JUMP: the counters are set to the target (one broken frame); else line ADJ_LINE (vertical blanking) of
// the next frame is made e pixels longer (clamped to +-ADJ_MAX), so the output follows the host's crystal.
module video_timing #(
	parameter TARGET_H = 0,
	parameter TARGET_V = 0,
	parameter ADJ_LINE = 600,
	parameter ADJ_MAX = 100,
	parameter JUMP = 400
) (
	input  wire        clk,
	input  wire        long_frame,   // 1: 640 lines (Pentagon), 0: 625 lines (CEA-861 576p50)
	input  wire        sync_ev,
	output reg  [9:0]  h = 10'd0,
	output reg  [9:0]  v = 10'd0,
	output reg         hs = 1'b1,    // active low
	output reg         vs = 1'b1,    // active low
	output reg         de = 1'b0,
	output wire        frame_start   // one clock at h = 0, v = 0
);

localparam HACT = 720, HFP = 12, HSW = 64, HBP = 68;   // 864
localparam VACT = 576, VFP = 5,  VSW = 5;               // back porch 39 (625) or 54 (640)
localparam HTOT = HACT + HFP + HSW + HBP;
localparam FTOT = HTOT * 640;

reg long_q = 1'b1;
wire [9:0] vtot = long_q ? 10'd640 : 10'd625;

assign frame_start = (h == 10'd0) && (v == 10'd0);

// position relative to the target, wrapped (long frames only: genlock runs with 640 lines)
wire [19:0] pos = v * HTOT + h;
wire signed [20:0] e_raw = $signed({1'b0, pos}) - $signed(TARGET_V * HTOT + TARGET_H);
wire signed [20:0] e = (e_raw > FTOT / 2) ? e_raw - FTOT : (e_raw < -FTOT / 2) ? e_raw + FTOT : e_raw;

reg signed [10:0] adj = 11'sd0;
wire signed [11:0] htot_now = (v == ADJ_LINE) ? HTOT + adj : HTOT;

always @(posedge clk) begin
	if (sync_ev && (e > JUMP || e < -JUMP)) begin
		h <= TARGET_H + 1;
		v <= TARGET_V;
		long_q <= 1'b1;
		adj <= 11'sd0;
	end else begin
		if (sync_ev)
			adj <= (e > ADJ_MAX) ? ADJ_MAX : (e < -ADJ_MAX) ? -ADJ_MAX : e[10:0];
		if ({2'b00, h} == htot_now - 1) begin
			h <= 10'd0;
			if (v == ADJ_LINE && !sync_ev) adj <= 11'sd0;
			if (v == vtot - 10'd1) begin
				v <= 10'd0;
				long_q <= long_frame;
			end else
				v <= v + 10'd1;
		end else
			h <= h + 10'd1;
	end

	// outputs registered one clock after the counters (consumers use h / v of the same clock)
	de <= (h < HACT) && (v < VACT);
	hs <= ~((h >= HACT + HFP) && (h < HACT + HFP + HSW));
	vs <= ~((v >= VACT + VFP) && (v < VACT + VFP + VSW));
end

endmodule
