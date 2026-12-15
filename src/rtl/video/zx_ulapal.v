// ULA+ palette: 64 entries of G3 R3 B2 (clk_sys). Write by entry number; two registered reads (the colour the
// clock after the index; block RAM: Quartus does not always pack the index register of combinational reads) give
// 12-bit {R, G, B} levels 0..15: a 3-bit level x -> {x, x[2]}; blue B1 B0 -> 3 bits {B1, B0, B1 | B0} (as the
// spec), then the same. Power-up and host /RESET fill all entries with the standard colours (64 clocks): entry
// {FLASH, BRIGHT, paper, colour}, normal G R = 5 B = 2, bright 7 7 3.
// The host read back (q3, #FF3B) comes from its own copy with a registered read, so that it is a block RAM too
// (a third combinational read made Quartus build the whole palette from registers, ~600 LE).
module zx_ulapal (
	input  wire        clk,
	input  wire        rst,          // host /RESET
	input  wire        we,
	input  wire [5:0]  widx,
	input  wire [7:0]  wd,
	input  wire [5:0]  ridx,
	output wire [11:0] rgb,
	input  wire [5:0]  ridx2,
	output wire [11:0] rgb2,
	input  wire [5:0]  ridx3,        // the raw entry (read back by the host through #FF3B)
	output reg  [7:0]  q3 = 8'd0
);

reg [7:0] pal [0:63];
reg [7:0] pal3 [0:63];
integer i;
initial for (i = 0; i < 64; i = i + 1) begin pal[i] = 8'd0; pal3[i] = 8'd0; end
// the standard entry: colour i[2:0] (G R B bits 2 1 0), bright i[4]
function [7:0] std_e(input [5:0] i);
	begin
		std_e = {i[2] ? (i[4] ? 3'd7 : 3'd5) : 3'd0, i[1] ? (i[4] ? 3'd7 : 3'd5) : 3'd0,
		         i[0] ? (i[4] ? 2'd3 : 2'd2) : 2'd0};
	end
endfunction

reg [6:0] init = 7'd0;                        // init[6] = 0: filling entry init[5:0]
always @(posedge clk) begin
	if (rst) init <= 7'd0;
	else if (!init[6]) init <= init + 7'd1;
end
wire       pwe = !init[6] || we;
wire [5:0] pwa = init[6] ? widx : init[5:0];
wire [7:0] pwd = init[6] ? wd : std_e(init[5:0]);

always @(posedge clk) if (pwe) pal[pwa] <= pwd;
always @(posedge clk) begin
	if (pwe) pal3[pwa] <= pwd;
	q3 <= pal3[ridx3];
end

function [11:0] lv(input [7:0] p);
	reg [2:0] b3;
	begin
		b3 = {p[1:0], p[1] | p[0]};
		lv = {p[4:2], p[4], p[7:5], p[7], b3, b3[2]};
	end
endfunction

reg [7:0] e1 = 8'd0, e2 = 8'd0;
always @(posedge clk) begin e1 <= pal[ridx]; e2 <= pal[ridx2]; end
assign rgb = lv(e1);
assign rgb2 = lv(e2);

endmodule
