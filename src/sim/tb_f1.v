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
// Settings come from the SPI flash model: modes 1 2 6 preload a record with Timex, 0 and 16 a blank flash
// (defaults). +mode=100: the OSD: record with scanlines 25 %, mode 0 screen, then keys through sniffed #FE reads
// (the host scans the keyboard all the time): CS+SS+M opens the menu, 6 / 8 set shift X +2, shift Y +1,
// scanlines 50 %, Save (flash contents checked); frame A with the menu open is checked against the font and the
// text (osd_font.hex, osd_text.hex from tools/mkosd.py), then the menu is closed and frame B is checked: paper
// moved by the shifts, odd output lines at 50 %.
`timescale 1ns/1ps
module tb_f1;

integer errors = 0;

// clocks in exact ratios (as from one PLL): 108 / 54 / 27 MHz, rising edges aligned
reg clk_sys = 0, clk_pix = 0, clk_sdr = 0;
initial begin #4.630; forever begin clk_sys = 1; #4.630; clk_sys = 0; #4.630; end end
initial begin #4.630; forever begin clk_sdr = 1; #9.260; clk_sdr = 0; #9.260; end end
// clk_pix: 27 MHz, 54 MHz while the card asks for 16C 1024x768 (the top's clock switch)
initial begin #4.630; forever begin clk_pix = 1; #(u_core.full ? 9.260 : 18.520); clk_pix = 0; #(u_core.full ? 9.260 : 18.520); end end

// ---------------------------------------------------------------- host
reg bus_clk = 0;
always #142.850 bus_clk = ~bus_clk;      // 3.5 MHz + 50 ppm
reg glitch = 0;
wire bus_clk_pin = bus_clk ^ glitch;
reg bus_nint = 1;
reg [15:0] A = 16'h0000;
reg [7:0] D = 8'hFF;
reg nmreq = 1, niorq = 1, nwr = 1, nrd = 1, nm1 = 1, nreset = 1, nnmi = 1;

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

// a write of a /BUSRQ copier (doomzx fast mode): address and data at the CLK rise, /MREQ and /WR low at its fall,
// high at the next fall (/WR low 1 T)
task mem_write_fast(input [15:0] a, input [7:0] d);
	begin
		tick; A = a; D = d;
		@(negedge bus_clk); nmreq = 0; nwr = 0;
		@(negedge bus_clk); nmreq = 1; nwr = 1;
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

// keyboard of the host model: tkb[r * 5 + b] = 1 pressed; an IN of #FE answers the rows selected by A15..A8
reg [39:0] tkb = 40'd0;
function [7:0] kresp(input [7:0] rows);
	integer r;
	begin
		kresp = 8'hFF;
		for (r = 0; r < 8; r = r + 1) if (!rows[r]) kresp[4:0] = kresp[4:0] & ~tkb[r * 5 +: 5];
	end
endfunction
task io_read(input [15:0] a);
	begin
		tick; A = a;                       // T1
		tick; niorq = 0; nrd = 0; D = kresp(a[15:8]);   // T2
		tick;                              // TW
		tick;                              // T3
		@(negedge bus_clk); niorq = 1; nrd = 1; D = 8'hFF;
	end
endtask
task keyscan;
	integer r;
	begin
		for (r = 0; r < 8; r = r + 1) io_read({~(8'h01 << r), 8'hFE});
	end
endtask
task scan_ms(input real t);
	real t0;
	begin
		t0 = $realtime;
		while ($realtime - t0 < t * 1e6) keyscan;
	end
endtask
localparam [39:0] K_CS = 40'd1 << 0, K_SS = 40'd1 << 36, K_M = 40'd1 << 37, K_5 = 40'd1 << 19, K_6 = 40'd1 << 24,
	K_7 = 40'd1 << 23, K_8 = 40'd1 << 22, K_ENT = 40'd1 << 30;
task press(input [39:0] k);
	begin tkb = k; scan_ms(1.0); tkb = 0; scan_ms(1.0); end
endtask

// patterns: offset o of page 5 (0..#3FFF); attribute-like bytes never flash
integer mode = 0;
reg osd = 0;
reg opt_pal = 0, opt_timex = 0;
reg [23:0] exp_set;
reg ul = 0;                      // +mode=300: ULA+
reg fcm = 0;                     // +mode=501: FlashColor
reg r384 = 0;                    // +mode=600 / 601: 384x304 (601 with multicolour)
reg r1024 = 0;                   // +mode=700..704: 1024x768 (16C, 512 colour, 512 multicolour, 512x384 colour / mono)
reg x384 = 0;                    // 703 / 704 / 405 / 406: 512x384 (screen 7 written too)
reg x7 = 0;                      // +mode=405 / 406 / 407: 512x384 on 720x576 (colour / mono / multicolour)
reg [7:0] m6 [0:16383];
integer m1024 = 0;
reg gs = 0;                      // +mode=200: gigascreen (noflic)
integer nfm = 0;                 // +mode=201 / 202: noflic by frame flicker / off and no false start
reg l2 = 0;                      // +mode=800: Next Layer 2
integer l2x = 0;                 // +mode=705 / 706: Layer 2 on 1024x768 over the standard screen / 16C
reg [7:0] m7 [0:16383];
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
		if (o >= 16'h2000 && o < 16'h3800 && mode != 2 && mode != 500) pat = 8'hC3 ^ o[7:0];  // screen 1 / hires bitmap
	end
endfunction

reg [7:0] m5 [0:16383];
reg [7:0] m4 [0:16383];
integer CAP = 2;       // host frame shown in the captured output frame (4 for mode 407: 4 pages to write)
integer i;
initial begin
	if (!$value$plusargs("mode=%d", mode)) mode = 0;
	if (mode == 100) begin osd = 1; mode = 0; end
	if (mode == 200) begin gs = 1; mode = 0; end
	if (mode == 201 || mode == 202) begin gs = 1; nfm = mode; mode = 0; end
	if (mode == 300) begin ul = 1; mode = 0; end
	if (mode == 501) begin fcm = 1; mode = 0; end
	if (mode == 800) begin l2 = 1; mode = 0; end
	if (mode == 705 || mode == 706) begin l2 = 1; l2x = mode; mode = (mode == 706) ? 16 : 0; end
	if (mode == 600 || mode == 601) r384 = 1;
	if (mode >= 700 && mode <= 709 && mode != 705 && mode != 706) begin
		r1024 = 1; m1024 = mode;
		mode = (mode == 700) ? 16 : (mode == 702) ? 402 : (mode == 704) ? 401 : (mode == 707) ? 0 : (mode == 708) ? 2 :
			(mode == 709) ? 6 : 400;
		x384 = (m1024 == 703 || m1024 == 704);
	end
	if (mode == 407) begin CAP = 4; cap_frame = 4; end
	if (mode == 405 || mode == 406 || mode == 407) begin x7 = 1; x384 = 1; mode = (mode == 405) ? 400 : (mode == 406) ? 401 : 402; end
	opt_timex = (mode == 1 || mode == 2 || mode == 6);
	// +mode=400: 512x192 colour (#EFF7 D1, blank flash = default Colour); 401: 512x192 mono (flash record)
	opt_pal = !opt_timex;
	// settings record in the flash: Timex for 1 2 6, scanlines 25 % for the OSD test, blank for the rest
	exp_set = (l2x == 705 || m1024 == 707) ? 24'h200004 : l2x ? 24'h100004 : (m1024 == 708 || m1024 == 709) ? 24'h300005 :
		opt_timex ? 24'h000005 : osd ? 24'h002004 : (m1024 == 700) ? 24'h100004 : (m1024 == 701 || m1024 == 702) ? 24'h200004 : (m1024 == 703) ? 24'h600004 :
		(m1024 == 704) ? 24'h620004 : (x7 && (mode == 400 || mode == 402)) ? 24'h400004 : (x7 && mode == 401) ? 24'h420004 : (mode == 401) ? 24'h020004 : fcm ? 24'h080004 : 24'h000004;
	#1;
	if (opt_timex || osd || mode == 401 || fcm || r1024 || x7 || l2x) begin
		u_flash.mem[0] = 8'h5A; u_flash.mem[1] = 8'h56; u_flash.mem[2] = exp_set[7:0];
		u_flash.mem[3] = exp_set[15:8]; u_flash.mem[4] = exp_set[23:16];
		u_flash.mem[5] = exp_set[7:0] ^ exp_set[15:8] ^ exp_set[23:16] ^ 8'hA5;
	end
	for (i = 0; i < 16; i = i + 1)
		tpal[i] = {i[1] ? (i[3] ? 4'd15 : 4'd10) : 4'd0, i[2] ? (i[3] ? 4'd15 : 4'd10) : 4'd0,
			i[0] ? (i[3] ? 4'd15 : 4'd10) : 4'd0};
	for (i = 0; i < 16384; i = i + 1) begin m5[i] = 8'h00; m4[i] = 8'hEE; end
	wait_ft(0, 100);
	io_write(16'h00FE, 8'd7);
	io_write(16'h7FFD, 8'h00);
	if (mode == 16) io_write(16'hEFF7, 8'h01);
	else if (mode == 400 || mode == 401) io_write(16'hEFF7, 8'h02);
	else if (mode == 402) io_write(16'hEFF7, 8'h22);     // 512 multicolour (attributes in page 4)
	else if (mode == 500) io_write(16'hEFF7, 8'h20);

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
	if (mode == 16 || mode == 402) begin
		io_write(16'h7FFD, 8'h04);
		for (i = 0; i < 16'h1800; i = i + 1) begin m4[i] = 8'h5A ^ i[7:0] ^ i[12:5]; mem_write(16'hC000 + i, m4[i]); end
		for (i = 16'h2000; i < 16'h3800; i = i + 1) begin m4[i] = 8'h96 ^ i[7:0] ^ i[11:4]; mem_write(16'hC000 + i, m4[i]); end
		io_write(16'h7FFD, 8'h00);
	end
	if (x384) begin                                        // screen 7: points xor F0, ink / paper swapped
		io_write(16'h7FFD, 8'h07);
		for (i = 0; i < 16384; i = i + 1)
			if ((i < 16'h1B00) || (i >= 16'h2000 && i < 16'h3B00)) begin
				t8 = m5[i];
				m7[i] = ((i % 16'h2000) < 16'h1800) ? t8 ^ 8'hF0 : {t8[7:6], t8[2:0], t8[5:3]};
				mem_write(16'hC000 + i, m7[i]);
			end
		io_write(16'h7FFD, 8'h00);
	end
	if (x384 && mode == 402) begin                         // 512x384 multicolour: attributes of screen 7 in page 6
		io_write(16'h7FFD, 8'h06);
		for (i = 0; i < 16'h1800; i = i + 1) begin m6[i] = 8'h3C ^ i[7:0] ^ i[12:6]; mem_write(16'hC000 + i, m6[i]); end
		for (i = 16'h2000; i < 16'h3800; i = i + 1) begin m6[i] = 8'hC5 ^ i[7:0] ^ i[10:3]; mem_write(16'hC000 + i, m6[i]); end
		io_write(16'h7FFD, 8'h00);
	end
	$display("host: screen written by T %0d of frame %0d", tb_t, tb_frame);
	if (u_core.set !== exp_set) begin errors = errors + 1; $display("FAIL: settings %h, want %h (flash load)", u_core.set, exp_set); end
	else $display("settings loaded: %h", u_core.set);
	if (osd) osd_run;
	if (gs) gs_run;
	if (ul) ul_run;
	if (fcm) fc_run;
	if (r384) r384_run;
	if (r1024) r1024_run;
	if (l2) l2_run;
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

// ---------------------------------------------------------------- the host ROM (as the Pentagon of the user)
// selected by /MREQ at #0000-#3FFF whatever /RD: in a write it fights the Z80 on the bus (the card sees garbage)
// until the card blocks it (BUS_NROMOE = 1, the ROM lets go ~60 ns later)
wire rom_blk_d;
assign #60 rom_blk_d = u_core.rom_blk;
wire rom_drv = !nmreq && A[15:14] == 2'b00 && !rom_blk_d;
wire [7:0] Dbus = rom_drv ? (D & (8'h96 ^ A[7:0])) : D;
integer rom_blk_n = 0, rom_blk_bad = 0;
always @(posedge clk_sys) if (u_core.rom_blk) begin
	rom_blk_n = rom_blk_n + 1;
	if (nmreq || nwr || A[15:14] != 2'b00) rom_blk_bad = rom_blk_bad + 1;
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
wire spi_clk, spi_ncs, spi_mosi, spi_miso;
spi_flash_model u_flash (.sck(spi_clk), .ncs(spi_ncs), .mosi(spi_mosi), .miso(spi_miso));
zx_core #(.SDRAM_INIT(800), .MS(2160), .FULL_FR(1), .NF_OFF(6)) u_core (.clk_sys(clk_sys), .clk_pix(clk_pix), .clk_sdr(clk_sdr),
	.dram_dq(dram_dq), .dram_a(dram_a), .dram_ba(dram_ba), .dram_dqm(dram_dqm), .dram_nras(dram_nras),
	.dram_ncas(dram_ncas), .dram_nwe(dram_nwe), .bus_clk(bus_clk_pin), .bus_nint(bus_nint),
	.bus_a(A), .bus_d(Dbus), .bus_nmreq(nmreq), .bus_niorq(niorq), .bus_nwr(nwr), .bus_nrd(nrd), .bus_nm1(nm1),
	.bus_nreset(nreset), .bus_nnmi(nnmi), .spi_clk(spi_clk), .spi_ncs(spi_ncs), .spi_mosi(spi_mosi), .spi_miso(spi_miso), .r(r), .g(g), .b(b), .hs(hs), .vs(vs), .de(de),
	.dbg_h(vh), .dbg_v(vv), .dbg_locked(locked));

always @(posedge clk_pix) if (u_core.sync_ev)
	$display("genlock: host frame %0d, error %0d px%s", tb_frame, u_core.u_timing.e,
		(u_core.u_timing.e > 400 || u_core.u_timing.e < -400) ? " (jump)" : "");

// ---------------------------------------------------------------- capture
reg [23:0] img [0:720*576-1];
integer cap = 0, n = 0, f, cap_frame = 2;
always @(posedge clk_pix) begin
	if (cap == 0 && locked && tb_frame == cap_frame && vv == 0 && vh == 0) begin cap = 1; n = 0; end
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
		if (mode == 400 || mode == 401 || mode == 402) begin
			// 512: 16 points a cell, the first 8 from #0000 / attribute #1800, the next 8 from #2000 / #3800
			pb = (ox % 16 < 8) ? m5[po] : m5[16'h2000 + po];
			ab = (ox % 16 < 8) ? m5[16'h1800 + (ln / 8) * 32 + col] : m5[16'h3800 + (ln / 8) * 32 + col];
			if (mode == 402) ab = (ox % 16 < 8) ? m4[po] : m4[16'h2000 + po];   // 8x1 attributes from page 4
			if (mode == 401) expect_px = pb[7 - ox % 8] ? 4'd7 : 4'd0;
			else expect_px = pb[7 - ox % 8] ? {ab[6], ab[2:0]} : {ab[6], ab[5:3]};
		end else if (mode == 16) begin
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
				2, 500: begin pb = m5[po]; ab = m5[16'h2000 + po]; end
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
	#1;
	if (osd || gs || ul || fcm || r384 || r1024 || l2) cap_frame = 9999;
	wait (!osd && !gs && !ul && !fcm && !r384 && !r1024 && !l2 && cap == 2);
	f = $fopen(mode == 0 ? "out/f1_m0.ppm" : mode == 1 ? "out/f1_m1.ppm" : mode == 2 ? "out/f1_m2.ppm" :
		mode == 6 ? "out/f1_m6.ppm" : (x7 && mode == 400) ? "out/f1_m405.ppm" : (x7 && mode == 401) ? "out/f1_m406.ppm" : (x7 && mode == 402) ? "out/f1_m407.ppm" : mode == 400 ? "out/f1_m400.ppm" : mode == 401 ? "out/f1_m401.ppm" : mode == 402 ? "out/f1_m402.ppm" : mode == 500 ? "out/f1_m500.ppm" :
		"out/f1_m16.ppm", "w");
	$fwrite(f, "P3\n720 576\n255\n");
	for (i = 0; i < 720 * 576; i = i + 1) $fwrite(f, "%0d %0d %0d\n", img[i][23:16], img[i][15:8], img[i][7:0]);
	$fclose(f);

	// paper: host line 80 + ln -> output rows 2 (48 + ln), +1; output paper x 104 + ox
	bad = 0;
	for (ln = 0; ln < 192; ln = ln + 1)
		for (ox = 0; ox < 512; ox = ox + 1) begin
			for (y = 0; y < 2; y = y + 1) begin
				ce = (x7 && y == 1) ? exp7_512(ln, ox) : expect_px(ln, ox);   // 512x384: second line screen 7
				if (img[(2 * (48 + ln) + y) * 720 + 104 + ox] !== zx_rgb(ce)) begin
					if (bad < 5) $display("paper mismatch: line %0d x %0d got %h want %h", ln, ox,
						img[(2 * (48 + ln) + y) * 720 + 104 + ox], zx_rgb(ce));
					bad = bad + 1;
				end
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

// ---------------------------------------------------------------- +mode=100: the OSD
reg [7:0] ofont [0:767];
reg [7:0] otext [0:575];
initial begin $readmemh("osd_font.hex", ofont); $readmemh("osd_text.hex", otext); end
reg [63:0] tval [1:15];
function [7:0] ochar(input integer row, input integer col);
	reg [63:0] t;
	begin
		ochar = otext[row * 32 + col];
		t = 64'h2020202020202020;
		if (row >= 1 && row <= 15 && col >= 18 && col < 26) begin t = tval[row]; ochar = t[63 - 8 * (col - 18) -: 8]; end
		if (row == 16 && col >= 8 && col < 16) begin t = "locked  "; ochar = t[63 - 8 * (col - 8) -: 8]; end
		if (row == 16 && col >= 23 && col < 31) begin t = "Standard"; ochar = t[63 - 8 * (col - 23) -: 8]; end
	end
endfunction

task osd_fail(input [8*40-1:0] what);
	begin errors = errors + 1; $display("FAIL: %0s", what); end
endtask

task save_ppm(input [8*40-1:0] name);
	begin
		f = $fopen(name, "w");
		$fwrite(f, "P3\n720 576\n255\n");
		for (i = 0; i < 720 * 576; i = i + 1) $fwrite(f, "%0d %0d %0d\n", img[i][23:16], img[i][15:8], img[i][7:0]);
		$fclose(f);
	end
endtask

integer row, col, ln2, px, xx, yy2, bit2, nchk;
reg [7:0] c8;
reg [23:0] want, got;
task osd_run;
	begin
		// open
		tkb = K_CS | K_SS | K_M; scan_ms(12.0); tkb = 0; scan_ms(0.5);
		if (u_core.osd_on !== 1'b1) osd_fail("menu did not open");
		press(K_6); press(K_6); press(K_6); press(K_6); press(K_6); press(K_6); press(K_6); press(K_6); press(K_6); press(K_8); press(K_8);    // shift X +2
		press(K_6); press(K_8);                            // shift Y +1
		press(K_6); press(K_8);                            // scanlines 25 % -> 50 %
		press(K_6);                                        // NMI reset (off)
		press(K_6); press(K_ENT);                          // save
		while (u_core.sv_st == 2'd1) scan_ms(0.5);
		$display("osd: sel %0d, settings %h, save state %0d; flash %h %h %h %h %h %h, %0d erases, %0d programs, %0d errors",
			u_core.sel, u_core.set, u_core.sv_st, u_flash.mem[0], u_flash.mem[1], u_flash.mem[2], u_flash.mem[3],
			u_flash.mem[4], u_flash.mem[5], u_flash.erases, u_flash.programs, u_flash.errors);
		if (u_core.sel !== 4'd13) osd_fail("item not Save");
		if (u_core.set !== 24'h004114) osd_fail("settings not 4114");
		if (u_core.sv_st !== 2'd2) osd_fail("save not ok");
		if (u_flash.mem[0] !== 8'h5A || u_flash.mem[1] !== 8'h57 || u_flash.mem[2] !== 8'h14 || u_flash.mem[3] !== 8'h41 ||
			u_flash.mem[4] !== 8'h00 || u_flash.mem[5] !== 8'h00 || u_flash.mem[6] !== 8'hF0) osd_fail("flash record");
		if (u_flash.errors != 0 || u_flash.erases != 1 || u_flash.programs != 1) osd_fail("flash protocol");

		// frame A: the menu
		cap_frame = tb_frame + 2;
		wait (cap == 2);
		save_ppm("out/f1_m100a.ppm");
		tval[1] = "Palette "; tval[2] = "On      "; tval[3] = "Off     "; tval[4] = "Colour  "; tval[5] = "Off     ";
		tval[6] = "Off     "; tval[7] = "Auto    "; tval[8] = "On      "; tval[9] = "On      "; tval[10] = "+2      ";
		tval[11] = "+1      "; tval[12] = "50%     "; tval[13] = "Off     "; tval[14] = "Saved   "; tval[15] = "        ";
		bad = 0; nchk = 0;
		for (row = 0; row < 18; row = row + 1)
			for (col = 0; col < 32; col = col + 1) begin
				c8 = ochar(row, col);
				for (ln2 = 0; ln2 < 8; ln2 = ln2 + 1)
					for (px = 0; px < 8; px = px + 1) begin
						bit2 = ofont[(c8 - 8'h20) * 8 + ln2][7 - px];
						want = (row == 0) ? (bit2 ? 24'hFFFFFF : 24'h1040A0) : (row == 14) ? (bit2 ? 24'h000000 : 24'hC0C0C0) :
							bit2 ? ((row >= 16) ? 24'hA0A0A0 : 24'hFFFFFF) : 24'hxxxxxx;
						if (row == 0 || row == 14 || bit2)
							for (yy2 = 0; yy2 < 2; yy2 = yy2 + 1)
								for (xx = 0; xx < 2; xx = xx + 1) begin
									got = img[(176 + row * 16 + ln2 * 2 + yy2) * 720 + 104 + col * 16 + px * 2 + xx];
									nchk = nchk + 1;
									if (got !== want) begin
										if (bad < 5) $display("osd mismatch: row %0d col %0d ln %0d px %0d: got %h want %h",
											row, col, ln2, px, got, want);
										bad = bad + 1;
									end
								end
					end
			end
		if (bad) osd_fail("menu pixels"); else $display("osd: menu frame right (%0d points checked)", nchk);

		// close
		tkb = K_CS | K_SS | K_M; scan_ms(12.0); tkb = 0; scan_ms(0.5);
		if (u_core.osd_on !== 1'b0) osd_fail("menu did not close");

		// frame B: paper moved right 4 points (shift X +2) and up 2 lines (shift Y +1), odd lines at 50 %
		cap = 0; cap_frame = tb_frame + 2;
		wait (cap == 2);
		save_ppm("out/f1_m100b.ppm");
		bad = 0;
		for (ln = 0; ln < 192; ln = ln + 1)
			for (ox = 0; ox < 512; ox = ox + 1) begin
				ce = expect_px(ln, ox);
				for (y = 0; y < 2; y = y + 1) begin
					want = zx_rgb(ce);
					if (y % 2) want = {1'b0, want[23:17], 1'b0, want[15:9], 1'b0, want[7:1]};
					got = img[(2 * (48 + ln - 1) + y) * 720 + 104 + 4 + ox];
					if (got !== want) begin
						if (bad < 5) $display("shifted paper mismatch: line %0d x %0d got %h want %h", ln, ox, got, want);
						bad = bad + 1;
					end
				end
			end
		if (bad) osd_fail("shifted paper"); else $display("osd: shifted paper + scanlines right");
		if (errors == 0) $display("PASS"); else $display("FAILED: %0d", errors);
		$finish;
	end
endtask

// ---------------------------------------------------------------- +mode=200 / 201 / 202: noflic (frame mixing)
// 200: screen 7 (through #C000 with #7FFD = 7): pixels of screen 5 xor F0, attributes with ink and paper swapped.
// The host switches the screen (#7FFD D3) at T 200 of every frame; noflic (detector A) comes on after 6 changes
// (not before), mixing from the next frame: the captured frame shows the mean of the two screens at every paper
// point, the border as it is.
// 201: no screen switching: every frame at T 200 the border alternates 7 / 1 and the attributes of character row 0
// are written with ink and paper swapped / back; frames 1..4 also carry 3000 fast writes (1 T /WR, a /BUSRQ
// copier) into page 2 (SDRAM load). Detector B turns noflic on (A does not); captured frame: border = mean of 7
// and 1 everywhere, paper row 0 = mean of ink and paper, the rest of the paper as it is; no SDRAM write lost.
// 202: 9 frames of border flicker (on), then 14 frames of motion (a block moving in attribute row 0, the border
// fixed): noflic has to go off (NF_OFF = 6 frames) and stay off, then 6 static frames: still off.
function [23:0] mix_rgb(input [3:0] c1, input [3:0] c2);
	reg [11:0] p, q;
	reg [4:0] sr, sg, sb;
	begin
		p = tpal[c1]; q = tpal[c2];
		sr = p[11:8] + q[11:8]; sg = p[7:4] + q[7:4]; sb = p[3:0] + q[3:0];
		mix_rgb = {{sr, 3'b000} + sr[4:1], {sg, 3'b000} + sg[4:1], {sb, 3'b000} + sb[4:1]};
	end
endfunction
function [3:0] expect7(input integer ln, input integer ox);
	integer col, po, bt;
	reg [7:0] pb, ab;
	begin
		col = ox / 16;
		po = (ln / 64) * 2048 + (ln % 8) * 256 + ((ln / 8) % 8) * 32 + col;
		pb = m7[po]; ab = m7[16'h1800 + (ln / 8) * 32 + col];
		bt = 7 - (ox / 2) % 8;
		expect7 = pb[bt] ? {ab[6], ab[2:0]} : {ab[6], ab[5:3]};
	end
endfunction
integer gf, nf_first, f0, nf_off;
reg [7:0] t8;
reg [23:0] bmix;
task gs_check_paper(input integer rows0);    // paper: rows0 = 1: character row 0 is ink / paper mixed (201)
	begin
		bad = 0;
		for (ln = 0; ln < 192; ln = ln + 1)
			for (ox = 0; ox < 512; ox = ox + 1) begin
				t8 = m5[16'h1800 + (ln / 8) * 32 + ox / 16];
				if (nfm == 0) want = mix_rgb(expect_px(ln, ox), expect7(ln, ox));
				else if (rows0 && ln < 8) want = mix_rgb({t8[6], t8[2:0]}, {t8[6], t8[5:3]});
				else want = zx_rgb(expect_px(ln, ox));
				for (y = 0; y < 2; y = y + 1) begin
					got = img[(2 * (48 + ln) + y) * 720 + 104 + ox];
					if (got !== want) begin
						if (bad < 5) $display("noflic mismatch: line %0d x %0d got %h want %h", ln, ox, got, want);
						bad = bad + 1;
					end
				end
			end
		if (bad) osd_fail("noflic paper"); else $display("noflic: all paper points right");
	end
endtask
task gs_check_border(input [23:0] w);
	begin
		bad = 0;
		for (y = 0; y < 576; y = y + 1)
			for (x = 0; x < 720; x = x + 1)
				if (y < 96 || y >= 480 || x < 104 || x >= 616) begin
					got = img[y * 720 + x];
					if (got !== w) begin
						if (bad < 5) $display("noflic border: y %0d x %0d got %h want %h", y, x, got, w);
						bad = bad + 1;
					end
				end
		if (bad) osd_fail("noflic border"); else $display("noflic: all border points %h", w);
	end
endtask
task row0_attrs(input sw, input integer blk);   // attribute row 0: swapped ink / paper, or a moving block
	integer c;
	begin
		for (c = 0; c < 32; c = c + 1) begin
			t8 = m5[16'h1800 + c];
			if (blk >= 0) mem_write(16'h5800 + c, (c == blk) ? 8'h38 : t8);
			else mem_write(16'h5800 + c, sw ? {t8[7:6], t8[2:0], t8[5:3]} : t8);
		end
	end
endtask
task gs_run;
	begin
		if (nfm == 0) begin
			io_write(16'h7FFD, 8'h07);
			for (i = 0; i < 16'h1B00; i = i + 1) begin
				t8 = m5[i];
				m7[i] = (i < 16'h1800) ? t8 ^ 8'hF0 : {t8[7:6], t8[2:0], t8[5:3]};
				mem_write(16'hC000 + i, m7[i]);
			end
			io_write(16'h7FFD, 8'h00);
			$display("noflic: screen 7 written by frame %0d", tb_frame);
		end
		nf_first = -1; nf_off = -1;
		f0 = tb_frame;
		if (nfm != 202) begin
			cap = 0; cap_frame = f0 + 12;
			for (gf = f0 + 1; gf <= f0 + 13; gf = gf + 1) begin
				wait_ft(gf, 200);
				if (nfm == 0) io_write(16'h7FFD, (gf % 2) ? 8'h08 : 8'h00);
				else begin
					io_write(16'h00FE, (gf % 2) ? 8'd1 : 8'd7);
					row0_attrs(gf % 2, -1);
					if (gf <= f0 + 4) for (i = 0; i < 3000; i = i + 1) mem_write_fast(16'h8000 + i, i[7:0]);
				end
				if (nf_first < 0 && u_core.nofl_on) nf_first = gf;
			end
			$display("noflic: on from frame %0d (flicker from %0d), detector A %b B %b, late lines %0d, mix %b",
				nf_first, f0 + 1, u_core.u_fmix.hit_a, u_core.u_fmix.hit_b, u_core.fm_late, u_core.fm_mix);
			wait (cap == 2);
			save_ppm(nfm == 0 ? "out/f1_m200.ppm" : "out/f1_m201.ppm");
			if (!u_core.nofl_on) osd_fail("noflic off");
			if (nf_first < f0 + 5) osd_fail("noflic on too early");
			if (nfm == 201 && u_core.u_fmix.hit_a) osd_fail("detector A without screen switching");
			if (u_core.sd_overflow) osd_fail("SDRAM write lost");
			bmix = (nfm == 0) ? zx_rgb(4'd7) : mix_rgb(4'd7, 4'd1);
			gs_check_border(bmix);
			gs_check_paper(nfm == 201);
		end else begin
			for (gf = f0 + 1; gf <= f0 + 9; gf = gf + 1) begin
				wait_ft(gf, 200);
				io_write(16'h00FE, (gf % 2) ? 8'd1 : 8'd7);
			end
			if (!u_core.nofl_on) osd_fail("noflic not on after 9 flicker frames");
			else $display("noflic: on after the flicker (frame %0d)", tb_frame);
			io_write(16'h00FE, 8'd7);
			for (gf = f0 + 10; gf <= f0 + 29; gf = gf + 1) begin
				wait_ft(gf, 200);
				if (gf <= f0 + 23) row0_attrs(0, (gf * 3) % 32);
				else if (gf == f0 + 24) row0_attrs(0, -1);
				if (nf_off < 0 && !u_core.fm_on) nf_off = gf;
				if (nf_off >= 0 && u_core.fm_on) osd_fail("noflic on again (motion / static)");
			end
			$display("noflic: off from frame %0d (motion from %0d)", nf_off, f0 + 10);
			if (nf_off < 0) osd_fail("noflic not off after the motion");
		end
		if (errors == 0) $display("PASS"); else $display("FAILED: %0d", errors);
		$finish;
	end
endtask

// ---------------------------------------------------------------- +mode=300: ULA+
// Mode 0 screen, attributes of every second character row get FLASH (CLUT 2 / 3, no blinking with ULA+); the
// host writes the 64 entries (#BF3B entry, #FF3B G3R3B2) and turns ULA+ on (#BF3B = #40, #FF3B = 1). Every paper
// point and the border (entry 8 + 7) are checked against the ULA+ model.
reg [7:0] upal [0:63];
function [23:0] ul_rgb(input [5:0] e);
	reg [7:0] p;
	reg [2:0] b3;
	reg [3:0] r4, g4, b4;
	begin
		p = upal[e];
		b3 = {p[1:0], p[1] | p[0]};
		r4 = {p[4:2], p[4]}; g4 = {p[7:5], p[7]}; b4 = {b3, b3[2]};
		ul_rgb = {r4, r4, g4, g4, b4, b4};
	end
endfunction
function [5:0] ul_px(input integer ln, input integer ox);
	integer col, po, bt;
	reg [7:0] pb, ab;
	begin
		col = ox / 16;
		po = (ln / 64) * 2048 + (ln % 8) * 256 + ((ln / 8) % 8) * 32 + col;
		pb = m5[po]; ab = m5[16'h1800 + (ln / 8) * 32 + col];
		bt = 7 - (ox / 2) % 8;
		ul_px = pb[bt] ? {ab[7:6], 1'b0, ab[2:0]} : {ab[7:6], 1'b1, ab[5:3]};
	end
endfunction
// IN of #FF3B: the card must drive the byte (ul_oe, ul_dout) in the middle of the cycle
task ul_read(input [7:0] want8);
	begin
		tick; A = 16'hFF3B;
		tick; niorq = 0; nrd = 0;
		tick; tick;
		if (u_core.ul_oe !== 1'b1 || u_core.ul_dout !== want8) begin
			errors = errors + 1; $display("FAIL: ULA+ read: oe %b, byte %h, want %h", u_core.ul_oe, u_core.ul_dout, want8);
		end else $display("ula+: read #FF3B = %h", u_core.ul_dout);
		@(negedge bus_clk); niorq = 1; nrd = 1;
		#100;
		if (u_core.ul_oe !== 1'b0) begin errors = errors + 1; $display("FAIL: ULA+ read: oe stays on"); end
	end
endtask
reg ul_bad_oe = 0;
always @(posedge clk_sys) if (u_core.ul_oe && A != 16'hFF3B) ul_bad_oe = 1;
// the 64 ULA+ entries must hold the standard colours (power-up / host /RESET fill)
task ul_std_check(input [8*16-1:0] when);
	integer k, e;
	reg [7:0] w;
	begin
		e = 0;
		for (k = 0; k < 64; k = k + 1) begin
			w = {k[2] ? (k[4] ? 3'd7 : 3'd5) : 3'd0, k[1] ? (k[4] ? 3'd7 : 3'd5) : 3'd0, k[0] ? (k[4] ? 2'd3 : 2'd2) : 2'd0};
			if (u_core.u_ulapal.pal[k] !== w || u_core.u_ulapal.pal3[k] !== w) begin
				if (e < 3) $display("ula+ %0s: entry %0d = %h / %h, want %h", when, k, u_core.u_ulapal.pal[k], u_core.u_ulapal.pal3[k], w);
				e = e + 1;
			end
		end
		if (e) osd_fail("ULA+ standard palette"); else $display("ula+: standard palette after %0s", when);
	end
endtask

task ul_run;
	begin
		ul_std_check("power-up");
		for (i = 16'h1800; i < 16'h1B00; i = i + 1)
			if ((i >> 5) & 1) begin m5[i] = m5[i] | 8'h80; mem_write(16'h4000 + i, m5[i]); end
		for (i = 0; i < 64; i = i + 1) begin
			upal[i] = i * 37 + 11;
			io_write(16'hBF3B, i); io_write(16'hFF3B, upal[i]);
		end
		io_write(16'hBF3B, 8'h05); ul_read(upal[5]);
		io_write(16'hBF3B, 8'h3F); ul_read(upal[63]);
		io_write(16'hBF3B, 8'h40); io_write(16'hFF3B, 8'h01);
		ul_read(8'h01);
		if (ul_bad_oe) osd_fail("ULA+ answer on another port");
		$display("ula+: palette written, on by frame %0d", tb_frame);
		cap = 0; cap_frame = tb_frame + 2;
		wait (cap == 2);
		save_ppm("out/f1_m300.ppm");
		if (!u_core.ulap) osd_fail("ULA+ not on");
		bad = 0;
		for (ln = 0; ln < 192; ln = ln + 1)
			for (ox = 0; ox < 512; ox = ox + 1) begin
				want = ul_rgb(ul_px(ln, ox));
				for (y = 0; y < 2; y = y + 1) begin
					got = img[(2 * (48 + ln) + y) * 720 + 104 + ox];
					if (got !== want) begin
						if (bad < 5) $display("ula+ mismatch: line %0d x %0d got %h want %h", ln, ox, got, want);
						bad = bad + 1;
					end
				end
			end
		got = img[2 * (40 - 32) * 720 + 10];
		if (got !== ul_rgb(6'd15)) begin bad = bad + 1; $display("ula+ border: got %h want %h", got, ul_rgb(6'd15)); end
		if (bad) osd_fail("ULA+ picture"); else $display("ula+: all paper points and the border right");
		nreset = 0; repeat (200) @(posedge clk_sys); nreset = 1; repeat (200) @(posedge clk_sys);
		ul_std_check("/RESET");
		if (u_core.ulap) osd_fail("ULA+ still on after /RESET");
		// NMI reset: ULA+ on, #7FFD / #FF / #EFF7 written; /NMI with the item off changes nothing, with it on the
		// video state goes back (#7FFD kept)
		io_write(16'hBF3B, 8'h07); io_write(16'hFF3B, 8'h55);
		io_write(16'hBF3B, 8'h40); io_write(16'hFF3B, 8'h01);
		io_write(16'h7FFD, 8'h18); io_write(16'h00FF, 8'h02); io_write(16'hEFF7, 8'h01);
		nnmi = 0; repeat (200) @(posedge clk_sys); nnmi = 1; repeat (200) @(posedge clk_sys);
		if (!u_core.ulap || u_core.pff !== 8'h02 || u_core.peff7 !== 8'h01) osd_fail("NMI reset while off");
		u_core.u_menu.set[25] = 1'b1;
		nnmi = 0; repeat (200) @(posedge clk_sys); nnmi = 1; repeat (200) @(posedge clk_sys);
		if (u_core.ulap || u_core.pff !== 8'h00 || u_core.peff7 !== 8'h00) osd_fail("NMI reset: modes kept");
		if (u_core.p7ffd !== 8'h18) osd_fail("NMI reset: #7FFD changed");
		ul_std_check("NMI");
		if (errors == 0) $display("PASS"); else $display("FAILED: %0d", errors);
		$finish;
	end
endtask

// ---------------------------------------------------------------- +mode=501: FlashColor
// FlashColor on from the flash record; attributes of every second character row get bit 7: there the PAPER points
// are black (palette entry 0) and the INK points the mix (INK + 3 PAPER) / 4, no blinking; the rest as usual.
function [7:0] lv8s(input [4:0] x);
	lv8s = {x, 3'b000} + {4'd0, x[4:1]};
endfunction
function [23:0] fc_rgb(input [3:0] ci, input [3:0] cp);
	reg [11:0] a, b;
	reg [5:0] r, g, bb;
	begin
		a = tpal[ci]; b = tpal[cp];
		r = a[11:8] + 3 * b[11:8] + 1; g = a[7:4] + 3 * b[7:4] + 1; bb = a[3:0] + 3 * b[3:0] + 1;
		fc_rgb = {lv8s(r[5:1]), lv8s(g[5:1]), lv8s(bb[5:1])};
	end
endfunction
task fc_run;
	integer col, po, bt;
	reg [7:0] pb, ab;
	begin
		for (i = 16'h1800; i < 16'h1B00; i = i + 1)
			if ((i >> 5) & 1) begin m5[i] = m5[i] | 8'h80; mem_write(16'h4000 + i, m5[i]); end
		cap = 0; cap_frame = tb_frame + 2;
		wait (cap == 2);
		save_ppm("out/f1_m501.ppm");
		bad = 0;
		for (ln = 0; ln < 192; ln = ln + 1)
			for (ox = 0; ox < 512; ox = ox + 1) begin
				col = ox / 16;
				po = (ln / 64) * 2048 + (ln % 8) * 256 + ((ln / 8) % 8) * 32 + col;
				pb = m5[po]; ab = m5[16'h1800 + (ln / 8) * 32 + col];
				bt = 7 - (ox / 2) % 8;
				if (!ab[7]) want = zx_rgb(pb[bt] ? {ab[6], ab[2:0]} : {ab[6], ab[5:3]});
				else if (pb[bt]) want = fc_rgb({ab[6], ab[2:0]}, {ab[6], ab[5:3]});
				else want = zx_rgb(4'd0);
				for (y = 0; y < 2; y = y + 1) begin
					got = img[(2 * (48 + ln) + y) * 720 + 104 + ox];
					if (got !== want) begin
						if (bad < 5) $display("flashcolor mismatch: line %0d x %0d got %h want %h", ln, ox, got, want);
						bad = bad + 1;
					end
				end
			end
		if (bad) osd_fail("FlashColor picture"); else $display("flashcolor: all paper points right");
		if (errors == 0) $display("PASS"); else $display("FAILED: %0d", errors);
		$finish;
	end
endtask

// ---------------------------------------------------------------- +mode=600 / 601: 384x304
// Page 4 filled whole (#C000 with #7FFD = 4), page 5 as mode 0; every point of the 720x576 window is checked:
// output (x, y) = host line 32 + y / 2, T 42 + x / 4; cell k = (T - 68) / 4 (-7..38): paper columns 0..31 (A13 = 1),
// right 32.. (hcol 08..), left < 0 (hcol 18..); v = line - 80 (paper 0..191, bottom 192..), above the paper
// line + 240; pixel {A13, v as the screen address, hcol}, attribute {A13, 1, paper line, 0, v[7:3], hcol}; paper
// lines page 5, the others page 4; 601: the paper as multicolour (#4000 / #6000).
function [23:0] exp384(input integer x, input integer yy);
	integer L, T, k, p, v;
	reg vp, a13;
	reg [4:0] hc;
	reg [12:0] pa, aa;
	reg [13:0] po, ao;
	reg [7:0] pb, ab;
	begin
		L = 32 + yy / 2; T = 42 + x / 4;
		k = (T - 68 + 32) / 4 - 8;
		p = ((T - 68 + 32) % 4) * 2 + (x % 4) / 2;
		v = (L >= 80) ? L - 80 : L + 240;
		vp = (L >= 80 && L < 272);
		a13 = (k >= 0 && k <= 31);
		hc = a13 ? k : (k < 0) ? (5'h18 + (k + 8)) : (5'h08 + (k - 32));
		pa = {v[7:6], v[2:0], v[5:3], hc};
		aa = {1'b1, vp, 1'b0, v[7:3], hc};
		if (mode == 601 && a13 && vp) begin po = {1'b0, pa}; ao = {1'b1, pa}; end
		else begin po = {a13, pa}; ao = {a13, aa}; end
		pb = vp ? m5[po] : m4[po];
		ab = vp ? m5[ao] : m4[ao];
		exp384 = zx_rgb(pb[7 - p] ? {ab[6], ab[2:0]} : {ab[6], ab[5:3]});
	end
endfunction
integer xx3, yy3;
task r384_run;
	begin
		io_write(16'hEFF7, (mode == 601) ? 8'h60 : 8'h40);   // after the palette writes (no border in 384x304)
		io_write(16'h7FFD, 8'h04);
		for (i = 0; i < 16384; i = i + 1) begin m4[i] = (i * 7 + (i >> 8) * 3 + 5) & 8'h7F; mem_write(16'hC000 + i, m4[i]); end
		io_write(16'h7FFD, 8'h00);
		$display("384: page 4 written by frame %0d", tb_frame);
		cap = 0; cap_frame = tb_frame + 2;
		wait (cap == 2);
		save_ppm(mode == 600 ? "out/f1_m600.ppm" : "out/f1_m601.ppm");
		bad = 0;
		for (yy3 = 0; yy3 < 576; yy3 = yy3 + 1)
			for (xx3 = 0; xx3 < 720; xx3 = xx3 + 1) begin
				want = exp384(xx3, yy3);
				got = img[yy3 * 720 + xx3];
				if (got !== want) begin
					if (bad < 5) $display("384 mismatch: x %0d y %0d got %h want %h", xx3, yy3, got, want);
					bad = bad + 1;
				end
			end
		$display("sdram: %0d reads, late groups %0d, lost writes %0d", u_sdram.reads, u_core.sd_late, u_core.sd_overflow);
		if (u_core.sd_late != 0 || u_core.sd_overflow) osd_fail("SDRAM late / lost");
		if (bad) osd_fail("384x304 picture"); else $display("384: all 720x576 points right");
		if (errors == 0) $display("PASS"); else $display("FAILED: %0d", errors);
		$finish;
	end
endtask

// ---------------------------------------------------------------- +mode=700: 16C 1024x768
// Mode 16 screen with the OSD item 16C 1024x768 on (flash record): the card has to switch the output to 1024x768
// (clk_pix 54 MHz); a whole 1024x768 frame is captured and every point checked: line y = 16C line y / 4, point
// x / 4 (the mode 16 model, 2 output points of 720x576 = 1 point).
reg [23:0] ximg [0:1024*768-1];
integer xcap = 0, xn = 0, xcap_frame = 9999;
always @(posedge clk_pix) begin
	if (xcap == 0 && u_core.p_full && tb_frame == xcap_frame && u_core.xv == 0 && u_core.xh == 0) begin xcap = 1; xn = 0; end
	if (xcap == 1 && de) begin
		ximg[xn] = {r, g, b};
		xn = xn + 1;
		if (xn == 1024 * 768) xcap = 2;
	end
end
always @(posedge clk_pix) if (u_core.sync_ev && u_core.p_full)
	$display("genlock 1024: host frame %0d, error %0d px", tb_frame, u_core.u_timing_x.e);
integer xx4, yy4, nde;
// 512x192 point of screen 7 (512x384 odd lines), colour / mono as mode
function [3:0] exp7_512(input integer ln, input integer ox);
	integer col, po;
	reg [7:0] pb, ab;
	begin
		col = ox / 16;
		po = (ln / 64) * 2048 + (ln % 8) * 256 + ((ln / 8) % 8) * 32 + col;
		pb = (ox % 16 < 8) ? m7[po] : m7[16'h2000 + po];
		ab = (ox % 16 < 8) ? m7[16'h1800 + (ln / 8) * 32 + col] : m7[16'h3800 + (ln / 8) * 32 + col];
		if (mode == 402) ab = (ox % 16 < 8) ? m6[po] : m6[16'h2000 + po];   // multicolour: page 6
		if (mode == 401) exp7_512 = pb[7 - ox % 8] ? 4'd7 : 4'd0;
		else exp7_512 = pb[7 - ox % 8] ? {ab[6], ab[2:0]} : {ab[6], ab[5:3]};
	end
endfunction
function [3:0] exp1024(input integer x, input integer yy);
	begin
		if (m1024 == 700 || m1024 == 707 || m1024 == 708) exp1024 = expect_px(yy / 4, (x / 4) * 2);
		else if (x384 && (yy / 2) % 2) exp1024 = exp7_512(yy / 4, x / 2);
		else exp1024 = expect_px(yy / 4, x / 2);
	end
endfunction
task r1024_run;
	begin
		wait (u_core.full);
		$display("1024: full on in frame %0d", tb_frame);
		xcap_frame = tb_frame + 2;
		wait (xcap == 2);
		f = $fopen(m1024 == 700 ? "out/f1_m700.ppm" : m1024 == 701 ? "out/f1_m701.ppm" : m1024 == 702 ? "out/f1_m702.ppm" :
			m1024 == 703 ? "out/f1_m703.ppm" : m1024 == 704 ? "out/f1_m704.ppm" : m1024 == 707 ? "out/f1_m707.ppm" :
			m1024 == 708 ? "out/f1_m708.ppm" : "out/f1_m709.ppm", "w");
		$fwrite(f, "P3\n1024 768\n255\n");
		for (i = 0; i < 1024 * 768; i = i + 1) $fwrite(f, "%0d %0d %0d\n", ximg[i][23:16], ximg[i][15:8], ximg[i][7:0]);
		$fclose(f);
		bad = 0;
		for (yy4 = 0; yy4 < 768; yy4 = yy4 + 1)
			for (xx4 = 0; xx4 < 1024; xx4 = xx4 + 1) begin
				want = zx_rgb(exp1024(xx4, yy4));
				got = ximg[yy4 * 1024 + xx4];
				if (got !== want) begin
					if (bad < 5) $display("1024 mismatch: x %0d y %0d got %h want %h", xx4, yy4, got, want);
					bad = bad + 1;
				end
			end
		$display("sdram: %0d reads, lost writes %0d, late line fetches %0d", u_sdram.reads, u_core.sd_overflow, u_core.f_late);
		if (u_sdram.errors || u_core.sd_overflow || u_core.f_late != 0) osd_fail("SDRAM protocol / lost / late");
		if (bad) osd_fail("1024x768 picture"); else $display("1024: all 1024x768 points right");
		if (errors == 0) $display("PASS"); else $display("FAILED: %0d", errors);
		$finish;
	end
endtask

// +lock: genlock only, 8 host frames (errors printed by the monitor above), then stop
initial if ($test$plusargs("lock")) begin
	wait (tb_frame == 8);
	$display("lock run done");
	$finish;
end

initial if (!$test$plusargs("lock")) begin #(gs ? 900_000_000 : 200_000_000); $display("FAIL: timeout (cap %0d, locked %0d, frame %0d)", cap, locked, tb_frame); $finish; end


// ---------------------------------------------------------------- +mode=800: Next Layer 2
// Over the mode 0 screen (palette on): Layer 2 written through #123B into the shadow bank #13 = 9 (thirds 0, 1 by
// D7..D6, the third one by the bank offset D4 = 1, D2..D0 = 2), shown from #12 = 9 by #69 D7; palette: entries 0..15
// of the first Layer 2 palette by #41 (entry 5 = #E3: transparent), entry 16 by #44, 4 writes into the second
// palette (not shown); scroll X 5, Y 7; third 1 written by fast (1 T /WR) cycles; a host ROM model fights on the bus
// in every write into #0000-#3FFF until the card's ROM block (checked: only in mapped writes); clip x 16..239, y 8..183. Every paper point checked: Layer 2 colour, or the
// ULA point where transparent (colour #E3 or outside the clip). The layer writes go through the shadow FIFO (no
// overflow), the fetch is never late.
reg [7:0] l2m [0:49151];
reg [8:0] l2p [0:255];
task nreg(input [7:0] r, input [7:0] d); begin io_write(16'h243B, r); io_write(16'h253B, d); end endtask
function [23:0] l2_rgb(input [8:0] c);
	reg [3:0] r4, g4, b4;
	begin
		r4 = {c[8:6], c[8]}; g4 = {c[5:3], c[5]}; b4 = {c[2:0], c[2]};
		l2_rgb = {r4, r4, g4, g4, b4, b4};
	end
endfunction
integer l2px, l2sx, l2sy, l2_t0;
reg [7:0] l2b;
task l2_run;
	begin
		for (i = 0; i < 256; i = i + 1) l2p[i] = {i[7:0], i[1] | i[0]};
		for (i = 0; i < 49152; i = i + 1) l2m[i] = i * 7 + (i >> 8) * 13;
		nreg(8'h13, 8'd9); nreg(8'h12, 8'd8);
		l2_t0 = tb_frame;
		io_write(16'h123B, 8'h09);                         // write map, shadow, third 0
		for (i = 0; i < 16384; i = i + 1) mem_write(i, l2m[i]);
		io_write(16'h123B, 8'h49);                         // third 1: written as a /BUSRQ copier does (/WR 1 T)
		for (i = 0; i < 16384; i = i + 1) mem_write_fast(i, l2m[16384 + i]);
		io_write(16'h123B, 8'h09); io_write(16'h123B, 8'h12);   // third 0 + offset 2
		for (i = 0; i < 16384; i = i + 1) mem_write(i, l2m[32768 + i]);
		io_write(16'h123B, 8'h10); io_write(16'h123B, 8'h00);   // offset 0, mapping off
		mem_write(16'h0000, 8'h00);                        // not mapped: must not reach the layer
		$display("l2: layer written in %0d frames", tb_frame - l2_t0);
		nreg(8'h43, 8'h50); nreg(8'h40, 8'd0);             // second palette: 4 writes, not shown
		for (i = 0; i < 4; i = i + 1) nreg(8'h41, 8'hFF);
		nreg(8'h43, 8'h10); nreg(8'h40, 8'd0);             // first palette
		for (i = 0; i < 16; i = i + 1) begin
			l2b = (i == 5) ? 8'hE3 : i * 29 + 7;
			nreg(8'h41, l2b); l2p[i] = {l2b, l2b[1] | l2b[0]};
		end
		nreg(8'h44, 8'h5C); nreg(8'h44, 8'h01); l2p[16] = {8'h5C, 1'b1};
		nreg(8'h16, 8'd5); nreg(8'h17, 8'd7);
		nreg(8'h1C, 8'h01); nreg(8'h18, 8'd16); nreg(8'h18, 8'd239); nreg(8'h18, 8'd8); nreg(8'h18, 8'd183);
		nreg(8'h12, 8'd9);
		nreg(8'h69, 8'h80);                                // visible
		if (l2x) l2_1024;
		cap = 0; cap_frame = tb_frame + 2;
		wait (cap == 2);
		save_ppm("out/f1_m800.ppm");
		bad = 0;
		for (ln = 0; ln < 192; ln = ln + 1)
			for (ox = 0; ox < 512; ox = ox + 1) begin
				l2px = ox / 2;
				l2sx = (l2px + 5) % 256; l2sy = (ln + 7) % 192;
				l2b = l2m[l2sy * 256 + l2sx];
				if (l2px < 16 || l2px > 239 || ln < 8 || ln > 183 || l2p[l2b][8:1] == 8'hE3) want = zx_rgb(expect_px(ln, ox));
				else want = l2_rgb(l2p[l2b]);
				for (y = 0; y < 2; y = y + 1) begin
					got = img[(2 * (48 + ln) + y) * 720 + 104 + ox];
					if (got !== want) begin
						if (bad < 5) $display("l2 mismatch: line %0d x %0d got %h want %h (byte %h)", ln, ox, got, want, l2b);
						bad = bad + 1;
					end
				end
			end
		got = img[2 * (40 - 32) * 720 + 10];
		if (got !== zx_rgb(4'd7)) begin bad = bad + 1; $display("l2 border: got %h want %h", got, zx_rgb(4'd7)); end
		if (bad) osd_fail("Layer 2 picture"); else $display("l2: all paper points and the border right");
		$display("l2: late lines %0d, SDRAM overflow %0d, mode %0d", u_core.l2_late, u_core.sd_overflow, u_core.mode);
		if (u_core.l2_late != 0) osd_fail("Layer 2 fetch late");
		if (u_core.sd_overflow) osd_fail("SDRAM write FIFO overflow");
		if (u_core.mode != 4'd12) osd_fail("mode not Layer 2");
		$display("l2: ROM block on %0d clocks, %0d of them outside a mapped write", rom_blk_n, rom_blk_bad);
		if (rom_blk_bad != 0 || rom_blk_n == 0) osd_fail("ROM block");
		if (errors == 0) $display("PASS"); else $display("FAILED: %0d", errors);
		$finish;
	end
endtask

// +mode=705 / 706: the same layer on 1024x768 (item 16C): over the standard screen (705, the card fetches it for the
// layer) / over 16C (706); every point of 1024x768 checked (4x4 a point)
function [23:0] exp_l2x(input integer x, input integer yy);
	integer px, ln, sx, sy;
	reg [7:0] b;
	begin
		px = x / 4; ln = yy / 4;
		sx = (px + 5) % 256; sy = (ln + 7) % 192;
		b = l2m[sy * 256 + sx];
		if (px < 16 || px > 239 || ln < 8 || ln > 183 || l2p[b][8:1] == 8'hE3) exp_l2x = zx_rgb(expect_px(ln, px * 2));
		else exp_l2x = l2_rgb(l2p[b]);
	end
endfunction
integer l2l0;
task l2_1024;
	begin
		wait (u_core.full);
		$display("l2 1024: full on in frame %0d, mode %0d", tb_frame, u_core.mode);
		xcap_frame = tb_frame + 2;
		wait (tb_frame == xcap_frame);
		l2l0 = u_core.l2_late;                             // (a switch may cut one line short)
		wait (xcap == 2);
		f = $fopen(l2x == 705 ? "out/f1_m705.ppm" : "out/f1_m706.ppm", "w");
		$fwrite(f, "P3\n1024 768\n255\n");
		for (i = 0; i < 1024 * 768; i = i + 1) $fwrite(f, "%0d %0d %0d\n", ximg[i][23:16], ximg[i][15:8], ximg[i][7:0]);
		$fclose(f);
		bad = 0;
		for (yy4 = 0; yy4 < 768; yy4 = yy4 + 1)
			for (xx4 = 0; xx4 < 1024; xx4 = xx4 + 1) begin
				want = exp_l2x(xx4, yy4);
				got = ximg[yy4 * 1024 + xx4];
				if (got !== want) begin
					if (bad < 5) $display("l2 1024 mismatch: x %0d y %0d got %h want %h", xx4, yy4, got, want);
					bad = bad + 1;
				end
			end
		$display("l2 1024: late layer lines %0d, late screen lines %0d, SDRAM overflow %0d, mode %0d", u_core.l2_late,
			u_core.f_late, u_core.sd_overflow, u_core.mode);
		if (u_sdram.errors || u_core.sd_overflow || u_core.f_late != 0 || u_core.l2_late != l2l0) osd_fail("SDRAM / late");
		if (u_core.mode != 4'd13) osd_fail("mode not L2 1024");
		if (bad) osd_fail("Layer 2 1024x768 picture"); else $display("l2 1024: all 1024x768 points right");
		if (errors == 0) $display("PASS"); else $display("FAILED: %0d", errors);
		$finish;
	end
endtask

endmodule
