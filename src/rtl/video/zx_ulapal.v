// ULA+ palette: 64 entries of G3 R3 B2 (clk_sys). Write by entry number; two combinational reads (noflic) give
// 12-bit {R, G, B} levels 0..15: a 3-bit level x -> {x, x[2]}; blue B1 B0 -> 3 bits {B1, B0, B1 | B0} (as the
// spec), then the same. All entries black at power-up (programs write the palette before turning it on).
// The host read back (q3, #FF3B) comes from its own copy with a registered read, so that it is a block RAM too
// (a third combinational read made Quartus build the whole palette from registers, ~600 LE).
module zx_ulapal (
	input  wire        clk,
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
always @(posedge clk) if (we) pal[widx] <= wd;
always @(posedge clk) begin
	if (we) pal3[widx] <= wd;
	q3 <= pal3[ridx3];
end

function [11:0] lv(input [7:0] p);
	reg [2:0] b3;
	begin
		b3 = {p[1:0], p[1] | p[0]};
		lv = {p[4:2], p[4], p[7:5], p[7], b3, b3[2]};
	end
endfunction

assign rgb = lv(pal[ridx]);
assign rgb2 = lv(pal[ridx2]);

endmodule
