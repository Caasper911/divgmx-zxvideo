// OSD window over the picture (clk_pix): 32 x 18 characters of 8x8, every point 2x2, at X0, Y0 (512 x 288).
// Text: osd_rom (fixed rows) with the value fields filled here: items (rows 1..15) from column 18, the status row
// 16: INT state from column 8, mode from column 23. Colours: title row white on blue, the chosen item black on
// grey, the rest white (status / help grey) on the picture darkened to 1/4.
// Latency: the window is computed for h + 1 (2 clocks of ROMs), so it lines up with the line buffer output
// (1 clock behind h).
module osd_draw #(
	parameter X0 = 104,
	parameter Y0 = 176
) (
	input  wire        clk,
	input  wire [9:0]  h,
	input  wire [9:0]  v,
	input  wire        on,
	input  wire [3:0]  sel,
	input  wire [31:0] set,
	input  wire [1:0]  sv_st,
	input  wire        locked,
	input  wire [3:0]  mode,         // 0 standard, 1 screen 1, 2 hicolour, 3 hires, 4 16 colours, 5 noflic, 6 ULA+, 7 512x192, 8 16C 1024x768, 9 512 multicolour, 10 512 on 1024x768, 11 512x384, 12 Layer 2, 13 Layer 2 on 1024x768, 14 the standard / Timex screen on 1024x768
	input  wire [23:0] pic,          // the picture {R, G, B}, lined up with the window
	output reg  [23:0] rgb
);

// ---------------------------------------------------------------- stage 0: position of h + 1
wire [9:0] hh = h + 10'd1;
wire [9:0] dx = hh - X0;
wire [9:0] dy = v - Y0;
wire win0 = on && hh >= X0 && hh < X0 + 512 && v >= Y0 && v < Y0 + 288;
wire [4:0] col0 = dx[8:4];
wire [4:0] row0 = dy[8:4];

wire [7:0] tq, fq;
reg [7:0] code;

reg s1_win = 1'b0, s2_win = 1'b0;
reg [4:0] s1_col = 5'd0;
reg [4:0] s1_row = 5'd0, s2_row = 5'd0;
reg [2:0] s1_ln = 3'd0, s1_px = 3'd0, s2_px = 3'd0;
always @(posedge clk) begin
	s1_win <= win0; s1_col <= col0; s1_row <= row0; s1_ln <= dy[3:1]; s1_px <= dx[3:1];
	s2_win <= s1_win; s2_row <= s1_row; s2_px <= s1_px;
end

// ---------------------------------------------------------------- stage 1: character code
function [7:0] ch8(input [63:0] s, input [3:0] i);   // character i of an 8-character string
	ch8 = (i < 4'd8) ? s[63 - 8 * i -: 8] : 8'h20;
endfunction

wire [1:0] ffm = set[1:0];
wire signed [4:0] hsh = set[7:3], vsh = set[12:8];
wire [1:0] scl = set[14:13];

function [63:0] num(input signed [4:0] x);           // "+3", "-8", " 0"
	reg [4:0] a;
	begin
		a = x[4] ? -x : x;
		num = {(x == 5'sd0) ? 8'h20 : x[4] ? 8'h2D : 8'h2B, 8'h30 + {3'd0, a}, 48'h202020202020};
	end
endfunction

reg [63:0] vstr;
always @* begin
	case (s1_row)
		5'd1: vstr = (ffm == 2'd0) ? "Palette " : (ffm == 2'd1) ? "Timex   " : "Off     ";
		5'd2: vstr = set[2] ? "On      " : "Off     ";
		5'd3: vstr = (set[21:20] == 2'd0) ? "Off     " : (set[21:20] == 2'd1) ? "16C     " : (set[21:20] == 2'd2) ? "ZX      " :
			"All     ";
		5'd4: vstr = (set[18:17] == 2'd0) ? "Colour  " : (set[18:17] == 2'd1) ? "Mono    " : "Off     ";
		5'd5: vstr = set[22] ? "On      " : "Off     ";
		5'd6: vstr = set[19] ? "On      " : "Off     ";
		5'd7: vstr = set[15] ? "Off     " : set[24] ? "On      " : "Auto    ";
		5'd8: vstr = set[16] ? "Off     " : "On      ";
		5'd9: vstr = set[23] ? "Off     " : "On      ";
		5'd10: vstr = num(hsh);
		5'd11: vstr = num(vsh);
		5'd12: vstr = (scl == 2'd0) ? "Off     " : (scl == 2'd1) ? "25%     " : "50%     ";
		5'd13: vstr = set[25] ? "On      " : "Off     ";
		5'd14: vstr = (sv_st == 2'd1) ? "Busy... " : (sv_st == 2'd2) ? "Saved   " : (sv_st == 2'd3) ? "Error   " :
			"        ";
		default: vstr = "        ";
	endcase
end
reg [63:0] mstr;
always @* case (mode)
	4'd1: mstr = "Screen 1";
	4'd2: mstr = "Hicolour";
	4'd3: mstr = "Hires   ";
	4'd4: mstr = "16 col  ";
	4'd5: mstr = "Noflic  ";
	4'd6: mstr = "ULA+    ";
	4'd7: mstr = "512x192 ";
	4'd8: mstr = "16C 1024";
	4'd9: mstr = "512 Mc  ";
	4'd10: mstr = "1024 512";
	4'd11: mstr = "512x384 ";
	4'd12: mstr = "Layer 2 ";
	4'd13: mstr = "L2 1024 ";
	4'd14: mstr = "ZX 1024 ";
	default: mstr = "Standard";
endcase

always @* begin
	code = tq;
	if (s1_row >= 5'd1 && s1_row <= 5'd15 && s1_col >= 5'd18 && s1_col < 5'd26)
		code = ch8(vstr, s1_col - 5'd18);
	else if (s1_row == 5'd16 && s1_col >= 5'd8 && s1_col < 5'd16)
		code = ch8(locked ? "locked  " : "no INT  ", s1_col - 5'd8);
	else if (s1_row == 5'd16 && s1_col >= 5'd23 && s1_col < 5'd31)
		code = ch8(mstr, s1_col - 5'd23);
	if (code < 8'h20 || code > 8'h7F) code = 8'h20;
end

osd_rom u_rom (.clk(clk), .taddr({row0, col0}), .tq(tq), .faddr({code[6:0], s1_ln}), .fq(fq));

// ---------------------------------------------------------------- stage 2: the point
wire pt = fq[3'd7 - s2_px];
wire title = (s2_row == 5'd0);
wire chosen = (s2_row == {1'b0, sel} + 5'd1);
wire grey = (s2_row >= 5'd16);
wire [23:0] dim = {2'b00, pic[23:18], 2'b00, pic[15:10], 2'b00, pic[7:2]};
always @* begin
	if (!s2_win)
		rgb = pic;
	else if (title)
		rgb = pt ? 24'hFFFFFF : 24'h1040A0;
	else if (chosen)
		rgb = pt ? 24'h000000 : 24'hC0C0C0;
	else
		rgb = pt ? (grey ? 24'hA0A0A0 : 24'hFFFFFF) : dim;
end

endmodule
