// clk_sys (108 MHz) side of the SDRAM: a FIFO of shadow writes (every RAM write of the host, {page, offset}; the
// second write input wr2 (Layer 2) waits one clock when both come together), a read port for the renderer
// (priority over writes), a burst read port of 8 bytes (Layer 2, after the writes) and a burst port of 8 bytes
// read or write (frame mixing, last: a late burst there costs only the mixing of a line). One access at a time through the toggle handshake of
// sdram_ctrl (54 MHz, the same PLL: related clocks, timed by STA).
module sdram_port (
	input  wire        clk,
	input  wire        ready,        // sdram_ctrl init done (54 MHz domain, level)
	// shadow writes
	input  wire        wr,
	input  wire [21:0] wr_addr,
	input  wire [7:0]  wr_data,
	input  wire        wr2,
	input  wire [21:0] wr2_addr,
	input  wire [7:0]  wr2_data,
	// renderer read
	input  wire        rd,           // pulse; hold rd_addr until rd_done
	input  wire [21:0] rd_addr,
	output reg         rd_done = 1'b0,
	output reg  [7:0]  rd_data = 8'd0,
	// burst read (8 bytes)
	input  wire        b_rd,         // pulse; hold b_addr until b_done
	input  wire [21:0] b_addr,
	output reg         b_done = 1'b0,
	output reg  [63:0] b_data = 64'd0, // also the data of a c burst read
	// burst read / write (8 bytes), lowest priority
	input  wire        c_rd,         // pulse; hold c_we, c_addr, c_wdata until c_done
	input  wire        c_we,
	input  wire [21:0] c_addr,
	input  wire [63:0] c_wdata,
	output reg         c_done = 1'b0,
	output reg         overflow = 1'b0,  // sticky: a shadow write was lost
	// to sdram_ctrl
	output reg         req = 1'b0,
	output reg         we = 1'b0,
	output reg         bl8 = 1'b0,
	output reg  [21:0] addr = 22'd0,
	output reg  [7:0]  wdata = 8'd0,
	output reg  [63:0] wdata64 = 64'd0,
	input  wire        ack,
	input  wire [7:0]  rdata,
	input  wire [63:0] rdata64
);

// write FIFO, 16 entries
reg [29:0] fifo [0:15];
reg [3:0] wp = 4'd0, rp = 4'd0;
wire empty = (wp == rp);
wire full = (wp + 4'd1 == rp);
reg p2 = 1'b0;
reg [29:0] p2_d = 30'd0;
always @(posedge clk) begin
	if (wr2) begin p2 <= 1'b1; p2_d <= {wr2_addr, wr2_data}; end
	if (wr || p2) begin
		if (!full) begin fifo[wp] <= wr ? {wr_addr, wr_data} : p2_d; wp <= wp + 4'd1; end
		else overflow <= 1'b1;
		if (!wr && !wr2) p2 <= 1'b0;
	end
end

reg rd_pend = 1'b0;
always @(posedge clk) if (rd) rd_pend <= 1'b1; else if (rd_done) rd_pend <= 1'b0;
reg b_pend = 1'b0;
always @(posedge clk) if (b_rd) b_pend <= 1'b1; else if (b_done) b_pend <= 1'b0;
reg c_pend = 1'b0;
always @(posedge clk) if (c_rd) c_pend <= 1'b1; else if (c_done) c_pend <= 1'b0;

reg [1:0] ready_s = 2'b00;
reg ack_q = 1'b0;
reg busy = 1'b0, busy_rd = 1'b0, busy_b = 1'b0, busy_c = 1'b0;
always @(posedge clk) begin
	ready_s <= {ready_s[0], ready};
	ack_q <= ack;
	rd_done <= 1'b0;
	b_done <= 1'b0;
	c_done <= 1'b0;
	if (busy) begin
		if (ack_q == req) begin              // ack followed req: done
			busy <= 1'b0;
			if (busy_rd) begin rd_data <= rdata; rd_done <= 1'b1; end
			if (busy_b) begin b_data <= rdata64; b_done <= 1'b1; end
			if (busy_c) begin b_data <= rdata64; c_done <= 1'b1; end
		end
	end else if (ready_s[1] && !rd_done && !b_done && !c_done) begin
		if (rd_pend) begin
			we <= 1'b0; bl8 <= 1'b0; addr <= rd_addr; req <= ~req; busy <= 1'b1; busy_rd <= 1'b1; busy_b <= 1'b0;
			busy_c <= 1'b0;
		end else if (!empty) begin
			we <= 1'b1; bl8 <= 1'b0; {addr, wdata} <= fifo[rp]; rp <= rp + 4'd1; req <= ~req; busy <= 1'b1;
			busy_rd <= 1'b0; busy_b <= 1'b0; busy_c <= 1'b0;
		end else if (b_pend) begin
			we <= 1'b0; bl8 <= 1'b1; addr <= b_addr; req <= ~req; busy <= 1'b1; busy_rd <= 1'b0; busy_b <= 1'b1;
			busy_c <= 1'b0;
		end else if (c_pend) begin
			we <= c_we; bl8 <= 1'b1; addr <= c_addr; wdata64 <= c_wdata; req <= ~req; busy <= 1'b1;
			busy_rd <= 1'b0; busy_b <= 1'b0; busy_c <= 1'b1;
		end
	end
end

endmodule
