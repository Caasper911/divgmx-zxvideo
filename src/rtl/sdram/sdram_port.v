// clk_sys (108 MHz) side of the SDRAM: a FIFO of shadow writes (every RAM write of the host, {page, offset}) and
// a read port for the renderer (priority over writes). One access at a time through the toggle handshake of
// sdram_ctrl (54 MHz, the same PLL: related clocks, timed by STA).
module sdram_port (
	input  wire        clk,
	input  wire        ready,        // sdram_ctrl init done (54 MHz domain, level)
	// shadow writes
	input  wire        wr,
	input  wire [16:0] wr_addr,
	input  wire [7:0]  wr_data,
	// renderer read
	input  wire        rd,           // pulse; hold rd_addr until rd_done
	input  wire [16:0] rd_addr,
	output reg         rd_done = 1'b0,
	output reg  [7:0]  rd_data = 8'd0,
	output reg         overflow = 1'b0,  // sticky: a shadow write was lost
	// to sdram_ctrl
	output reg         req = 1'b0,
	output reg         we = 1'b0,
	output reg  [16:0] addr = 17'd0,
	output reg  [7:0]  wdata = 8'd0,
	input  wire        ack,
	input  wire [7:0]  rdata
);

// write FIFO, 16 entries
reg [24:0] fifo [0:15];
reg [3:0] wp = 4'd0, rp = 4'd0;
wire empty = (wp == rp);
wire full = (wp + 4'd1 == rp);
always @(posedge clk) if (wr) begin
	if (!full) begin fifo[wp] <= {wr_addr, wr_data}; wp <= wp + 4'd1; end
	else overflow <= 1'b1;
end

reg rd_pend = 1'b0;
always @(posedge clk) if (rd) rd_pend <= 1'b1; else if (rd_done) rd_pend <= 1'b0;

reg [1:0] ready_s = 2'b00;
reg ack_q = 1'b0;
reg busy = 1'b0, busy_rd = 1'b0;
always @(posedge clk) begin
	ready_s <= {ready_s[0], ready};
	ack_q <= ack;
	rd_done <= 1'b0;
	if (busy) begin
		if (ack_q == req) begin              // ack followed req: done
			busy <= 1'b0;
			if (busy_rd) begin rd_data <= rdata; rd_done <= 1'b1; end
		end
	end else if (ready_s[1] && !rd_done) begin
		if (rd_pend) begin
			we <= 1'b0; addr <= rd_addr; req <= ~req; busy <= 1'b1; busy_rd <= 1'b1;
		end else if (!empty) begin
			we <= 1'b1; {addr, wdata} <= fifo[rp]; rp <= rp + 4'd1; req <= ~req; busy <= 1'b1; busy_rd <= 1'b0;
		end
	end
end

endmodule
