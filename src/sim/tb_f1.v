// Ф1 system test (iverilog): a Pentagon host model on the ZX bus -> zx_core -> captured 720x576 frame.
// Host: CLK 3.5 MHz + 50 ppm (genlock has to follow), ringing glitches on some CLK rises (as on the board),
// /INT low for 32 T from T 0 (changes 20 ns after a CLK rise), Z80-like memory / IO write cycles.
// Frame 0: border 7, Timex port #FF = +mode=N (0 standard, 1 screen 1, 2 hicolour, 6 hires 512, ink colour 3 in
// D5..D3 for hires), both halves of page 5 (#4000-#5AFF, #6000-#7AFF) filled with patterns (a model copy kept).
// Frame 1: border 2 from line 50 T 100, border 5 from line 290 T 60. The output frame showing host frame 1 is
// written to out/f1_m<N>.ppm and checked: every paper pixel (expected from the model copy, independent of the
// RTL), border colours, positions of the two border changes, genlock errors. +lock: genlock only, 8 frames.
`timescale 1ns/1ps
module tb_f1;

integer errors = 0;

reg clk_sys = 0, clk_pix = 0;
always #4.6296 clk_sys = ~clk_sys;       // 108 MHz
initial begin #1; forever #18.5185 clk_pix = ~clk_pix; end   // 27 MHz

// ---------------------------------------------------------------- host
reg bus_clk = 0;
always #142.850 bus_clk = ~bus_clk;      // 3.5 MHz + 50 ppm
reg glitch = 0;
wire bus_clk_pin = bus_clk ^ glitch;
reg bus_nint = 1;
reg [15:0] A = 16'h0000;
reg [7:0] D = 8'hFF;
reg nmreq = 1, niorq = 1, nwr = 1, nm1 = 1, nreset = 1;

localparam TTOT = 71680;
integer tb_t = TTOT - 200, tb_frame = -1, edges = 0;
always @(posedge bus_clk) begin
	tb_t = (tb_t == TTOT - 1) ? 0 : tb_t + 1;
	if (tb_t == 0) tb_frame = tb_frame + 1;
	edges = edges + 1;
	#20 bus_nint = !(tb_t < 32);
end
always @(posedge bus_clk) if (edges % 37 == 0) begin #3 glitch = 1; #15 glitch = 0; end

task tick; begin @(posedge bus_clk); #1; end endtask
task wait_ft(input integer f, input integer t); begin while (!(tb_frame == f && tb_t == t)) tick; end endtask

task mem_write(input [15:0] a, input [7:0] d);
	begin
		tick; A = a;                       // T1
		@(negedge bus_clk); nmreq = 0; D = d;
		@(negedge bus_clk); nwr = 0;       // T2
		@(negedge bus_clk); nmreq = 1; nwr = 1;   // T3
	end
endtask

task io_write(input [15:0] a, input [7:0] d);
	begin
		tick; A = a;                       // T1
		tick; niorq = 0; nwr = 0; D = d;   // T2
		tick;                              // TW
		tick;                              // T3
		@(negedge bus_clk); niorq = 1; nwr = 1;
	end
endtask

// patterns: offset o of page 5 (0..#3FFF); attribute-like bytes never flash
integer mode = 0;
function [7:0] pat(input integer o);
	integer c, k;
	reg [2:0] ink;
	begin
		c = o % 32; k = o / 32;
		ink = c + k + ((o >= 16'h2000) ? 1 : 0);
		if (o >= 16'h1800 && o < 16'h1B00 || o >= 16'h3800 && o < 16'h3B00 || o >= 16'h2000 && o < 16'h3800)
			pat = {1'b0, (c >= 16) ? 1'b1 : 1'b0, 3'd7 - ink, ink};
		else
			pat = (c % 2) ? 8'hAA ^ k[7:0] : 8'h0F ^ (k[7:0] << 1);
		if (o >= 16'h2000 && o < 16'h3800 && mode != 2) pat = 8'hC3 ^ o[7:0];  // screen 1 / hires bitmap
	end
endfunction

reg [7:0] m5 [0:16383];
integer i;
initial begin
	if (!$value$plusargs("mode=%d", mode)) mode = 0;
	for (i = 0; i < 16384; i = i + 1) m5[i] = 8'h00;
	wait_ft(0, 100);
	io_write(16'h00FE, 8'd7);
	io_write(16'h7FFD, 8'h00);
	io_write(16'h00FF, mode | (mode == 6 ? 8'h18 : 8'h00));
	for (i = 0; i < 16'h1B00; i = i + 1) begin m5[i] = pat(i); mem_write(16'h4000 + i, m5[i]); end
	for (i = 16'h2000; i < 16'h3B00; i = i + 1) begin m5[i] = pat(i); mem_write(16'h4000 + i, m5[i]); end
	$display("host: screen written by T %0d of frame %0d", tb_t, tb_frame);
	wait_ft(1, 50 * 224 + 100);
	io_write(16'h00FE, 8'd2);
	wait_ft(1, 290 * 224 + 60);
	io_write(16'h00FE, 8'd5);
end

// ---------------------------------------------------------------- the card
wire [7:0] r, g, b;
wire hs, vs, de, locked;
wire [9:0] vh, vv;
zx_core u_core (.clk_sys(clk_sys), .clk_pix(clk_pix), .bus_clk(bus_clk_pin), .bus_nint(bus_nint),
	.bus_a(A), .bus_d(D), .bus_nmreq(nmreq), .bus_niorq(niorq), .bus_nwr(nwr), .bus_nm1(nm1),
	.bus_nreset(nreset), .r(r), .g(g), .b(b), .hs(hs), .vs(vs), .de(de),
	.dbg_h(vh), .dbg_v(vv), .dbg_locked(locked));

always @(posedge clk_pix) if (u_core.sync_ev)
	$display("genlock: host frame %0d, error %0d px%s", tb_frame, u_core.u_timing.e,
		(u_core.u_timing.e > 400 || u_core.u_timing.e < -400) ? " (jump)" : "");

// ---------------------------------------------------------------- capture
reg [23:0] img [0:720*576-1];
integer cap = 0, n = 0, f;
always @(posedge clk_pix) begin
	if (cap == 0 && locked && tb_frame == 1 && vv == 0 && vh == 0) cap = 1;
	if (cap == 1 && de) begin
		img[n] = {r, g, b};
		n = n + 1;
		if (n == 720 * 576) cap = 2;
	end
end

function [23:0] zx_rgb(input [3:0] c);
	reg [7:0] l;
	begin
		l = c[3] ? 8'hFF : 8'hD7;
		zx_rgb = {c[1] ? l : 8'd0, c[2] ? l : 8'd0, c[0] ? l : 8'd0};
	end
endfunction

// first x in output row y where the colour becomes c
function integer find_x(input integer y, input [23:0] c);
	integer x;
	begin
		find_x = -1;
		for (x = 719; x >= 0; x = x - 1) if (img[y * 720 + x] == c) find_x = x; else if (find_x >= 0) x = -1;
	end
endfunction

// expected colour of output paper pixel ox (0..511) on paper line ln, from the model copy
function [3:0] expect_px(input integer ln, input integer ox);
	integer col, po, bit;
	reg [7:0] pb, ab;
	reg [2:0] hc;
	begin
		col = ox / 16;
		po = (ln / 64) * 2048 + (ln % 8) * 256 + ((ln / 8) % 8) * 32 + col;
		if (mode == 6) begin
			hc = 3'd3;
			pb = (ox % 16 < 8) ? m5[po] : m5[16'h2000 + po];
			expect_px = pb[7 - ox % 8] ? {1'b1, hc} : {1'b1, ~hc};
		end else begin
			bit = 7 - (ox / 2) % 8;
			case (mode)
				1: begin pb = m5[16'h2000 + po]; ab = m5[16'h3800 + (ln / 8) * 32 + col]; end
				2: begin pb = m5[po]; ab = m5[16'h2000 + po]; end
				default: begin pb = m5[po]; ab = m5[16'h1800 + (ln / 8) * 32 + col]; end
			endcase
			expect_px = pb[bit] ? {ab[6], ab[2:0]} : {ab[6], ab[5:3]};
		end
	end
endfunction

integer x, y, ox, ln, bad;
reg [3:0] ce;
initial if (!$test$plusargs("lock")) begin
	wait (cap == 2);
	f = $fopen(mode == 0 ? "out/f1_m0.ppm" : mode == 1 ? "out/f1_m1.ppm" : mode == 2 ? "out/f1_m2.ppm" : "out/f1_m6.ppm", "w");
	$fwrite(f, "P3\n720 576\n255\n");
	for (i = 0; i < 720 * 576; i = i + 1) $fwrite(f, "%0d %0d %0d\n", img[i][23:16], img[i][15:8], img[i][7:0]);
	$fclose(f);

	// paper: host line 80 + ln -> output rows 2 (48 + ln), +1; output paper x 104 + ox
	bad = 0;
	for (ln = 0; ln < 192; ln = ln + 1)
		for (ox = 0; ox < 512; ox = ox + 1) begin
			ce = expect_px(ln, ox);
			for (y = 0; y < 2; y = y + 1)
				if (img[(2 * (48 + ln) + y) * 720 + 104 + ox] != zx_rgb(ce)) begin
					if (bad < 5) $display("paper mismatch: line %0d x %0d got %h want %h", ln, ox,
						img[(2 * (48 + ln) + y) * 720 + 104 + ox], zx_rgb(ce));
					bad = bad + 1;
				end
		end
	if (bad) begin errors = errors + 1; $display("FAIL: %0d paper pixels wrong", bad); end
	else $display("paper (mode %0d): all 512x192 output pixels right", mode);

	// border colours (host line L -> output row 2 (L - 32))
	if (img[2 * (40 - 32) * 720 + 10] != zx_rgb(4'd7)) begin errors = errors + 1; $display("FAIL: border line 40 not white"); end
	if (img[2 * (60 - 32) * 720 + 10] != zx_rgb(4'd2)) begin errors = errors + 1; $display("FAIL: border line 60 not red"); end
	if (img[2 * (280 - 32) * 720 + 700] != zx_rgb(4'd2)) begin errors = errors + 1; $display("FAIL: border line 280 not red"); end
	if (img[2 * (300 - 32) * 720 + 10] != zx_rgb(4'd5)) begin errors = errors + 1; $display("FAIL: border line 300 not cyan"); end
	// the border changes: OUT at T 100 / 60, /WR falls at T + 1; x = 4 (T - 42)
	x = find_x(2 * (50 - 32), zx_rgb(4'd2));
	$display("border change line 50 (OUT cycle from T 100): x %0d = T %0d", x, x / 4 + 42);
	if (x < 4 * (100 + 1 - 42) || x > 4 * (100 + 4 - 42)) begin errors = errors + 1; $display("FAIL: border change line 50"); end
	x = find_x(2 * (290 - 32), zx_rgb(4'd5));
	$display("border change line 290 (OUT cycle from T 60): x %0d = T %0d", x, x / 4 + 42);
	if (x < 4 * (60 + 1 - 42) || x > 4 * (60 + 4 - 42)) begin errors = errors + 1; $display("FAIL: border change line 290"); end
	if (img[2 * (50 - 32) * 720 + 100] != zx_rgb(4'd7)) begin errors = errors + 1; $display("FAIL: line 50 start not white"); end

	if (errors == 0) $display("PASS"); else $display("FAILED: %0d", errors);
	$finish;
end

// +lock: genlock only, 8 host frames (errors printed by the monitor above), then stop
initial if ($test$plusargs("lock")) begin
	wait (tb_frame == 8);
	$display("lock run done");
	$finish;
end

initial if (!$test$plusargs("lock")) begin #60_000_000; $display("FAIL: timeout (cap %0d, locked %0d, frame %0d)", cap, locked, tb_frame); $finish; end

endmodule
