// DivGMX loader (loader_core; tops: divgmx_loader below, divgmx_loader_dbg): the factory configuration in bank 0 of the configuration flash (W25Q64). Reads the boot record
// (osd_flash: 44 42 slot ~slot at BADDR) and reconfigures into slot 1..13 at slot * 512 KB (remote update).
// No record (or a bad one): slot 1. Failed loads (the previous configuration ended by watchdog / nSTATUS / CRC,
// the FPGA came back here): slot 1; two failed loads in a row: stay here (nothing on the HDMI, the bus released).
// The bus outputs as the card in idle: BUF_DIR 00, /ROMOE /IORQGE drivers off, /INT /WAIT /BUSRQ released.
// Everything at 12.5 MHz (CLK_50MHZ / 4): the remote update block wants less than 20 MHz.
module loader_core #(
	parameter [23:0] BADDR = 24'h7E0000,
	parameter [3:0]  SLOTS = 4'd13,
	parameter        WAIT = 16'd12500,    // 1 ms before the first flash access
	// debug (divgmx_loader_dbg: values on the HDMI): hold DBG_HOLD clocks before the reconfiguration; DBG_AUTO = 1:
	// the slot of the record always, boot address written as address[23:2] (mode 0), after one failed load as the
	// whole address (mode 1), two failed loads: stay
	parameter [27:0] DBG_HOLD = 28'd0,
	parameter        DBG_AUTO = 0
) (
	input  wire        CLK_50MHZ,
	input  wire        DATA0,
	output reg         ASDO = 1'b0,
	output reg         DCLK = 1'b0,
	output reg         NCSO = 1'b1,
	output wire        SD_NCS,
	output wire [1:0]  BUF_DIR,
	output wire        BUS_NINT,
	output wire        BUS_NWAIT,
	output wire        BUS_NBUSRQ,
	output wire        BUS_NROMOE,
	output wire        BUS_NIORQGE,
	output wire [159:0] dbg            // 5 rows of 8 hex digits: rec, ba1, ba2, {trig1, trig2, st, mode, slot, 0}, din
);

assign BUF_DIR = 2'b00;
assign BUS_NINT = 1'b1;
assign BUS_NWAIT = 1'b1;
assign BUS_NBUSRQ = 1'b1;
assign BUS_NROMOE = 1'b0;
assign BUS_NIORQGE = 1'b0;
assign SD_NCS = 1'b1;

reg [1:0] div = 2'd0;
always @(posedge CLK_50MHZ) div <= div + 2'd1;
wire clk = div[1];

// remote update block
reg [2:0] ru_param = 3'd0;
reg [1:0] ru_src = 2'd0;
reg ru_rd = 1'b0, ru_wr = 1'b0, ru_cfg = 1'b0;
reg [21:0] ru_din = 22'd0;
wire [28:0] ru_dout;
wire ru_busy;
ru_block u_ru (.clk(clk), .param(ru_param), .source(ru_src), .rd(ru_rd), .wr(ru_wr), .din(ru_din),
	.dout(ru_dout), .busy(ru_busy), .reconfig(ru_cfg));

localparam S_WAIT = 0, S_SPI = 1, S_TRIG1 = 2, S_TRIG2 = 3, S_PICK = 4, S_WDOG = 5, S_ADDR = 6, S_GO = 7,
	S_RU = 8, S_HALT = 9, S_BA1 = 10, S_BA2 = 11;

reg [3:0] st = S_WAIT, st_ret = S_WAIT;
reg [15:0] t = 16'd0;
reg [5:0] nbit = 6'd0;           // SPI: 32 bits out (03 + address), then 32 bits in
reg [31:0] sh = 32'd0;
reg [31:0] rec = 32'hFFFFFFFF;
reg [4:0] trig1 = 5'd0, trig2 = 5'd0;
reg [3:0] slot = 4'd1;
reg [3:0] ru_t = 4'd0;
reg [28:0] ba1 = 29'd0, ba2 = 29'd0;    // boot addresses of the previous two loads (as the block gives them)
reg mode = 1'b0;
reg [27:0] hold = 28'd0;

wire [7:0] r0 = rec[31:24], r1 = rec[23:16], r2 = rec[15:8], r3 = rec[7:0];
wire rec_ok = r0 == 8'h44 && r1 == 8'h42 && r3 == ~r2 && r2[7:4] == 4'd0 && r2[3:0] != 4'd0 && r2[3:0] <= SLOTS;
wire err1 = |(trig1 & 5'b01110), err2 = |(trig2 & 5'b01110);
wire [23:0] slot_addr = {1'b0, slot, 19'd0};
wire [21:0] addr_din = mode ? slot_addr[21:0] : slot_addr[23:2];
assign dbg = {rec, 3'd0, ba1, 3'd0, ba2, 3'd0, trig1, 3'd0, trig2, st, 3'd0, mode, slot, 4'd0, 10'd0, addr_din};

// a remote update access: start it (rd / wr one clock), wait for busy and its end, go on to st_ret
task ru_go(input [2:0] p, input [1:0] s, input r, input w, input [21:0] d, input [3:0] ret);
	begin
		ru_param <= p; ru_src <= s; ru_rd <= r; ru_wr <= w; ru_din <= d; ru_t <= 4'd0; st_ret <= ret; st <= S_RU;
	end
endtask

always @(posedge clk) begin
	ru_rd <= 1'b0;
	ru_wr <= 1'b0;
	case (st)
		S_WAIT: begin
			t <= t + 16'd1;
			if (t == WAIT) begin
				NCSO <= 1'b0; sh <= {8'h03, BADDR}; ASDO <= 1'b0; nbit <= 6'd0; t <= 16'd0; st <= S_SPI;
			end
		end
		S_SPI: begin                                   // SPI mode 0 at clk / 2
			if (!DCLK) begin
				DCLK <= 1'b1;
				if (nbit[5]) sh <= {sh[30:0], DATA0};      // the second 32 bits: data from the flash
			end else begin
				DCLK <= 1'b0;
				nbit <= nbit + 6'd1;
				if (!nbit[5]) begin sh <= {sh[30:0], 1'b0}; ASDO <= sh[30]; end   // next bit after the fall
				if (nbit == 6'd63) begin NCSO <= 1'b1; rec <= sh; st <= S_TRIG1; end
			end
		end
		S_TRIG1: ru_go(3'b111, 2'b01, 1'b1, 1'b0, 22'd0, S_TRIG2);
		S_TRIG2: begin
			trig1 <= ru_dout[4:0];
			ru_go(3'b111, 2'b10, 1'b1, 1'b0, 22'd0, S_BA1);
		end
		S_BA1: begin
			trig2 <= ru_dout[4:0];
			ru_go(3'b100, 2'b01, 1'b1, 1'b0, 22'd0, S_BA2);
		end
		S_BA2: begin
			ba1 <= ru_dout;
			ru_go(3'b100, 2'b10, 1'b1, 1'b0, 22'd0, S_PICK);
		end
		S_PICK: begin
			ba2 <= ru_dout;
			if (err1 && err2)
				st <= S_HALT;
			else begin
				if (DBG_AUTO) begin
					slot <= rec_ok ? r2[3:0] : 4'd1;
					mode <= err1;
				end else
					slot <= (rec_ok && !err1) ? r2[3:0] : 4'd1;
				st <= S_WDOG;
			end
		end
		S_WDOG: ru_go(3'b011, 2'b00, 1'b0, 1'b1, 22'd0, S_ADDR);           // watchdog off
		S_ADDR: ru_go(3'b100, 2'b00, 1'b0, 1'b1, addr_din, S_GO);          // boot address
		S_GO: begin                                                         // held until the FPGA reconfigures
			if (hold != DBG_HOLD) hold <= hold + 28'd1;
			else ru_cfg <= 1'b1;
		end
		S_RU: begin
			if (ru_t != 4'd15) ru_t <= ru_t + 4'd1;
			if (ru_t >= 4'd4 && !ru_busy) st <= st_ret;
		end
		default: ;                                                          // S_HALT
	endcase
end

endmodule

// the loader top (no debug outputs)
module divgmx_loader (
	input  wire        CLK_50MHZ,
	input  wire        DATA0,
	output wire        ASDO,
	output wire        DCLK,
	output wire        NCSO,
	output wire        SD_NCS,
	output wire [1:0]  BUF_DIR,
	output wire        BUS_NINT,
	output wire        BUS_NWAIT,
	output wire        BUS_NBUSRQ,
	output wire        BUS_NROMOE,
	output wire        BUS_NIORQGE
);
loader_core u_ld (.CLK_50MHZ(CLK_50MHZ), .DATA0(DATA0), .ASDO(ASDO), .DCLK(DCLK), .NCSO(NCSO), .SD_NCS(SD_NCS),
	.BUF_DIR(BUF_DIR), .BUS_NINT(BUS_NINT), .BUS_NWAIT(BUS_NWAIT), .BUS_NBUSRQ(BUS_NBUSRQ), .BUS_NROMOE(BUS_NROMOE),
	.BUS_NIORQGE(BUS_NIORQGE), .dbg());
endmodule
