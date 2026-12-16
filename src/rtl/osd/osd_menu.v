// OSD menu (clk_sys): the host keyboard matrix from the sniffed #FE reads, key events, the menu state and the
// settings. The card cannot hide keys from the host: the host program sees every key pressed in the menu too.
//   open / close: CS + SS + M held HOLD_MS;  6 / 7 (Sinclair cursor down / up): item;  5 / 8: change value;
//   Enter: change value / run (Save, Defaults). First event on the press, repeat after 400 ms every 100 ms.
// Matrix: a read of one row (one zero in A15..A8) sets the row; a read of several rows with D4..D0 = 1F releases
// them; no reads for STALE_MS: all released (a program that stopped polling must not leave keys held).
// Settings set[15:0]: [1:0] port #FF (0 palette, 1 Timex, 2 off), [2] 16 colours on, [7:3] shift X, [12:8] shift Y
// (signed -8..+8), [14:13] scanlines (0 off, 1 25 %, 2 50 %), [15] noflic off (0 = Auto), [16] ULA+ off (0 = on),
// [18:17] 512x192 (0 colour, 1 mono, 2 off), [19] FlashColor on, [21:20] No border = 1024x768 (0 off, 1 16C, 2 ZX: the modes 1024x768 can show, 3 all: always), [22] 512x384 on, [23] Layer 2 off (0 = on),
// [24] noflic On (with [15] = 0; noflic: [15] Off, [24] On, neither Auto), [25] NMI reset on (host /NMI resets the
// video modes and palettes), [31:26] 0.
// Items: 0 port #FF, 1 16 colours, 2 No border (1024x768), 3 512x192, 4 512x384, 5 FlashColor, 6 noflic, 7 ULA+, 8 Layer 2,
// 9 shift X, 10 shift Y, 11 scanlines, 12 NMI reset, 13 save, 14 defaults. Loaded from the flash at start (ld_ok), saved by
// the Save item (osd_flash).
module osd_menu #(
	parameter MS       = 108000,   // clk_sys clocks a millisecond
	parameter HOLD_MS  = 500,
	parameter STALE_MS = 200
) (
	input  wire        clk,
	// sniffed keyboard reads
	input  wire        kb_we,
	input  wire [7:0]  kb_rows,      // A15..A8 (0 = row read)
	input  wire [4:0]  kb_d,         // D4..D0 (0 = pressed)
	// flash
	input  wire        ld_done,      // load finished (pulse)
	input  wire        ld_ok,        // the record was valid
	input  wire [31:0] ld_set,
	output reg         sv_start = 1'b0,
	input  wire        sv_busy,
	input  wire        sv_done,      // save finished (pulse)
	input  wire        sv_ok,
	// menu
	output reg         osd_on = 1'b0,
	output reg  [3:0]  sel = 4'd0,
	output reg  [31:0] set = DEFAULTS,
	output reg  [1:0]  sv_st = 2'd0, // 0 idle, 1 busy, 2 saved, 3 error
	output wire [39:0] keys          // row r, bit b = keys[r * 5 + b], 1 = pressed (for tests)
);

localparam [31:0] DEFAULTS = 32'h00000004;   // palette, 16 colours on, noflic Auto, ULA+ on, no shift / scanlines

// ---------------------------------------------------------------- 1 ms tick
reg [16:0] ms_cnt = 17'd0;
reg ms = 1'b0;
always @(posedge clk) begin
	ms <= (ms_cnt == MS - 1);
	ms_cnt <= (ms_cnt == MS - 1) ? 17'd0 : ms_cnt + 17'd1;
end

// ---------------------------------------------------------------- matrix
reg [4:0] kb [0:7];
integer r;
initial for (r = 0; r < 8; r = r + 1) kb[r] = 5'd0;
assign keys = {kb[7], kb[6], kb[5], kb[4], kb[3], kb[2], kb[1], kb[0]};

function one_row(input [7:0] m);   // exactly one zero
	integer i, n;
	begin
		n = 0;
		for (i = 0; i < 8; i = i + 1) if (!m[i]) n = n + 1;
		one_row = (n == 1);
	end
endfunction

reg [7:0] stale = 8'd0;
always @(posedge clk) begin
	if (kb_we) begin
		stale <= 8'd0;
		for (r = 0; r < 8; r = r + 1)
			if (!kb_rows[r]) begin
				if (one_row(kb_rows)) kb[r] <= ~kb_d;
				else if (kb_d == 5'h1F) kb[r] <= 5'd0;
			end
	end else if (ms) begin
		if (stale == STALE_MS) begin
			for (r = 0; r < 8; r = r + 1) kb[r] <= 5'd0;
		end else
			stale <= stale + 8'd1;
	end
end

wire k_cs = kb[0][0], k_ss = kb[7][1], k_m = kb[7][2];
wire k_5 = kb[3][4], k_6 = kb[4][4], k_7 = kb[4][3], k_8 = kb[4][2], k_ent = kb[6][0];
wire combo = k_cs && k_ss && k_m;

// ---------------------------------------------------------------- open / close
reg [9:0] hold = 10'd0;
reg combo_lock = 1'b0;
reg toggle = 1'b0;
always @(posedge clk) begin
	toggle <= 1'b0;
	if (!combo) begin
		hold <= 10'd0;
		combo_lock <= 1'b0;
	end else if (ms && !combo_lock) begin
		if (hold == HOLD_MS - 1) begin
			toggle <= 1'b1;
			combo_lock <= 1'b1;
		end else
			hold <= hold + 10'd1;
	end
end

// ---------------------------------------------------------------- navigation events
// code: 1 up, 2 down, 3 left, 4 right, 5 enter (one key at a time, the first by this order)
wire [2:0] code = combo ? 3'd0 : k_7 ? 3'd1 : k_6 ? 3'd2 : k_5 ? 3'd3 : k_8 ? 3'd4 : k_ent ? 3'd5 : 3'd0;
reg [2:0] code_q = 3'd0;
reg [8:0] rep = 9'd0;
reg [2:0] ev = 3'd0;
always @(posedge clk) begin
	ev <= 3'd0;
	code_q <= code;
	if (code != code_q) begin
		ev <= code;
		rep <= 9'd400;
	end else if (code != 3'd0 && ms) begin
		if (rep == 9'd0) begin
			ev <= code;
			rep <= 9'd100;
		end else
			rep <= rep - 9'd1;
	end
end

// ---------------------------------------------------------------- menu
wire [1:0] ffm = set[1:0];
wire signed [4:0] hsh = set[7:3], vsh = set[12:8];
wire [1:0] scl = set[14:13];
wire [1:0] nfv = set[15] ? 2'd2 : set[24] ? 2'd1 : 2'd0;     // noflic 0 Auto, 1 On, 2 Off
wire inc = (ev == 3'd4) || (ev == 3'd5);
wire dec = (ev == 3'd3);
wire [1:0] nfn = inc ? ((nfv == 2'd2) ? 2'd0 : nfv + 2'd1) : ((nfv == 2'd0) ? 2'd2 : nfv - 2'd1);

always @(posedge clk) begin
	sv_start <= 1'b0;
	if (toggle) osd_on <= !osd_on;
	if (ld_done && ld_ok) set <= ld_set;
	if (sv_done) sv_st <= sv_ok ? 2'd2 : 2'd3;
	if (osd_on && ev != 3'd0) begin
		if (ev == 3'd1) sel <= (sel == 4'd0) ? 4'd14 : sel - 4'd1;
		if (ev == 3'd2) sel <= (sel == 4'd14) ? 4'd0 : sel + 4'd1;
		if (inc || dec)
			case (sel)
				4'd0: set[1:0] <= inc ? ((ffm == 2'd2) ? 2'd0 : ffm + 2'd1) : ((ffm == 2'd0) ? 2'd2 : ffm - 2'd1);
				4'd1: set[2] <= !set[2];
				4'd2: set[21:20] <= inc ? set[21:20] + 2'd1 : set[21:20] - 2'd1;
				4'd3: set[18:17] <= inc ? ((set[18:17] == 2'd2) ? 2'd0 : set[18:17] + 2'd1) :
				                          ((set[18:17] == 2'd0) ? 2'd2 : set[18:17] - 2'd1);
				4'd4: set[22] <= !set[22];
				4'd5: set[19] <= !set[19];
				4'd6: begin set[15] <= (nfn == 2'd2); set[24] <= (nfn == 2'd1); end
				4'd7: set[16] <= !set[16];
				4'd8: set[23] <= !set[23];
				4'd9: if (inc && hsh != 5'sd8) set[7:3] <= hsh + 5'sd1;
				      else if (dec && hsh != -5'sd8) set[7:3] <= hsh - 5'sd1;
				4'd10: if (inc && vsh != 5'sd8) set[12:8] <= vsh + 5'sd1;
				      else if (dec && vsh != -5'sd8) set[12:8] <= vsh - 5'sd1;
				4'd11: set[14:13] <= inc ? ((scl == 2'd2) ? 2'd0 : scl + 2'd1) : ((scl == 2'd0) ? 2'd2 : scl - 2'd1);
				4'd12: set[25] <= !set[25];
				4'd13: if (inc && !sv_busy) begin sv_start <= 1'b1; sv_st <= 2'd1; end
				default: if (inc) set <= DEFAULTS;
			endcase
	end
end

endmodule
