// Video RAM: pages 5 and 7 of the host, 2 x 16 KB = 32 M9K. Address {page 7, offset 13..0}.
// Simple dual port, one clock (clk_sys): write from the bus listener, read by the renderer (2 clocks latency:
// address register + data register).
module zx_vram (
	input  wire        clk,
	input  wire        we,
	input  wire [14:0] waddr,
	input  wire [7:0]  wdata,
	input  wire [14:0] raddr,
	output reg  [7:0]  rdata
);
reg [7:0] mem [0:32767];
reg [14:0] raddr_r;
always @(posedge clk) begin
	if (we) mem[waddr] <= wdata;
	raddr_r <= raddr;
	rdata <= mem[raddr_r];
end
endmodule
