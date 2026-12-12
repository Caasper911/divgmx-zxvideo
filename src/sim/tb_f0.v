// Ф0 unit tests (iverilog): video_timing, tmds_encoder, zxbus_probe.
`timescale 1ns/1ps
module tb_f0;

integer errors = 0;
task fail(input [8*64-1:0] msg); begin errors = errors + 1; $display("FAIL: %0s", msg); end endtask

// ------------------------------------------------------------ video_timing
reg clk_pix = 0;
always #18.518 clk_pix = ~clk_pix;   // 27 MHz
reg long_frame = 1;
wire [9:0] h, v; wire hs, vs, de, fs;
video_timing u_t (.clk(clk_pix), .long_frame(long_frame), .sync_ev(1'b0), .h(h), .v(v), .hs(hs), .vs(vs), .de(de), .frame_start(fs));

integer clocks, de_cnt, hs_cnt, vs_lines, line_de, max_line_de, hs_w, hs_w_max;
reg hs_d = 1, vs_d = 1;
task measure_frame(output integer c, output integer d, output integer hp, output integer vl, output integer lmax,
                   output integer hw);
	begin
		@(posedge clk_pix); while (!fs) @(posedge clk_pix);
		c = 1; d = 0; hp = 0; vl = 0; lmax = 0; line_de = 0; hw = 0; hs_w = 0;
		@(posedge clk_pix);
		while (!fs) begin
			c = c + 1;
			if (de) begin d = d + 1; line_de = line_de + 1; end
			else begin if (line_de > lmax) lmax = line_de; line_de = 0; end
			if (!hs) hs_w = hs_w + 1;
			if (hs && !hs_d) begin hp = hp + 1; if (hs_w > hw) hw = hs_w; hs_w = 0; if (!vs) vl = vl + 1; end
			hs_d = hs;
			@(posedge clk_pix);
		end
	end
endtask

// ------------------------------------------------------------ tmds_encoder: decode + disparity
reg clk_e = 0;
always #5 clk_e = ~clk_e;
reg [7:0] ed = 0; reg [1:0] ec = 0; reg ede = 1;
wire [9:0] eq;
tmds_encoder u_e (.clk(clk_e), .d(ed), .c(ec), .de(ede), .q(eq));

function [7:0] tmds_dec(input [9:0] q);
	reg [7:0] w; integer i;
	begin
		w = q[9] ? ~q[7:0] : q[7:0];
		tmds_dec[0] = w[0];
		for (i = 1; i < 8; i = i + 1) tmds_dec[i] = q[8] ? (w[i] ^ w[i-1]) : ~(w[i] ^ w[i-1]);
	end
endfunction

// ------------------------------------------------------------ zxbus_probe
reg clk_sys = 0;
always #4.6296 clk_sys = ~clk_sys;   // 108 MHz
reg bus_clk = 0, bus_nint = 1, bus_run = 0, glitch = 0;
always #142.857 if (bus_run) bus_clk = ~bus_clk;   // 3.5 MHz
wire bus_clk_pin = bus_clk ^ glitch;                // ringing: short pulses after an edge
wire [19:0] p_rmin, p_rmax, p_smin, p_smax, p_fmin, p_fmax, p_len; wire pupd, ptick, palive_c, palive_i;
zxbus_probe #(.ALIVE_BITS(16)) u_p (.clk(clk_sys), .bus_clk(bus_clk_pin), .bus_nint(bus_nint),
	.raw_min(p_rmin), .raw_max(p_rmax), .rise_min(p_smin), .rise_max(p_smax),
	.fall_min(p_fmin), .fall_max(p_fmax), .int_len(p_len),
	.upd(pupd), .int_tick(ptick), .clk_alive(palive_c), .int_alive(palive_i));

// a 15 ns glitch 3 ns after some rising edges (every 37th)
integer edges = 0;
always @(posedge bus_clk) if (bus_run) begin
	edges = edges + 1;
	if (edges % 37 == 0) begin #3 glitch = 1; #15 glitch = 0; end
end

integer n, k, disp, ones;
localparam FRAME_T = 300;    // short "frame" for the test (real Pentagon: 71680); period = FRAME_T + 32

initial begin
	// ---- timing, long frame
	measure_frame(clocks, de_cnt, hs_cnt, vs_lines, max_line_de, hs_w_max);
	measure_frame(clocks, de_cnt, hs_cnt, vs_lines, max_line_de, hs_w_max);
	$display("640: clocks %0d de %0d hs %0d vs lines %0d line de %0d hs width %0d", clocks, de_cnt, hs_cnt, vs_lines, max_line_de, hs_w_max);
	if (clocks != 864 * 640) fail("640: frame length");
	if (de_cnt != 720 * 576) fail("640: active pixels");
	if (hs_cnt != 640) fail("640: hsync count");
	if (vs_lines != 5) fail("640: vsync lines");
	if (max_line_de != 720) fail("640: active line");
	if (hs_w_max != 64) fail("640: hsync width");
	// ---- short frame (switch takes effect at the next frame start)
	long_frame = 0;
	measure_frame(clocks, de_cnt, hs_cnt, vs_lines, max_line_de, hs_w_max);
	measure_frame(clocks, de_cnt, hs_cnt, vs_lines, max_line_de, hs_w_max);
	$display("625: clocks %0d de %0d hs %0d vs lines %0d", clocks, de_cnt, hs_cnt, vs_lines);
	if (clocks != 864 * 625) fail("625: frame length");
	if (de_cnt != 720 * 576) fail("625: active pixels");
	if (vs_lines != 5) fail("625: vsync lines");

	// ---- TMDS: every value, then random; decode and running disparity
	// exact check: one value per clock, compare with a one-clock lag
	disp = 0;
	for (n = 0; n < 4096; n = n + 1) begin
		ed = (n < 256) ? n : $random;
		@(posedge clk_e); #1;
		if (tmds_dec(eq) !== ed) begin fail("tmds decode"); n = 4096; end
		ones = 0; for (k = 0; k < 10; k = k + 1) ones = ones + eq[k];
		disp = disp + ones * 2 - 10;
		if (disp > 20 || disp < -20) begin fail("tmds disparity"); n = 4096; end
	end
	$display("tmds: final disparity %0d", disp);
	ede = 0; ec = 2'b00; @(posedge clk_e); #1; if (eq !== 10'b1101010100) fail("tmds ctrl 00");
	ec = 2'b11; @(posedge clk_e); #1; if (eq !== 10'b1010101011) fail("tmds ctrl 11");

	// ---- probe: dead at start, then CLK + INT every FRAME_T + 32 clocks; two windows of 64 INTs
	if (palive_c || palive_i) fail("probe: alive without a bus");
	bus_run = 1;
	repeat (140) begin
		repeat (FRAME_T) @(posedge bus_clk);
		#20 bus_nint = 0; repeat (32) @(posedge bus_clk); #20 bus_nint = 1;   // INT changes ~20 ns after a CLK rise
	end
	#1000;
	$display("probe: raw %0d..%0d INT-on-rise %0d..%0d INT-on-fall %0d..%0d int %0d alive clk %0d int %0d",
		p_rmin, p_rmax, p_smin, p_smax, p_fmin, p_fmax, p_len, palive_c, palive_i);
	if (p_fmin != FRAME_T + 32 || p_fmax != FRAME_T + 32) fail("probe: INT-on-fall count");
	if (p_len != 32) fail("probe: int length");
	if (p_rmax <= FRAME_T + 32) fail("probe: raw count should see the glitches");
	if (!palive_c || !palive_i) fail("probe: alive");

	if (errors == 0) $display("PASS");
	else $display("FAILED: %0d", errors);
	$finish;
end

endmodule
