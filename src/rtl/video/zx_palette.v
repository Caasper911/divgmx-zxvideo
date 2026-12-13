// Palette of 16 colours x 12 bits {R, G, B} (as the Pentagon 4096 TopBoard: three 16 x 4 RAMs), clk_sys.
// Write: the entry of the colour now on the output (widx: the border while a program writes it) gets wd.
// Reset (power-up and host /RESET): the standard colours, level 10 normal, 15 bright.
// Read: three combinational ports (noflic: two indices a point; the third for 16C 1024x768); en = 0 gives the standard colours whatever the
// entries hold.
module zx_palette (
	input  wire        clk,
	input  wire        rst,
	input  wire        we,
	input  wire [3:0]  widx,
	input  wire [11:0] wd,
	input  wire        en,
	input  wire [3:0]  ridx,
	output wire [11:0] rgb,
	input  wire [3:0]  ridx2,
	output wire [11:0] rgb2,
	input  wire [3:0]  ridx3,
	output wire [11:0] rgb3
);

function [11:0] std_pal(input [3:0] x);
	reg [3:0] lv;
	begin
		lv = x[3] ? 4'd15 : 4'd10;
		std_pal = {x[1] ? lv : 4'd0, x[2] ? lv : 4'd0, x[0] ? lv : 4'd0};
	end
endfunction

reg [11:0] pal [0:15];
integer i;
initial for (i = 0; i < 16; i = i + 1) pal[i] = std_pal(i);
always @(posedge clk) begin
	if (rst) begin
		for (i = 0; i < 16; i = i + 1) pal[i] <= std_pal(i);
	end else if (we)
		pal[widx] <= wd;
end

assign rgb = en ? pal[ridx] : std_pal(ridx);
assign rgb2 = en ? pal[ridx2] : std_pal(ridx2);
assign rgb3 = en ? pal[ridx3] : std_pal(ridx3);

endmodule
