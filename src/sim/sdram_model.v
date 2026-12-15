// Behavioural MT48LC32M8A2 for the tests: bank 0, 512 KB kept (address {row[11], row[10], row[6:0], column}: the
// shadow at 0, Layer 2 banks 8..15 at row[11] = 1, the noflic frame buffer (1 MB) at row[10] = 1, the rest aliases), CAS latency 2, burst 1; READ / WRITE without A10
// keep the row open (bursts of READs), with A10 close it. Checks: no access before the mode register is set,
// ACT -> READ / WRITE at least 2 clocks, READ / WRITE only on an open row, no ACT on an open row, refresh gap <= 7.8 us after init. Read data: driven
// tAC = 6 ns after the clock after READ, held tOH = 2.7 ns after the next clock (sampled there by the controller).
`timescale 1ns/1ps
module sdram_model (
	input  wire        clk,
	inout  wire [7:0]  dq,
	input  wire [12:0] a,
	input  wire [1:0]  ba,
	input  wire        dqm,
	input  wire        nras,
	input  wire        ncas,
	input  wire        nwe
);
reg [7:0] mem [0:524287];
integer errors = 0, reads = 0, writes = 0, refs = 0;
reg mrs = 1'b0, open = 1'b0;
reg [11:0] row = 12'd0;
integer since_act = 99;
realtime last_ref = 0.0, max_gap = 0.0;
reg p1 = 1'b0;
reg [18:0] p1_a = 19'd0;
reg [7:0] q = 8'd0;
reg oe = 1'b0;
assign dq = oe ? q : 8'hzz;

integer i;
initial for (i = 0; i < 524288; i = i + 1) mem[i] = 8'hEE;

always @(posedge clk) begin
	since_act = since_act + 1;
	// read data of the READ one clock ago
	if (p1) begin q <= #6 mem[p1_a]; oe <= #6 1'b1; end
	else oe <= #2.7 1'b0;
	p1 <= 1'b0;
	case ({nras, ncas, nwe})
		3'b000: mrs <= 1'b1;
		3'b001: begin
			if (mrs && refs > 0 && $realtime - last_ref > max_gap) max_gap = $realtime - last_ref;
			last_ref = $realtime; refs = refs + 1;
		end
		3'b011: begin
			if (!mrs) begin errors = errors + 1; $display("sdram: ACT before MRS"); end
			if (open) begin errors = errors + 1; $display("sdram: ACT on an open row"); end
			row <= a[11:0]; open <= 1'b1; since_act = 0;
		end
		3'b101, 3'b100: begin
			if (!open || since_act < 2) begin errors = errors + 1; $display("sdram: access without ACT / tRCD (%0d)", since_act); end
			if (a[10]) open <= 1'b0;
			if (nwe) begin p1 <= 1'b1; p1_a <= {row[11], row[10], row[6:0], a[9:0]}; reads = reads + 1; end
			else begin mem[{row[11], row[10], row[6:0], a[9:0]}] <= dq; writes = writes + 1; end
		end
		default: ;
	endcase
end
endmodule
