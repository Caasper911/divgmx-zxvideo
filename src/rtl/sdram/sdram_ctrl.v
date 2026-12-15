// SDRAM controller for MT48LC32M8A2 (8 bit), clk = 54 MHz, CAS latency 2, single accesses with auto precharge, or a
// burst read of 8 bytes (bl8: one ACT, 8 READs on columns addr[9:3] 0..7 back to back, the last one with auto
// precharge; rdata64 = the 8 bytes, the first in [7:0], valid on ack), or a burst write of 8 bytes (bl8 with we:
// one ACT, 8 WRITEs of wdata64 bytes 0..7 on columns addr[9:3] 0..7, the last one with auto precharge).
// Scheme of divgmx_basic (proven on this board at 84 MHz): commands / data out on the falling clk edge, DRAM_CLK =
// clk (through DDIO), read data captured on a rising edge. Bank 0 only: row = addr[21:10], column = addr[9:0].
// Request interface (another, related clock domain, e.g. 108 MHz of the same PLL): the requester sets we / addr /
// wdata, then toggles req; they stay stable until ack toggles back (rdata valid then).
// Refresh: one AUTO REFRESH every REF_PERIOD clocks (8192 rows / 64 ms = 7.8 us; 400 x 18.5 ns = 7.4 us).
module sdram_ctrl #(
	parameter INIT_WAIT = 8192,      // ~150 us at 54 MHz (>= 100 us)
	parameter REF_PERIOD = 400,
	parameter BURST = 1              // 0: a bl8 read is done as 8 single READs (ACT, READ with auto precharge each)
) (
	input  wire        clk,
	input  wire        req,          // toggle
	input  wire        we,
	input  wire        bl8,          // burst of 8: read (we = 0) / write of wdata64 (we = 1)
	input  wire [21:0] addr,
	input  wire [7:0]  wdata,
	input  wire [63:0] wdata64,
	output reg         ack = 1'b0,   // toggle
	output reg  [7:0]  rdata = 8'd0,
	output reg  [63:0] rdata64 = 64'd0,
	output reg         ready = 1'b0, // init done
	// SDRAM pins (DRAM_CLK made outside: DDIO of clk)
	inout  wire [7:0]  dram_dq,
	output reg  [12:0] dram_a = 13'd0,
	output reg  [1:0]  dram_ba = 2'd0,
	output reg         dram_dqm = 1'b1,
	output reg         dram_nras = 1'b1,
	output reg         dram_ncas = 1'b1,
	output reg         dram_nwe = 1'b1
);

localparam C_NOP = 3'b111, C_ACT = 3'b011, C_RD = 3'b101, C_WR = 3'b100, C_PRE = 3'b010, C_REF = 3'b001,
           C_MRS = 3'b000;

// next command, decided on the rising edge, put on the pins on the falling edge
reg [2:0] cmd = C_NOP;
reg [12:0] a_n = 13'd0;
reg dqm_n = 1'b1, oe_n = 1'b0;
reg [7:0] dq_n = 8'd0;
reg oe = 1'b0;
reg [7:0] dq_o = 8'd0;
always @(negedge clk) begin
	{dram_nras, dram_ncas, dram_nwe} <= cmd;
	dram_a <= a_n;
	dram_ba <= 2'b00;
	dram_dqm <= dqm_n;
	oe <= oe_n;
	dq_o <= dq_n;
end
assign dram_dq = oe ? dq_o : 8'hzz;

localparam S_INIT = 4'd0, S_PRE = 4'd1, S_REF1 = 4'd2, S_REF2 = 4'd3, S_MRS = 4'd4, S_IDLE = 4'd5,
           S_RCD = 4'd6, S_CMD = 4'd7, S_WAIT = 4'd8, S_BRD = 4'd9, S_BWR = 4'd10;

reg [3:0] st = S_INIT;
reg [13:0] cnt = 14'd0;
reg [8:0] ref_cnt = 9'd0;
reg req_seen = 1'b0;
reg op_we = 1'b0, op_bl8 = 1'b0;
reg [21:0] op_a = 22'd0;
reg [2:0] rcnt = 3'd0, ccnt = 3'd0;  // burst: READs issued, bytes captured
reg [7:0] op_d = 8'd0;
reg [63:0] op_d64 = 64'd0;
reg [2:0] rd_pipe = 3'd0;        // read data capture: 3 rising edges after the READ decision edge

always @(posedge clk) begin
	cmd <= C_NOP;
	oe_n <= 1'b0;
	if (ref_cnt != 9'd0) ref_cnt <= ref_cnt - 9'd1;

	// read capture: READ decided at P0, on the pins at N0, taken by the SDRAM at P1 = T0 (+ DRAM_CLK pin delay d);
	// CL2: data valid from T1 + d + tAC (6 ns) to T2 + d + tOH (2.7 ns), T2 = P3: taken at P3
	rd_pipe <= {rd_pipe[1:0], 1'b0};
	if (rd_pipe[2]) begin
		rdata <= dram_dq;
		rdata64 <= {dram_dq, rdata64[63:8]};
		ccnt <= ccnt + 3'd1;
		if (!op_bl8 || ccnt == 3'd7) ack <= ~ack;
	end

	case (st)
		S_INIT: if (cnt == INIT_WAIT) begin cnt <= 14'd0; st <= S_PRE; end else cnt <= cnt + 14'd1;
		S_PRE: begin
			cmd <= C_PRE; a_n <= 13'h0400;       // A10: all banks
			dqm_n <= 1'b1;
			st <= S_REF1; cnt <= 14'd0;
		end
		S_REF1, S_REF2: begin
			if (cnt == 14'd0) cmd <= C_REF;
			if (cnt == 14'd7) begin cnt <= 14'd0; st <= st + 4'd1; end else cnt <= cnt + 14'd1;
		end
		S_MRS: begin
			if (cnt == 14'd0) begin
				cmd <= C_MRS;
				a_n <= 13'b000_1_00_010_0_000;    // single write, CL2, sequential, burst 1
			end
			if (cnt == 14'd3) begin cnt <= 14'd0; st <= S_IDLE; ready <= 1'b1; dqm_n <= 1'b0; ref_cnt <= REF_PERIOD; end
			else cnt <= cnt + 14'd1;
		end
		S_IDLE: begin
			if (ref_cnt == 9'd0) begin
				cmd <= C_REF;
				ref_cnt <= REF_PERIOD;
				cnt <= 14'd5;                    // tRFC 66 ns = 4 clocks
				st <= S_WAIT;
			end else if (req != req_seen) begin
				req_seen <= req;
				op_we <= we; op_bl8 <= bl8; op_a <= addr; op_d <= wdata; op_d64 <= wdata64; ccnt <= 3'd0; rcnt <= 3'd0;
				cmd <= C_ACT;
				a_n <= {1'b0, addr[21:10]};      // row
				st <= S_RCD;
			end
		end
		S_RCD: st <= S_CMD;                      // tRCD 20 ns: one NOP (2 clocks ACT -> RD / WR)
		S_CMD: begin
			a_n <= {3'b001, op_a[9:0]};          // A10: auto precharge
			if (op_we && op_bl8) begin                 // burst write: byte 0, then S_BWR
				cmd <= C_WR; oe_n <= 1'b1; dq_n <= op_d64[7:0]; a_n <= {3'b000, op_a[9:3], 3'd0};
				op_d64 <= {8'd0, op_d64[63:8]};
				rcnt <= 3'd1;
				st <= S_BWR;
			end else if (op_we) begin
				cmd <= C_WR; oe_n <= 1'b1; dq_n <= op_d;
				ack <= ~ack;
				cnt <= 14'd4;                    // tWR + tRP before the next ACT (tRC 66 ns from ACT)
				st <= S_WAIT;
			end else if (op_bl8 && !BURST) begin
				cmd <= C_RD; a_n <= {3'b001, op_a[9:3], rcnt};
				rd_pipe <= 3'b001;
				rcnt <= rcnt + 3'd1;
				cnt <= 14'd4;
				st <= S_WAIT;
			end else if (op_bl8) begin
				cmd <= C_RD; a_n <= {3'b000, op_a[9:3], 3'd0};
				rd_pipe <= {rd_pipe[1:0], 1'b1};
				rcnt <= 3'd1;
				st <= S_BRD;
			end else begin
				cmd <= C_RD;
				rd_pipe <= 3'b001;
				cnt <= 14'd4;
				st <= S_WAIT;
			end
		end
		S_BRD: begin
			cmd <= C_RD; a_n <= {2'b00, rcnt == 3'd7, op_a[9:3], rcnt};
			rd_pipe <= {rd_pipe[1:0], 1'b1};
			rcnt <= rcnt + 3'd1;
			if (rcnt == 3'd7) begin cnt <= 14'd4; st <= S_WAIT; end
		end
		S_BWR: begin
			cmd <= C_WR; oe_n <= 1'b1; dq_n <= op_d64[7:0]; a_n <= {2'b00, rcnt == 3'd7, op_a[9:3], rcnt};
			op_d64 <= {8'd0, op_d64[63:8]};
			rcnt <= rcnt + 3'd1;
			if (rcnt == 3'd7) begin ack <= ~ack; cnt <= 14'd4; st <= S_WAIT; end   // tWR + tRP
		end
		S_WAIT: if (cnt == 14'd0) begin
			if (op_bl8 && !BURST && rcnt != 3'd0) begin  // next single read of the 8
				cmd <= C_ACT; a_n <= {1'b0, op_a[21:10]}; st <= S_RCD;
			end else st <= S_IDLE;
		end else cnt <= cnt - 14'd1;
		default: st <= S_IDLE;
	endcase
end

endmodule
