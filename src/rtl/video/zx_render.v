// Pentagon / Timex renderer, clk_sys, one step per host T state (t_tick), like the ULA:
// the two bytes of a 4-T-state group are fetched FETCH_LEAD T states before the group is shown, the border colour
// is the port value at that T state. Each T state gives 4 output pixels into the line buffer (2 host pixels doubled,
// or 4 hires pixels).
// Modes (Timex port #FF, decoded as Fuse: D2 hires, else D1 hicolour, else D0 screen 1), bytes A / B of a group:
//   standard: A = pixels #0000, B = attribute #1800      screen 1: the same at #2000 / #3800
//   hicolour: A = pixels #0000, B = attribute (8x1) at #2000 + the pixel address
//   hires:    A = pixels #0000 (left 8 of 16), B = pixels #2000 (right 8); ink #FF D5..D3, paper = ~ink, bright
//   16 colours (#EFF7 D0, over Timex): A = page 5 #0000, B = page 5 #2000 (BRAM), C = page 4 #0000,
//            D = page 4 #2000 (SDRAM), all at the pixel address; T states 0..3 show C, A, D, B; a byte = two
//            points: left D6 D2 D1 D0, right D7 D5 D4 D3 (I G R B); no FLASH. #7FFD D3: pages 7 / 6.
// All offsets in the screen page (5, or 7 with #7FFD D3). The mode is taken at the fetch, kept with the group.
// The SDRAM bytes are asked for one group earlier (two banks by column parity); sd_late counts groups whose SDRAM
// bytes came too late.
// Window (host coordinates, T 0 = frame start): every line, T states VIS_H0..223 (188 T = 752 points: the 720 shown
// from T 42 plus room for the OSD shift X; the output reads x = h + 24 - shift); the OSD shift Y picks lines.
// paper from line PAPER_V, T state PAPER_H (Pentagon: T 17988 = 80 x 224 + 68, checked on the board).
// Noflic (fmix): at every T state of the window the renderer gives fm_cur (the 4-bit entries of its two points) and
// gets fm_prev (the same T state of the last frame) the clock after; with fm_mix (this line) and a mixable mode (the
// standard screen, Timex screen 1 / hicolour, multicolour 8x1, the border; not ULA+, hires, 16C, 512, 384x304; not
// the points of a FlashColor cell) entry 2 of the points is the last frame's entry: zx_core shows the mean.
// 512x192 (Pentagon, #EFF7 D1; m512): every 16 points two bytes: points #0000 with attribute #1800, then points
// #2000 with attribute #3800 (the standard offsets); colour: ink / paper of each 8x8 cell (FLASH, BRIGHT, ULA+ as
// usual), mono: white on black. 4 points a T state, like hires.
// 512 multicolour (Pentagon 4096: #EFF7 D1 + D5, colour): points as 512x192 (#0000, #2000 of page 5 / 7), the
// attribute of every point byte from page 4 / 6 at the same address (#0000 / #2000, the SDRAM path of 16 colours).
// 512x384 (x384, OSD): a 512 group reads 8 bytes, the 4 of screen 5 (whatever #7FFD D3) and the same 4 of screen
// 7: entry 1 of a point from screen 5, entry 2 from screen 7; zx_core shows entry 1 on the first and entry 2 on the
// second output line of the host line. Multicolour: the attributes from page 4 (screen 5) and page 6 (screen 7),
// 4 SDRAM reads. Not with FlashColor.
// Multicolour 8x1 (Pentagon 1024SL / 4096, #EFF7 D5; mc8): the Timex hicolour layout (attribute at #2000 + the
// pixel address).
// 384x304 (Pentagon-1024SL v2.2 / Pentagon 4096, #EFF7 D6; m384): no border, 48 x 38 cells from host line 16 (64
// lines above the paper, 48 below), T 36..227 (8 cells left, 32 paper, 8 right). Raster line v = line - 80 (paper
// 0..191, bottom 192..239), above the paper v = line + 240 (256..319); column hcol: paper 00..1F, right 08..0F,
// left 18..1F; A13 = 1 in the paper columns. Pixel {A13, v as the standard pixel address, hcol}, attribute
// {A13, 1, paper line, 0, v[7:3], hcol}: paper lines from page 5 / 7 (paper #6000 / #7800, sides #4000 / #5800),
// the other lines from page 4 / 6 (top #E000 / #F000, bottom #F800 / #F300, corners #C000 / #D000 and #D800 /
// #D300). With multicolour (mc8) the paper is #4000 / #6000 as in multicolour. All bytes from the SDRAM shadow
// (two reads a cell, as 16 colours).
// FlashColor (fc_en, not with ULA+): a cell with attribute bit 7 does not blink: its PAPER points are black, its INK
// points the mix 1/4 INK + 3/4 PAPER (Pentagon 4096): the point goes out as {mix, INK, PAPER}.
// ULA+ (ulap): FLASH and BRIGHT of an attribute pick the CLUT (no blinking): ink = CLUT * 16 + INK, paper =
// CLUT * 16 + 8 + PAPER; hires: ink 24 + #FF D5..D3, paper and border 24 + their inverse; border 8 + colour.
// Line buffer entry: two 6-bit colour entries {screen 5 / the screen, screen 7 / the same} (zx_core looks them up:
// ULA+ palette, or the Pentagon palette by the low 4 bits {bright, G, R, B}), address {line[0], x}.
module zx_render #(
	parameter PAPER_V = 80,
	parameter PAPER_H = 68,
	parameter VIS_H0 = 36,
	parameter FETCH_LEAD = 3      // 1..4
) (
	input  wire        clk,
	input  wire        t_tick,
	input  wire [8:0]  hpos,
	input  wire [8:0]  line,
	input  wire        frame_tick,
	input  wire [2:0]  border,
	input  wire        border_bri,   // bright border (#F6, palette on)
	input  wire        scr,          // #7FFD D3: screen in page 7
	input  wire [7:0]  pff,          // Timex port #FF
	input  wire        m16,          // #EFF7 D0
	input  wire        m512,         // #EFF7 D1 (and allowed in the OSD)
	input  wire        m512_mono,    // OSD: 512 mono
	input  wire        x384,         // OSD: 512 as 512x384 (screens 5 / 7 as the two entries)
	input  wire        mc8,          // #EFF7 D5: multicolour 8x1
	input  wire        m384,         // #EFF7 D6: 384x304
	input  wire        fc_en,        // OSD: FlashColor
	input  wire        ulap,         // ULA+ palette on
	output wire [7:0]  fm_cur,       // noflic: {entry of point 0, entry of point 1} of this T state (with t_tick)
	input  wire [7:0]  fm_prev,      // the same of the last frame, the clock after t_tick
	input  wire        fm_mix,       // mix this line
	output reg         sd_rd = 1'b0,
	output reg  [16:0] sd_addr = 17'd0,
	input  wire        sd_done,
	input  wire [7:0]  sd_data,
	output reg  [15:0] sd_late = 16'd0,
	output reg  [14:0] vram_raddr = 15'd0,
	input  wire [7:0]  vram_rdata,
	output reg         lb_we = 1'b0,
	output reg  [10:0] lb_addr = 11'd0,
	output reg  [12:0] lb_data = 13'd0,  // {FlashColor mix, entry 1, entry 2}
	output reg  [3:0]  idx_out = 4'd0     // colour on the output now (first point of this T state): palette writes
);

localparam VIS_H1 = 224;
localparam M_STD = 3'd0, M_SCR1 = 3'd1, M_HICOL = 3'd2, M_HIRES = 3'd3, M_16C = 3'd4, M_512 = 3'd5, M_384 = 3'd6, M_512M = 3'd7;

reg [4:0] fcnt = 5'd0;
always @(posedge clk) if (frame_tick) fcnt <= fcnt + 5'd1;
wire flash = fcnt[4];


wire [2:0] mode_now = m16 ? M_16C : m512 ? ((mc8 && !m512_mono) ? M_512M : M_512) : m384 ? M_384 : mc8 ? M_HICOL : pff[2] ? M_HIRES : pff[1] ? M_HICOL : pff[0] ? M_SCR1 : M_STD;

// ---------------------------------------------------------------- fetch
wire [8:0] py = line - PAPER_V;
wire in_py = (line >= PAPER_V) && (line < PAPER_V + 192);
wire [8:0] fh = hpos + FETCH_LEAD - PAPER_H;
wire in_f = (hpos + FETCH_LEAD >= PAPER_H) && (hpos + FETCH_LEAD < PAPER_H + 128) && (fh[1:0] == 2'd0);
wire [4:0] fcol = fh[6:2];
wire [12:0] pix_off = {py[7:6], py[2:0], py[5:3], fcol};     // pixel byte, 0..#17FF
wire [9:0]  att_off = {py[7:3], fcol};                       // attribute, 0..#2FF
// 384x304 group addresses
wire [9:0] fh10 = {1'b0, hpos} + FETCH_LEAD - PAPER_H;
wire signed [7:0] k384 = fh10[9:2];                          // cell -8..39 (0..31 the paper columns)
wire c384 = (k384 >= 8'sd0) && (k384 <= 8'sd31);
wire in_f384 = (mode_now == M_384) && (line >= 9'd16) && (fh10[1:0] == 2'd0) && (k384 >= -8'sd8) && (k384 <= 8'sd38);
wire [8:0] v384 = (line >= PAPER_V) ? line - PAPER_V : line + 9'd240;
wire vp384 = in_py;                                          // a paper line: page 5 / 7, else page 4 / 6
wire [2:0] pg384 = {1'b1, scr, vp384};
wire [4:0] hc384 = c384 ? k384[4:0] : k384[7] ? {2'b11, k384[2:0]} : {2'b01, k384[2:0]};
wire [12:0] pa384 = {v384[7:6], v384[2:0], v384[5:3], hc384};
wire [12:0] aa384 = {1'b1, vp384, 1'b0, v384[7:3], hc384};
wire mx384 = c384 && vp384 && mc8;                           // paper with multicolour
// the SDRAM bytes of a group are asked for one group earlier (SD_LEAD = FETCH_LEAD + 4 T states) and kept in two
// banks by the group's column parity, so 4 reads (512x384 multicolour) have ~2 groups of time
localparam SD_LEAD = FETCH_LEAD + 4;
wire [8:0] sfh = hpos + SD_LEAD - PAPER_H;
wire s_in_f = (hpos + SD_LEAD >= PAPER_H) && (hpos + SD_LEAD < PAPER_H + 128) && (sfh[1:0] == 2'd0);
wire [12:0] s_pix = {py[7:6], py[2:0], py[5:3], sfh[6:2]};
wire [9:0] sfh10 = {1'b0, hpos} + SD_LEAD - PAPER_H;
wire signed [7:0] sk = sfh10[9:2];
wire sc384 = (sk >= 8'sd0) && (sk <= 8'sd31);
wire s_in_f384 = (mode_now == M_384) && (line >= 9'd16) && (sfh10[1:0] == 2'd0) && (sk >= -8'sd8) && (sk <= 8'sd38);
wire [4:0] shc384 = sc384 ? sk[4:0] : sk[7] ? {2'b11, sk[2:0]} : {2'b01, sk[2:0]};
wire [12:0] spa384 = {v384[7:6], v384[2:0], v384[5:3], shc384};
wire [12:0] saa384 = {1'b1, vp384, 1'b0, v384[7:3], shc384};
wire smx384 = sc384 && vp384 && mc8;
wire [13:0] spix384 = smx384 ? {1'b0, spa384} : {sc384, spa384};
wire [13:0] satt384 = smx384 ? {1'b1, spa384} : {sc384, saa384};
wire [13:0] pix384 = mx384 ? {1'b0, pa384} : {c384, pa384};
wire [13:0] att384 = mx384 ? {1'b1, pa384} : {c384, aa384};

reg [3:0] fst = 4'd0;
reg fx = 1'b0, nxt_x = 1'b0;
reg [7:0] f_b2 = 8'd0, h7a = 8'd0, h7b = 8'd0, h7a2 = 8'd0;
reg [7:0] nxt_7a = 8'd0, nxt_7b = 8'd0, nxt_7a2 = 8'd0, nxt_7b2 = 8'd0;
wire x_now = x384 && (mode_now == M_512 || mode_now == M_512M);   // a 512x384 group (screen 5 + screen 7)
reg [7:0] nxt_a = 8'd0, nxt_b = 8'd0, nxt_a2 = 8'd0, nxt_b2 = 8'd0, f_a = 8'd0, f_b = 8'd0;
reg [2:0] nxt_m = 3'd0, fm = 3'd0;
reg [13:0] a_off = 14'd0, b_off = 14'd0;
reg [2:0] nxt_hc = 3'd0, fhc = 3'd0;
reg nxt_nf = 1'b0, fnf = 1'b0, fd = 1'b0;
reg [14:0] a2_addr = 15'd0, b2_addr = 15'd0;
reg [12:0] pix_off_q = 13'd0;
reg [9:0] att_off_q = 10'd0;
always @(posedge clk) if (fst == 4'd0) begin pix_off_q <= pix_off; att_off_q <= att_off; end
wire nf_now = 1'b0;                                          // (two screens a group: the old noflic, not used)
reg nxt_sd = 1'b0;                                           // the group's bytes are C, D (384: SDRAM line)
// BRAM read: address set in state k, data taken in state k + 3. Noflic: A, B from page 5, then A2, B2 from page 7.
// 512x384: A, B, A2, B2 of screen 5, then the same of screen 7 (states 4..10)
always @(posedge clk) begin
	case (fst)
		4'd0: if (t_tick && in_f384) begin                     // 384x304: the SDRAM path below
			nxt_sd <= 1'b1; nxt_m <= M_384; nxt_nf <= 1'b0; nxt_x <= 1'b0;   // (set at the request; the bytes come before the group)
		end else if (t_tick && in_py && in_f && mode_now != M_384) begin
			fm <= mode_now;
			fhc <= pff[5:3];
			fnf <= nf_now || x_now;                            // (screen 5 first: noflic, 512x384)
			fx <= x_now;
			fd <= nf_now || mode_now == M_512 || mode_now == M_512M;   // four bytes: noflic or 512
			a2_addr <= nf_now ? {1'b1, (mode_now == M_SCR1), pix_off} : {scr && !x_now, 1'b1, pix_off};
			b2_addr <= nf_now ? {1'b1, (mode_now == M_STD) ? {4'b0110, att_off} : (mode_now == M_SCR1) ?
				{4'b1110, att_off} : {1'b1, pix_off}} : {scr && !x_now, 4'b1110, att_off};
			a_off <= {(mode_now == M_SCR1), pix_off};
			vram_raddr <= {(nf_now || x_now) ? 1'b0 : scr, (mode_now == M_SCR1), pix_off};
			case (mode_now)
				M_STD, M_512, M_512M: b_off <= {4'b0110, att_off};
				M_SCR1:  b_off <= {4'b1110, att_off};
				default: b_off <= {1'b1, pix_off};             // hicolour attributes / hires right / 16c
			endcase
			fst <= 4'd1;
		end
		4'd1: begin vram_raddr <= {fnf ? 1'b0 : scr, b_off}; fst <= 4'd2; end
		4'd2: begin vram_raddr <= a2_addr; fst <= 4'd3; end
		4'd3: begin f_a <= vram_rdata; vram_raddr <= b2_addr; fst <= 4'd4; end
		4'd4: begin
			f_b <= vram_rdata;
			vram_raddr <= {1'b1, 1'b0, pix_off_q};             // screen 7 points #0000 (512x384)
			if (fd) fst <= 4'd5;
			else begin
				nxt_a <= f_a; nxt_b <= vram_rdata; nxt_a2 <= f_a; nxt_b2 <= vram_rdata;
				nxt_m <= fm; nxt_hc <= fhc; nxt_nf <= 1'b0; nxt_sd <= 1'b0; nxt_x <= 1'b0; fst <= 4'd0;
			end
		end
		4'd5: begin nxt_a2 <= vram_rdata; vram_raddr <= {1'b1, 4'b0110, att_off_q}; fst <= 4'd6; end
		4'd6: if (!fx) begin
			nxt_a <= f_a; nxt_b <= f_b; nxt_b2 <= vram_rdata;
			nxt_m <= fm; nxt_hc <= fhc; nxt_nf <= fnf; nxt_sd <= 1'b0; nxt_x <= 1'b0; fst <= 4'd0;
		end else begin
			f_b2 <= vram_rdata; vram_raddr <= {1'b1, 1'b1, pix_off_q}; fst <= 4'd7;
		end
		4'd7: begin h7a <= vram_rdata; vram_raddr <= {1'b1, 4'b1110, att_off_q}; fst <= 4'd8; end
		4'd8: begin h7b <= vram_rdata; fst <= 4'd9; end
		4'd9: begin h7a2 <= vram_rdata; fst <= 4'd10; end
		default: begin
			nxt_a <= f_a; nxt_b <= f_b; nxt_b2 <= f_b2;
			nxt_7a <= h7a; nxt_7b <= h7b; nxt_7a2 <= h7a2; nxt_7b2 <= vram_rdata;
			nxt_m <= fm; nxt_hc <= fhc; nxt_nf <= 1'b0; nxt_sd <= 1'b0; nxt_x <= 1'b1; fst <= 4'd0;
		end
	endcase
end

// SDRAM bytes of a group, asked for one group early (above), into bank [column parity]: C, D = a 16-colour group
// (page 4 / 6, #0000 / #2000 + pixel address), a 512 multicolour group (its attributes, same addresses), or a
// 384x304 group (pixel, attribute); E, F = 512x384 multicolour: the attributes of screen 7 (page 6) while C, D are
// those of screen 5 (page 4). sd_late counts groups shown before their bytes came.
reg [2:0] sst = 3'd0;                                         // 0 idle, k: waiting for byte k - 1
reg q_pend = 1'b0, q_par = 1'b0, q4 = 1'b0, s_par = 1'b0, s4 = 1'b0;
reg [16:0] q_a0 = 17'd0, q_a1 = 17'd0, q_a2 = 17'd0, q_a3 = 17'd0, s_a1 = 17'd0, s_a2 = 17'd0, s_a3 = 17'd0;
reg [7:0] bc0 = 8'd0, bc1 = 8'd0, bd0 = 8'd0, bd1 = 8'd0, be0 = 8'd0, be1 = 8'd0, bf0 = 8'd0, bf1 = 8'd0;
reg [1:0] bval = 2'b00, breq = 2'b00;                         // bank filled / asked for (a group right after a
                                                              // mode switch has no request: not counted late)
wire s_grp = t_tick && (s_in_f384 || (in_py && s_in_f && (mode_now == M_16C || mode_now == M_512M)));
wire sx4 = x384 && mode_now == M_512M;
wire cons, cons_par;                                          // a group using SDRAM bytes starts (pixel side)
always @(posedge clk) begin
	sd_rd <= 1'b0;
	if (s_grp) begin
		q_pend <= 1'b1;
		q_par <= s_in_f384 ? sfh10[2] : sfh[2];
		breq[s_in_f384 ? sfh10[2] : sfh[2]] <= 1'b1;
		q4 <= !s_in_f384 && sx4;
		if (s_in_f384) begin
			q_a0 <= {1'b1, scr, vp384, spix384}; q_a1 <= {1'b1, scr, vp384, satt384};
		end else if (sx4) begin
			q_a0 <= {1'b1, 1'b0, 1'b0, 1'b0, s_pix}; q_a1 <= {1'b1, 1'b0, 1'b0, 1'b1, s_pix};
			q_a2 <= {1'b1, 1'b1, 1'b0, 1'b0, s_pix}; q_a3 <= {1'b1, 1'b1, 1'b0, 1'b1, s_pix};
		end else begin
			q_a0 <= {1'b1, scr, 1'b0, 1'b0, s_pix}; q_a1 <= {1'b1, scr, 1'b0, 1'b1, s_pix};
		end
	end
	if (cons) begin
		bval[cons_par] <= 1'b0;
		breq[cons_par] <= 1'b0;
		if (!bval[cons_par] && breq[cons_par]) sd_late <= sd_late + 16'd1;
	end
	if (sst == 3'd0) begin
		if (q_pend && !s_grp) begin
			q_pend <= 1'b0;
			s_par <= q_par; s4 <= q4; s_a1 <= q_a1; s_a2 <= q_a2; s_a3 <= q_a3;
			sd_addr <= q_a0; sd_rd <= 1'b1;
			sst <= 3'd1;
		end
	end else if (sd_done) begin
		case (sst)
			3'd1: if (s_par) bc1 <= sd_data; else bc0 <= sd_data;
			3'd2: if (s_par) bd1 <= sd_data; else bd0 <= sd_data;
			3'd3: if (s_par) be1 <= sd_data; else be0 <= sd_data;
			default: if (s_par) bf1 <= sd_data; else bf0 <= sd_data;
		endcase
		if (sst == (s4 ? 3'd4 : 3'd2)) begin
			bval[s_par] <= 1'b1;
			sst <= 3'd0;
		end else begin
			sd_addr <= (sst == 3'd1) ? s_a1 : (sst == 3'd2) ? s_a2 : s_a3;
			sd_rd <= 1'b1;
			sst <= sst + 3'd1;
		end
	end
end

// ---------------------------------------------------------------- pixels
wire vis = (hpos >= VIS_H0) && (hpos < VIS_H1);
wire [8:0] ph = hpos - PAPER_H;
wire paper = in_py && (hpos >= PAPER_H) && (hpos < PAPER_H + 128);
wire area384 = (mode_now == M_384) && (line >= 9'd16) && (hpos >= VIS_H0);   // 384x304: all cells, no border
wire pa_ar = paper || area384;
wire grp = (ph[1:0] == 2'd0);
reg [7:0] cur_a = 8'd0, cur_b = 8'd0, cur_c = 8'd0, cur_d = 8'd0, cur_a2 = 8'd0, cur_b2 = 8'd0;
reg [7:0] cur_e = 8'd0, cur_f = 8'd0;
wire dpar = ph[2];                                            // column parity of the group starting now
assign cons = t_tick && pa_ar && grp && (nxt_m == M_16C || nxt_m == M_512M || nxt_sd);
assign cons_par = dpar;
wire [7:0] nxt_c = dpar ? bc1 : bc0, nxt_d = dpar ? bd1 : bd0, nxt_e = dpar ? be1 : be0, nxt_f = dpar ? bf1 : bf0;
reg [2:0] cur_m = 3'd0;
reg cur_sd = 1'b0, cur_x = 1'b0;
reg [7:0] cur_7a = 8'd0, cur_7b = 8'd0, cur_7a2 = 8'd0, cur_7b2 = 8'd0;
wire gx = grp ? nxt_x : cur_x;
wire [7:0] g7a = grp ? nxt_7a : cur_7a, g7b = grp ? nxt_7b : cur_7b;
wire [7:0] g7a2 = grp ? nxt_7a2 : cur_7a2, g7b2 = grp ? nxt_7b2 : cur_7b2;
reg [2:0] cur_hc = 3'd0;
wire [7:0] ga = grp ? nxt_a : cur_a;
wire [7:0] gb = grp ? nxt_b : cur_b;
wire [7:0] ga2 = grp ? nxt_a2 : cur_a2;
wire [7:0] gb2 = grp ? nxt_b2 : cur_b2;
wire [7:0] gc = grp ? nxt_c : cur_c;
wire [7:0] gd = grp ? nxt_d : cur_d;
wire [7:0] ge = grp ? nxt_e : cur_e;
wire [7:0] gf = grp ? nxt_f : cur_f;
wire [2:0] gm = grp ? nxt_m : cur_m;
wire [2:0] ghc = grp ? nxt_hc : cur_hc;
wire gsd = grp ? nxt_sd : cur_sd;
wire [7:0] lA = gsd ? gc : ga;                      // lo-res pixel byte / attribute (384x304: from the SDRAM)
wire [7:0] lB = gsd ? gd : gb;

// lo-res: 2 pixels of byte A at bit 2 * ph[1:0], colours from attribute B
wire [2:0] bi = {ph[1:0], 1'b0};
wire fca = fc_en && !ulap;                          // FlashColor in effect
wire fl = flash && !ulap && !fca;
wire lp0 = lA[3'd7 - bi] ^ (lB[7] & fl);
wire lp1 = lA[3'd6 - bi] ^ (lB[7] & fl);
function [5:0] inkc(input [7:0] at);                // colour entries of an attribute
	inkc = ulap ? {at[7:6], 1'b0, at[2:0]} : {2'b00, at[6], at[2:0]};
endfunction
function [5:0] papc(input [7:0] at);
	papc = ulap ? {at[7:6], 1'b1, at[5:3]} : {2'b00, at[6], at[5:3]};
endfunction
wire [5:0] ink = inkc(lB);
wire [5:0] pap = papc(lB);
wire [23:0] qlo = {lp0 ? ink : pap, lp0 ? ink : pap, lp1 ? ink : pap, lp1 ? ink : pap};
wire lq0 = ga2[3'd7 - bi] ^ (gb2[7] & fl);          // the second screen (noflic)
wire lq1 = ga2[3'd6 - bi] ^ (gb2[7] & fl);
wire [5:0] ink2 = inkc(gb2);
wire [5:0] pap2 = papc(gb2);
// hires: 4 pixels, T states 0, 1 from A, 2, 3 from B
wire [7:0] hb = ph[1] ? gb : ga;
wire [3:0] hn = ph[0] ? hb[3:0] : hb[7:4];
wire [7:0] hb2 = ph[1] ? gb2 : ga2;
wire [3:0] hn2 = ph[0] ? hb2[3:0] : hb2[7:4];
wire [5:0] hink = ulap ? {3'b011, ghc} : {3'b001, ghc};
wire [5:0] hpap = ulap ? {3'b011, ~ghc} : {3'b001, ~ghc};
// 16 colours: byte of this T state, two points
wire [7:0] cb = (ph[1:0] == 2'd0) ? gc : (ph[1:0] == 2'd1) ? ga : (ph[1:0] == 2'd2) ? gd : gb;
wire [5:0] c16l = {2'b00, cb[6], cb[2:0]};
wire [5:0] c16r = {2'b00, cb[7], cb[5:3]};
// 512: byte and attribute of this T state (T 0, 1: the first pair, T 2, 3: the second), 4 points
wire [7:0] f5b = ph[1] ? ga2 : ga;
wire [7:0] f5a = (gm == M_512M) ? (ph[1] ? gd : gc) : (ph[1] ? gb2 : gb);   // attribute: 8x8 or 8x1 (SDRAM)
wire [3:0] f5n = (ph[0] ? f5b[3:0] : f5b[7:4]) ^ {4{f5a[7] & fl & !m512_mono}};
wire [5:0] f5i = m512_mono ? 6'd7 : inkc(f5a);
wire [5:0] f5p = m512_mono ? 6'd0 : papc(f5a);
wire [23:0] q512 = {f5n[3] ? f5i : f5p, f5n[2] ? f5i : f5p, f5n[1] ? f5i : f5p, f5n[0] ? f5i : f5p};
// 512x384: the same points of screen 7 (entry 2)
wire [7:0] f7b = ph[1] ? g7a2 : g7a;
wire [7:0] f7a = (gm == M_512M) ? (ph[1] ? gf : ge) : (ph[1] ? g7b2 : g7b);   // multicolour: page 6 (SDRAM)
wire [3:0] f7n = (ph[0] ? f7b[3:0] : f7b[7:4]) ^ {4{f7a[7] & fl & !m512_mono}};
wire [5:0] f7i = m512_mono ? 6'd7 : inkc(f7a);
wire [5:0] f7p = m512_mono ? 6'd0 : papc(f7a);
wire [23:0] q512s7 = {f7n[3] ? f7i : f7p, f7n[2] ? f7i : f7p, f7n[1] ? f7i : f7p, f7n[0] ? f7i : f7p};
// border: ULA+ = paper of CLUT 0 (hires: the hires paper), else the port colour (bright with #F6)
wire [5:0] bord = !ulap ? {2'b00, border_bri, border} : (mode_now == M_HIRES) ? {3'b011, ~pff[5:3]} :
	{3'b001, border};

wire [8:0] hx = hpos - VIS_H0;
wire [9:0] x0 = {hx[7:0], 2'b00};

reg [23:0] cq_n, cq2_n;          // the 4 colours of this T state (screen 5 / the screen, screen 7 / the same)
// FlashColor: attribute and points of this T state (lo-res modes and 512 colour)
wire g512 = (gm == M_512 || gm == M_512M);
wire [7:0] fc_at = g512 ? f5a : lB;
wire [3:0] fc_pt = g512 ? f5n : {lp0, lp0, lp1, lp1};
wire fc_cell = pa_ar && fca && fc_at[7] && !(g512 && gx) && gm != M_16C && gm != M_HIRES && !(gm == M_512 && m512_mono);
wire [5:0] fc_i = inkc(fc_at), fc_p = papc(fc_at);
wire [3:0] mq_n = fc_cell ? fc_pt : 4'd0;           // points to mix
always @* begin
	if (fc_cell)
		cq2_n = {fc_pt[3] ? fc_p : 6'd0, fc_pt[2] ? fc_p : 6'd0, fc_pt[1] ? fc_p : 6'd0, fc_pt[0] ? fc_p : 6'd0};
	else if (paper && g512)
		cq2_n = gx ? q512s7 : q512;
	else if (paper && gm == M_16C)
		cq2_n = {c16l, c16l, c16r, c16r};
	else if (paper && gm == M_HIRES)
		cq2_n = {hn2[3] ? hink : hpap, hn2[2] ? hink : hpap, hn2[1] ? hink : hpap, hn2[0] ? hink : hpap};
	else if (area384 || (paper && gm == M_384))
		cq2_n = qlo;
	else if (paper)
		cq2_n = {lq0 ? ink2 : pap2, lq0 ? ink2 : pap2, lq1 ? ink2 : pap2, lq1 ? ink2 : pap2};
	else
		cq2_n = {4{bord}};
end
always @* begin
	if (fc_cell)
		cq_n = {fc_pt[3] ? fc_i : 6'd0, fc_pt[2] ? fc_i : 6'd0, fc_pt[1] ? fc_i : 6'd0, fc_pt[0] ? fc_i : 6'd0};
	else if (paper && g512)
		cq_n = q512;
	else if (paper && gm == M_16C)
		cq_n = {c16l, c16l, c16r, c16r};
	else if (paper && gm == M_HIRES)
		cq_n = {hn[3] ? hink : hpap, hn[2] ? hink : hpap, hn[1] ? hink : hpap, hn[0] ? hink : hpap};
	else if (pa_ar)
		cq_n = qlo;
	else
		cq_n = {4{bord}};
end

reg [2:0] wcnt = 3'd0;
reg [23:0] cq = 24'd0, cq2 = 24'd0;   // 4 colours, first in [23:18]
reg [3:0] mq = 4'd0;                   // FlashColor mix of the 4 points, first in [3]
reg [9:0] xb = 10'd0;
reg lpar = 1'b0;
// noflic: the two points of this T state for the frame buffer; mixable mode now
assign fm_cur = {cq_n[21:18], cq_n[9:6]};
wire fm_mode = !ulap && (mode_now == M_STD || mode_now == M_SCR1 || mode_now == M_HICOL);
reg fmx = 1'b0;
reg [7:0] pv = 8'd0;
wire [5:0] e2 = (fmx && !mq[3]) ? {2'b00, wcnt[2] || wcnt == 3'd3 ? pv[7:4] : pv[3:0]} : cq2[23:18];

always @(posedge clk) begin
	lb_we <= 1'b0;
	if (t_tick) begin
		if (pa_ar && grp) begin
			cur_a <= nxt_a; cur_b <= nxt_b; cur_c <= nxt_c; cur_d <= nxt_d; cur_m <= nxt_m; cur_hc <= nxt_hc;
			cur_e <= nxt_e; cur_f <= nxt_f;
			cur_a2 <= nxt_a2; cur_b2 <= nxt_b2; cur_sd <= nxt_sd;
			cur_x <= nxt_x; cur_7a <= nxt_7a; cur_7b <= nxt_7b; cur_7a2 <= nxt_7a2; cur_7b2 <= nxt_7b2;
		end
		idx_out <= cq_n[21:18];
		if (vis) begin
			cq <= cq_n;
			cq2 <= cq2_n;
			mq <= mq_n;
			xb <= x0;
			lpar <= line[0];
			fmx <= fm_mix && fm_mode;
			wcnt <= 3'd5;
		end
	end else if (wcnt == 3'd5) begin                   // fm_prev comes now
		pv <= fm_prev;
		wcnt <= 3'd4;
	end else if (wcnt != 3'd0) begin
		wcnt <= wcnt - 3'd1;
		lb_we <= 1'b1;
		lb_addr <= {lpar, xb + (3'd4 - wcnt)};
		lb_data <= {mq[3], cq[23:18], e2};
		mq <= {mq[2:0], 1'b0};
		cq <= {cq[17:0], 6'd0};
		cq2 <= {cq2[17:0], 6'd0};
	end
end

endmodule
