// Ф0 bus diagnostics, clk_sys (108 MHz, ~31 samples per 3.5 MHz CLK period).
// Counts BUS_CLK rising edges between frame starts (falling /INT; Pentagon 3.5 MHz: exactly 71680) three ways:
//   raw:  2-FF synchronisers, an edge = one sample differs from the previous one (Ф0: low bits were off);
//   rise: CLK and /INT through a glitch filter (a new level after FILT equal samples in a row: ringing shorter
//         than FILT / 108 MHz is ignored); /INT is looked at on the filtered CLK rises (as the Z80 does), so the
//         frame start is tied to a host T state;
//   fall: the same, but /INT is looked at on the filtered CLK falls (mid T state: safe if the host changes /INT
//         near a CLK rise); the frame starts on the next CLK rise.
// Over a window of 64 frames the min / max of each count are kept and then latched to the outputs (stable for
// the next 64 frames), upd toggles. int_len = /INT low time in T states (fall variant).
module zxbus_probe #(
	parameter ALIVE_BITS = 23,         // ~78 ms at 108 MHz without an edge = dead
	parameter FILT = 4
) (
	input  wire        clk,
	input  wire        bus_clk,        // async
	input  wire        bus_nint,       // async
	output reg  [19:0] raw_min = 0,
	output reg  [19:0] raw_max = 0,
	output reg  [19:0] rise_min = 0,
	output reg  [19:0] rise_max = 0,
	output reg  [19:0] fall_min = 0,
	output reg  [19:0] fall_max = 0,
	output reg  [19:0] int_len = 0,
	output reg         upd = 1'b0,
	output reg         int_tick = 1'b0, // toggles on every frame start (fall variant)
	output wire        clk_alive,
	output wire        int_alive
);

// ---------------------------------------------------------------- sampling, filter
reg [2:0] clk_s = 3'b000;
reg [2:0] int_s = 3'b111;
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
wire raw_rise   = (clk_s[2:1] == 2'b01);
wire raw_start  = (int_s[2:1] == 2'b10);
wire clk_rise   = clk_f & ~clk_f_d;
wire clk_fall   = ~clk_f & clk_f_d;

// /INT on CLK rises
reg int_r = 1'b1;
always @(posedge clk) if (clk_rise) int_r <= int_f;
wire rise_start = clk_rise & ~int_f & int_r;

// /INT on CLK falls, acted upon at the next rise
reg int_fl = 1'b1, int_fl_r = 1'b1;
always @(posedge clk) begin
	if (clk_fall) int_fl <= int_f;
	if (clk_rise) int_fl_r <= int_fl;
end
wire fall_start = clk_rise & ~int_fl & int_fl_r;
wire fall_end   = clk_rise & int_fl & ~int_fl_r;

// ---------------------------------------------------------------- alive
reg [ALIVE_BITS-1:0] clk_idle = {ALIVE_BITS{1'b1}};
reg [ALIVE_BITS-1:0] int_idle = {ALIVE_BITS{1'b1}};
assign clk_alive = ~clk_idle[ALIVE_BITS-1];
assign int_alive = ~int_idle[ALIVE_BITS-1];
always @(posedge clk) begin
	if (clk_rise) clk_idle <= 0;
	else if (!clk_idle[ALIVE_BITS-1]) clk_idle <= clk_idle + 1'b1;
	if (fall_start) int_idle <= 0;
	else if (!int_idle[ALIVE_BITS-1]) int_idle <= int_idle + 1'b1;
end

// ---------------------------------------------------------------- counts
// raw: the edge at the INT sample belongs to the old frame; rise / fall: the start edge is T state 1 of the new one
reg [19:0] raw_cnt = 0, rise_cnt = 0, fall_cnt = 0, len_cnt = 0;
reg [19:0] rmin = 20'hFFFFF, rmax = 0, smin = 20'hFFFFF, smax = 0, fmin = 20'hFFFFF, fmax = 0;
reg [5:0] win = 0;
reg in_int = 1'b0;
wire [19:0] raw_now = raw_cnt + raw_rise;
wire last = fall_start && (win == 6'd63);   // the window ends on a frame start of the fall variant

always @(posedge clk) begin
	if (raw_start) begin
		raw_cnt <= 0;
		if (raw_now < rmin) rmin <= raw_now;
		if (raw_now > rmax) rmax <= raw_now;
	end else if (raw_rise && raw_cnt != 20'hFFFFF)
		raw_cnt <= raw_cnt + 20'd1;

	if (rise_start) begin
		rise_cnt <= 20'd1;
		if (rise_cnt < smin) smin <= rise_cnt;
		if (rise_cnt > smax) smax <= rise_cnt;
	end else if (clk_rise && rise_cnt != 20'hFFFFF)
		rise_cnt <= rise_cnt + 20'd1;

	if (fall_start) begin
		fall_cnt <= 20'd1;
		int_tick <= ~int_tick;
		win <= win + 6'd1;
		if (fall_cnt < fmin) fmin <= fall_cnt;
		if (fall_cnt > fmax) fmax <= fall_cnt;
	end else if (clk_rise && fall_cnt != 20'hFFFFF)
		fall_cnt <= fall_cnt + 20'd1;

	if (fall_start) begin
		in_int <= 1'b1;
		len_cnt <= 20'd1;
	end else if (fall_end && in_int) begin
		in_int <= 1'b0;
		int_len <= len_cnt;
	end else if (in_int && clk_rise && len_cnt != 20'hFFFFF)
		len_cnt <= len_cnt + 20'd1;

	if (last) begin
		raw_min  <= rmin;  raw_max  <= rmax;
		rise_min <= smin;  rise_max <= smax;
		fall_min <= (fall_cnt < fmin) ? fall_cnt : fmin;
		fall_max <= (fall_cnt > fmax) ? fall_cnt : fmax;
		upd <= ~upd;
		fmin <= 20'hFFFFF; fmax <= 0;
		if (!raw_start) begin rmin <= 20'hFFFFF; rmax <= 0; end
		if (!rise_start) begin smin <= 20'hFFFFF; smax <= 0; end
	end
end

endmodule
