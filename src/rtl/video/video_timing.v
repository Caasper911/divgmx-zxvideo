// 720x576p timing at 27 MHz. Line 864 pixels = 32 us = half a Pentagon line (224 T at 3.5 MHz).
// Frame 640 lines = 20.48 ms = one Pentagon frame (48.83 Hz), or the standard 625 lines (50.00 Hz).
// Counters: h 0..863, v 0..VTOTAL-1; active area h < 720, v < 576; then front porch, sync, back porch.
// The long / short frame choice is taken at the start of each frame.
module video_timing (
	input  wire        clk,
	input  wire        long_frame,   // 1: 640 lines (Pentagon), 0: 625 lines (CEA-861 576p50)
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

reg long_q = 1'b1;
wire [9:0] vtot = long_q ? 10'd640 : 10'd625;

assign frame_start = (h == 10'd0) && (v == 10'd0);

always @(posedge clk) begin
	if (h == HTOT - 1) begin
		h <= 10'd0;
		if (v == vtot - 10'd1) begin
			v <= 10'd0;
			long_q <= long_frame;
		end else
			v <= v + 10'd1;
	end else
		h <= h + 10'd1;

	// outputs registered one clock after the counters (consumers use h / v of the same clock)
	de <= (h < HACT) && (v < VACT);
	hs <= ~((h >= HACT + HFP) && (h < HACT + HFP + HSW));
	vs <= ~((v >= VACT + VFP) && (v < VACT + VFP + VSW));
end

endmodule
