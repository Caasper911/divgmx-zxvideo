// Line buffer: 2 host lines x 1024 output pixels x 15 bits {R, G, B} (sums of two palette levels, 0..30); address {line parity, x}.
// Written by the renderer (clk_sys), read by the HDMI output (clk_pix, 1 clock latency).
module line_buf (
	input  wire        wclk,
	input  wire        we,
	input  wire [10:0] waddr,
	input  wire [14:0] wdata,
	input  wire        rclk,
	input  wire [10:0] raddr,
	output reg  [14:0] rdata
);
reg [14:0] mem [0:2047];
always @(posedge wclk) if (we) mem[waddr] <= wdata;
always @(posedge rclk) rdata <= mem[raddr];
endmodule
