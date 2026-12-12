// Ф1 system test (iverilog): a Pentagon host model on the ZX bus -> zx_core -> captured 720x576 frame.
// Host: CLK 3.5 MHz + 50 ppm (genlock has to follow), ringing glitches on some CLK rises (as on the board),
// /INT low for 32 T from T 0 (changes 20 ns after a CLK rise), Z80-like memory / IO write cycles.
// Frame 0: border 7, Timex port #FF = +mode=N (0 standard, 1 screen 1, 2 hicolour, 6 hires 512, ink colour 3 in
// D5..D3 for hires; 16: #EFF7 = 1, 16 colours), both halves of page 5 (#4000-#5AFF, #6000-#7AFF) and for 16 colours
// page 4 (through #C000, #7FFD = 4) filled with patterns (model copies kept), into frame 1.
// Frame 2: border 2 from line 50 T 100, border 5 from line 290 T 60. The output frame showing host frame 2 is
// written to out/f1_m<N>.ppm and checked (SDRAM: behavioural model, no late bytes, no lost writes): every paper pixel (expected from the model copy, independent of the
// RTL), border colours, positions of the two border changes, genlock errors. +lock: genlock only, 8 frames.
// Settings: modes 1 2 6 run with Timex on and the palette off; modes 0 and 16 with the palette on, Timex off, and
// write the palette (#xxFF, the entry of the border colour) in frame 0: entries 7, 1 and 9 (bright border through
// #F6; paper colours), entry 2
// in frame CAP before the border turns red (checked from the change on), and an #xxFF write in TR-DOS (M1 fetch
// from #3Dxx with ROM 48), which has to be ignored. Expected colours come from a palette model.
`timescale 1ns/1ps
module tb_f1;

integer errors = 0;

// clocks in exact ratios (as from one PLL): 108 / 54 / 27 MHz, rising edges aligned
reg clk_sys = 0, clk_pix = 0, clk_sdr = 0;
initial begin #4.630; forever begin clk_sys = 1; #4.630; clk_sys = 0; #4.630; end end
initial begin #4.630; forever begin clk_sdr = 1; #9.260; clk_sdr = 0; #9.260; end end
initial begin #4.630; forever begin clk_pix = 1; #18.520; clk_pix = 0; #18.520; end end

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

task m1_fetch(input [15:0] a);
	begin
		tick; A = a; nm1 = 0;              // T1
		@(negedge bus_clk); nmreq = 0;
		tick;                              // T2
		@(posedge bus_clk); #1 nmreq = 1; nm1 = 1;   // T3: refresh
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
reg opt_pal = 0, opt_timex = 0;
reg [11:0] tpal [0:15];         // palette model {R, G, B}
// #xxFF write giving the palette entry the colour c (data ~{R: D1 D6 A9 A14, G: D4 D7 A12 A15, B: D0 D5 A8 A13})
task pal_write(input [11:0] c);
	reg [11:0] n;
	begin
		n = ~c;
		io_write({n[4], n[8], n[0], n[5], 1'b0, 1'b1, n[9], n[1], 8'hFF},
			{n[6], n[10], n[2], n[7], 1'b0, 1'b0, n[11], n[3]});
	end
endtask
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
reg [7:0] m4 [0:16383];
localparam CAP = 2;    // host frame shown in the captured output frame
integer i;
initial begin
	if (!$value$plusargs("mode=%d", mode)) mode = 0;
	opt_timex = (mode == 1 || mode == 2 || mode == 6);
	opt_pal = !opt_timex;
	for (i = 0; i < 16; i = i + 1)
		tpal[i] = {i[1] ? (i[3] ? 4'd15 : 4'd10) : 4'd0, i[2] ? (i[3] ? 4'd15 : 4'd10) : 4'd0,
			i[0] ? (i[3] ? 4'd15 : 4'd10) : 4'd0};
	for (i = 0; i < 16384; i = i + 1) begin m5[i] = 8'h00; m4[i] = 8'hEE; end
	wait_ft(0, 100);
	io_write(16'h00FE, 8'd7);
	io_write(16'h7FFD, 8'h00);
	if (mode == 16) io_write(16'hEFF7, 8'h01);
	else if (opt_timex) io_write(16'h00FF, mode | (mode == 6 ? 8'h18 : 8'h00));
	if (opt_pal) begin
		pal_write(12'h3C9); tpal[7] = 12'h3C9;            // border 7 on the output
		io_write(16'h00FE, 8'd1);
		pal_write(12'hE52); tpal[1] = 12'hE52;
		io_write(16'h00F6, 8'd1);                          // bright border 1 = entry 9
		pal_write(12'h1D8); tpal[9] = 12'h1D8;
		io_write(16'h7FFD, 8'h10);                         // ROM 48, TR-DOS entry, #xxFF ignored, back
		m1_fetch(16'h3D2F);
		pal_write(12'h000);
		m1_fetch(16'h8000);
		io_write(16'h7FFD, 8'h00);
		io_write(16'h00FE, 8'd7);
	end
	for (i = 0; i < 16'h1B00; i = i + 1) begin m5[i] = pat(i); mem_write(16'h4000 + i, m5[i]); end
	for (i = 16'h2000; i < 16'h3B00; i = i + 1) begin m5[i] = pat(i); mem_write(16'h4000 + i, m5[i]); end
	if (mode == 16) begin
		io_write(16'h7FFD, 8'h04);
		for (i = 0; i < 16'h1800; i = i + 1) begin m4[i] = 8'h5A ^ i[7:0] ^ i[12:5]; mem_write(16'hC000 + i, m4[i]); end
		for (i = 16'h2000; i < 16'h3800; i = i + 1) begin m4[i] = 8'h96 ^ i[7:0] ^ i[11:4]; mem_write(16'hC000 + i, m4[i]); end
		io_write(16'h7FFD, 8'h00);
	end
	$display("host: screen written by T %0d of frame %0d", tb_t, tb_frame);
	if (opt_pal) begin
		wait_ft(CAP, 50 * 224 + 20);
		io_write(16'h00FE, 8'd2);
		pal_write(12'h7AF);                                // border 2: entry 2 from T ~31 on
		io_write(16'h00FE, 8'd7);
	end
	wait_ft(CAP, 50 * 224 + 100);
	io_write(16'h00FE, 8'd2);
	if (opt_pal) tpal[2] = 12'h7AF;
	wait_ft(CAP, 290 * 224 + 60);
	io_write(16'h00FE, 8'd5);
end

// ---------------------------------------------------------------- the card
wire [7:0] r, g, b;
wire hs, vs, de, locked;
wire [9:0] vh, vv;
wire [7:0] dram_dq;
wire [12:0] dram_a;
wire [1:0] dram_ba;
wire dram_dqm, dram_nras, dram_ncas, dram_nwe;
sdram_model u_sdram (.clk(clk_sdr), .dq(dram_dq), .a(dram_a), .ba(dram_ba), .dqm(dram_dqm), .nras(dram_nras),
	.ncas(dram_ncas), .nwe(dram_nwe));
zx_core #(.SDRAM_INIT(800)) u_core (.clk_sys(clk_sys), .clk_pix(clk_pix), .clk_sdr(clk_sdr),
	.dram_dq(dram_dq), .dram_a(dram_a), .dram_ba(dram_ba), .dram_dqm(dram_dqm), .dram_nras(dram_nras),
	.dram_ncas(dram_ncas), .dram_nwe(dram_nwe), .bus_clk(bus_clk_pin), .bus_nint(bus_nint),
	.bus_a(A), .bus_d(D), .bus_nmreq(nmreq), .bus_niorq(niorq), .bus_nwr(nwr), .bus_nm1(nm1),
	.bus_nreset(nreset), .opt_pal(opt_pal), .opt_timex(opt_timex), .r(r), .g(g), .b(b), .hs(hs), .vs(vs), .de(de),
	.dbg_h(vh), .dbg_v(vv), .dbg_locked(locked));

always @(posedge clk_pix) if (u_core.sync_ev)
	$display("genlock: host frame %0d, error %0d px%s", tb_frame, u_core.u_timing.e,
		(u_core.u_timing.e > 400 || u_core.u_timing.e < -400) ? " (jump)" : "");

// ---------------------------------------------------------------- capture
reg [23:0] img [0:720*576-1];
integer cap = 0, n = 0, f;
always @(posedge clk_pix) begin
	if (cap == 0 && locked && tb_frame == CAP && vv == 0 && vh == 0) cap = 1;
	if (cap == 1 && de) begin
		img[n] = {r, g, b};
		n = n + 1;
		if (n == 720 * 576) cap = 2;
	end
end

function [23:0] zx_rgb(input [3:0] c);
	reg [11:0] p;
	begin
		p = tpal[c];
		zx_rgb = {p[11:8], p[11:8], p[7:4], p[7:4], p[3:0], p[3:0]};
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
		if (mode == 16) begin
			case ((ox / 2) % 8)
				0, 1: pb = m4[po];
				2, 3: pb = m5[po];
				4, 5: pb = m4[16'h2000 + po];
				default: pb = m5[16'h2000 + po];
			endcase
			expect_px = ((ox / 2) % 2) ? {pb[7], pb[5:3]} : {pb[6], pb[2:0]};
		end else if (mode == 6) begin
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
reg dos_seen = 0;
always @(posedge clk_sys) if (u_core.dos) dos_seen = 1;
reg [3:0] ce;
initial if (!$test$plusargs("lock")) begin
	wait (cap == 2);
	f = $fopen(mode == 0 ? "out/f1_m0.ppm" : mode == 1 ? "out/f1_m1.ppm" : mode == 2 ? "out/f1_m2.ppm" :
		mode == 6 ? "out/f1_m6.ppm" : "out/f1_m16.ppm", "w");
	$fwrite(f, "P3\n720 576\n255\n");
	for (i = 0; i < 720 * 576; i = i + 1) $fwrite(f, "%0d %0d %0d\n", img[i][23:16], img[i][15:8], img[i][7:0]);
	$fclose(f);

	// paper: host line 80 + ln -> output rows 2 (48 + ln), +1; output paper x 104 + ox
	bad = 0;
	for (ln = 0; ln < 192; ln = ln + 1)
		for (ox = 0; ox < 512; ox = ox + 1) begin
			ce = expect_px(ln, ox);
			for (y = 0; y < 2; y = y + 1)
				if (img[(2 * (48 + ln) + y) * 720 + 104 + ox] !== zx_rgb(ce)) begin
					if (bad < 5) $display("paper mismatch: line %0d x %0d got %h want %h", ln, ox,
						img[(2 * (48 + ln) + y) * 720 + 104 + ox], zx_rgb(ce));
					bad = bad + 1;
				end
		end
	if (bad) begin errors = errors + 1; $display("FAIL: %0d paper pixels wrong", bad); end
	else $display("paper (mode %0d): all 512x192 output pixels right", mode);

	// border colours (host line L -> output row 2 (L - 32))
	if (img[2 * (40 - 32) * 720 + 10] !== zx_rgb(4'd7)) begin errors = errors + 1; $display("FAIL: border line 40 not white"); end
	if (img[2 * (60 - 32) * 720 + 10] !== zx_rgb(4'd2)) begin errors = errors + 1; $display("FAIL: border line 60 not red"); end
	if (img[2 * (280 - 32) * 720 + 700] !== zx_rgb(4'd2)) begin errors = errors + 1; $display("FAIL: border line 280 not red"); end
	if (img[2 * (300 - 32) * 720 + 10] !== zx_rgb(4'd5)) begin errors = errors + 1; $display("FAIL: border line 300 not cyan"); end
	// the border changes: OUT at T 100 / 60, /WR falls at T + 1; x = 4 (T - 42)
	x = find_x(2 * (50 - 32), zx_rgb(4'd2));
	$display("border change line 50 (OUT cycle from T 100): x %0d = T %0d", x, x / 4 + 42);
	if (x < 4 * (100 + 1 - 42) || x > 4 * (100 + 4 - 42)) begin errors = errors + 1; $display("FAIL: border change line 50"); end
	x = find_x(2 * (290 - 32), zx_rgb(4'd5));
	$display("border change line 290 (OUT cycle from T 60): x %0d = T %0d", x, x / 4 + 42);
	if (x < 4 * (60 + 1 - 42) || x > 4 * (60 + 4 - 42)) begin errors = errors + 1; $display("FAIL: border change line 290"); end
	if (img[2 * (50 - 32) * 720 + 100] !== zx_rgb(4'd7)) begin errors = errors + 1; $display("FAIL: line 50 start not white"); end

	if (opt_pal) begin
		$display("palette: 7 = %h, 1 = %h, 2 = %h, TR-DOS seen %0d", u_core.u_pal.pal[7], u_core.u_pal.pal[1],
			u_core.u_pal.pal[2], dos_seen);
		if (u_core.u_pal.pal[7] !== 12'h3C9 || u_core.u_pal.pal[1] !== 12'hE52 || u_core.u_pal.pal[2] !== 12'h7AF ||
			u_core.u_pal.pal[9] !== 12'h1D8 ||
			!dos_seen) begin errors = errors + 1; $display("FAIL: palette entries / TR-DOS"); end
	end
	$display("sdram: %0d reads, %0d writes, %0d refreshes, max refresh gap %0.0f ns, late groups %0d, lost writes %0d",
		u_sdram.reads, u_sdram.writes, u_sdram.refs, u_sdram.max_gap, u_core.sd_late, u_core.sd_overflow);
	if (u_sdram.errors) begin errors = errors + 1; $display("FAIL: sdram protocol"); end
	if (u_core.sd_late != 0) begin errors = errors + 1; $display("FAIL: SDRAM bytes late"); end
	if (u_core.sd_overflow) begin errors = errors + 1; $display("FAIL: shadow writes lost"); end
	if (u_sdram.max_gap > 7800.0) begin errors = errors + 1; $display("FAIL: refresh gap"); end
	if (errors == 0) $display("PASS"); else $display("FAILED: %0d", errors);
	$finish;
end

// +lock: genlock only, 8 host frames (errors printed by the monitor above), then stop
initial if ($test$plusargs("lock")) begin
	wait (tb_frame == 8);
	$display("lock run done");
	$finish;
end

initial if (!$test$plusargs("lock")) begin #90_000_000; $display("FAIL: timeout (cap %0d, locked %0d, frame %0d)", cap, locked, tb_frame); $finish; end

endmodule
