// ZX bus listener (clk_sys 108 MHz). Never drives the bus.
// A write is taken once per /WR low period, FILT samples after /WR and /MREQ (or /IORQ) went low: address and data
// are long valid by then (Z80 /WR low ~1.5 T = 430 ns at 3.5 MHz, ~100 ns at 14 MHz).
// Memory writes into pages 5 / 7 go to the video RAM: #4000-#7FFF = page 5, #C000-#FFFF = page #7FFD D2..D0.
// Ports (Pentagon 128 decoding): #FE (A0 = 0): border D2..D0; #7FFD (A15 = 0, A1 = 0): paging, D5 locks it;
// Timex #FF (A7..A0 = #FF): screen mode; #EFF7 (full decoding): D0 = Pentagon 16 colours. Cleared by /RESET.
// Every RAM write (#4000-#FFFF) also goes out as a shadow write {page, offset} for the SDRAM.
module zx_sniff #(
	parameter FILT = 4
) (
	input  wire        clk,
	input  wire [15:0] bus_a,
	input  wire [7:0]  bus_d,
	input  wire        bus_nmreq,
	input  wire        bus_niorq,
	input  wire        bus_nwr,
	input  wire        bus_nm1,
	input  wire        bus_nreset,
	// video RAM write port: {page 7, offset 13..0}
	output reg         vram_we = 1'b0,
	output reg  [14:0] vram_addr = 15'd0,
	output reg  [7:0]  vram_d = 8'd0,
	// mode registers
	output reg  [2:0]  border = 3'd0,
	output reg  [7:0]  p7ffd = 8'd0,
	output reg  [7:0]  pff = 8'd0,
	output reg  [7:0]  peff7 = 8'd0,
	// shadow of the whole RAM (SDRAM): {page 2..0, offset 13..0}
	output reg         sh_we = 1'b0,
	output reg  [16:0] sh_addr = 17'd0
);

reg [15:0] a1, a2;
reg [7:0] d1, d2;
reg [1:0] mreq_s = 2'b11, iorq_s = 2'b11, wr_s = 2'b11, m1_s = 2'b11, rst_s = 2'b11;
always @(posedge clk) begin
	a1 <= bus_a; a2 <= a1;
	d1 <= bus_d; d2 <= d1;
	mreq_s <= {mreq_s[0], bus_nmreq};
	iorq_s <= {iorq_s[0], bus_niorq};
	wr_s   <= {wr_s[0], bus_nwr};
	m1_s   <= {m1_s[0], bus_nm1};
	rst_s  <= {rst_s[0], bus_nreset};
end
wire mreq = ~mreq_s[1], iorq = ~iorq_s[1], wr = ~wr_s[1], m1 = ~m1_s[1];

reg [3:0] wr_cnt = 4'd0;
always @(posedge clk) begin
	if (wr && (mreq || iorq)) begin
		if (wr_cnt != 4'd15) wr_cnt <= wr_cnt + 4'd1;
	end else
		wr_cnt <= 4'd0;
end
wire strobe = (wr_cnt == FILT);

reg [3:0] rst_cnt = 4'd0;
wire reset = (rst_cnt == 4'd15);

always @(posedge clk) begin
	vram_we <= 1'b0;
	sh_we <= 1'b0;
	if (!rst_s[1]) begin if (rst_cnt != 4'd15) rst_cnt <= rst_cnt + 4'd1; end else rst_cnt <= 4'd0;
	if (reset) begin
		p7ffd <= 8'd0;
		pff <= 8'd0;
		peff7 <= 8'd0;
	end
	else if (strobe) begin
		if (mreq) begin
			vram_addr <= {a2[15], a2[13:0]};
			vram_d <= d2;
			sh_we <= (a2[15:14] != 2'b00);
			sh_addr <= {a2[15:14] == 2'b01 ? 3'd5 : a2[15:14] == 2'b10 ? 3'd2 : p7ffd[2:0], a2[13:0]};
			if (a2[15:14] == 2'b01)
				vram_we <= 1'b1;
			else if (a2[15:14] == 2'b11 && (p7ffd[2:0] == 3'd5 || p7ffd[2:0] == 3'd7)) begin
				vram_we <= 1'b1;
				vram_addr[14] <= p7ffd[1];      // 5 = 101 -> 0, 7 = 111 -> 1
			end
		end else if (iorq && !m1) begin
			if (!a2[0]) border <= d2[2:0];
			if (!a2[15] && !a2[1] && !p7ffd[5]) p7ffd <= d2;
			if (a2[7:0] == 8'hFF) pff <= d2;
			if (a2 == 16'hEFF7) peff7 <= d2;
		end
	end
end

endmodule
