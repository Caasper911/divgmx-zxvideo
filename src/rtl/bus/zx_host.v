// Host time base (clk_sys 108 MHz): the T state of the Pentagon frame, from the bus CLK.
// CLK and /INT pass a glitch filter (new level after FILT equal samples: the board's CLK rings, Ф0б);
// /INT is looked at on the filtered CLK falls (it changes near a CLK rise), a frame start = the CLK rise after
// the first fall that sees /INT low. The counter free-runs modulo the frame (224 x 320 = 71680 T); a frame start
// within ±WIN T of the expected position is jitter and ignored, else the counter is set (resync).
// t_tick: one clk_sys pulse per host T state; hpos / line hold that T state during the pulse.
module zx_host #(
	parameter FILT = 4,
	parameter WIN = 8,
	parameter HTOT = 224,
	parameter VTOT = 320
) (
	input  wire       clk,
	input  wire       bus_clk,    // async
	input  wire       bus_nint,   // async
	output reg        t_tick = 1'b0,
	output reg  [8:0] hpos = 9'd0,   // 0..HTOT-1
	output reg  [8:0] line = 9'd0,   // 0..VTOT-1
	output reg        locked = 1'b0,
	output reg        frame_tick = 1'b0  // one pulse at T 0 of every frame (with t_tick)
);

reg [2:0] clk_s = 3'b000, int_s = 3'b111;
reg [FILT-1:0] clk_h = 0, int_h = {FILT{1'b1}};
reg clk_f = 1'b0, int_f = 1'b1, clk_f_d = 1'b0;
always @(posedge clk) begin
	clk_s <= {clk_s[1:0], bus_clk};
	int_s <= {int_s[1:0], bus_nint};
	clk_h <= {clk_h[FILT-2:0], clk_s[1]};
	int_h <= {int_h[FILT-2:0], int_s[1]};
	if (&clk_h) clk_f <= 1'b1; else if (~|clk_h) clk_f <= 1'b0;
	if (&int_h) int_f <= 1'b1; else if (~|int_h) int_f <= 1'b0;
	clk_f_d <= clk_f;
end
wire clk_rise = clk_f & ~clk_f_d;
wire clk_fall = ~clk_f & clk_f_d;

reg int_fl = 1'b1, int_fl_r = 1'b1;
always @(posedge clk) begin
	if (clk_fall) int_fl <= int_f;
	if (clk_rise) int_fl_r <= int_fl;
end
wire start = clk_rise & ~int_fl & int_fl_r;

localparam TTOT = HTOT * VTOT;
reg [16:0] t = 17'd0;
wire [16:0] t_next = (t == TTOT - 1) ? 17'd0 : t + 17'd1;
wire in_win = (t_next <= WIN) || (t_next >= TTOT - WIN);
reg [1:0] frames_wo_int = 2'd0;

always @(posedge clk) begin
	t_tick <= clk_rise;
	frame_tick <= 1'b0;
	if (clk_rise) begin
		if (start && !(locked && in_win)) begin
			t <= 17'd0; hpos <= 9'd0; line <= 9'd0;
			frame_tick <= 1'b1;
		end else begin
			t <= t_next;
			if (hpos == HTOT - 1) begin
				hpos <= 9'd0;
				line <= (line == VTOT - 1) ? 9'd0 : line + 9'd1;
			end else
				hpos <= hpos + 9'd1;
			if (t_next == 17'd0) frame_tick <= 1'b1;
		end
		if (start) begin
			locked <= 1'b1;
			frames_wo_int <= 2'd0;
		end else if (t_next == 17'd0) begin
			if (frames_wo_int == 2'd2) locked <= 1'b0;
			else frames_wo_int <= frames_wo_int + 2'd1;
		end
	end
	// CLK stopped: no ticks, the frame counter does not run; INT absence is counted in frames of T states
end

endmodule
