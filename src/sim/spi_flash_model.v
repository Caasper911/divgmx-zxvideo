// SPI flash model (W25Q64 subset, mode 0) for the OSD settings: 03 read, 05 status, 06 write enable,
// D8 64 KB erase, 02 page program. Only 256 bytes from BASE are stored (other addresses read FF).
// Busy (WIP) for ERASE_NS / PROG_NS after CS rises; any command but 05 while busy, or an erase / program without
// write enable, counts as an error.
`timescale 1ns/1ps
module spi_flash_model #(
	parameter [23:0] BASE = 24'h7F0000,
	parameter ERASE_NS = 50000,
	parameter PROG_NS = 5000
) (
	input  wire sck,
	input  wire ncs,
	input  wire mosi,
	output reg  miso = 1'b1
);

reg [7:0] mem [0:255];
integer i, errors = 0, erases = 0, programs = 0;
initial for (i = 0; i < 256; i = i + 1) mem[i] = 8'hFF;

reg wel = 0, wip = 0;
reg [7:0] sh = 0, cmd = 0;
reg [23:0] addr = 0;
integer bitc = 0, nbytes = 0;

function [7:0] rd(input [23:0] a);
	rd = (a >= BASE && a < BASE + 256) ? mem[a - BASE] : 8'hFF;
endfunction

always @(negedge ncs) begin bitc = 0; nbytes = 0; end

always @(posedge sck) if (!ncs) begin
	sh = {sh[6:0], mosi};
	bitc = bitc + 1;
	if (bitc == 8) begin
		bitc = 0;
		if (nbytes == 0) begin
			cmd = sh;
			if (wip && sh != 8'h05) begin errors = errors + 1; $display("flash: command %h while busy", sh); end
			if (sh == 8'h06) wel = 1;
		end else if (nbytes <= 3) begin
			if (cmd == 8'h03 || cmd == 8'h02 || cmd == 8'hD8) addr = {addr[15:0], sh};
		end
		else if (cmd == 8'h02) begin
			if (addr >= BASE && addr < BASE + 256) mem[addr - BASE] = mem[addr - BASE] & sh;
			addr[7:0] = addr[7:0] + 1;
		end
		nbytes = nbytes + 1;
	end
end

always @(negedge sck) if (!ncs) begin
	if (cmd == 8'h03 && nbytes >= 4) miso = rd(addr + nbytes - 4) >> (7 - bitc);
	else if (cmd == 8'h05 && nbytes >= 1) miso = ({6'd0, wel, wip} >> (7 - bitc));
end

reg [23:0] ea;
always @(posedge ncs) begin
	ea = addr;
	if (cmd == 8'hD8 && nbytes >= 4) begin
		if (!wel) begin errors = errors + 1; $display("flash: erase without WREN"); end
		else begin
			wip = 1; erases = erases + 1;
			#(ERASE_NS);
			if (ea[23:16] == BASE[23:16]) for (i = 0; i < 256; i = i + 1) mem[i] = 8'hFF;
			wip = 0; wel = 0;
		end
	end else if (cmd == 8'h02 && nbytes >= 5) begin
		if (!wel) begin errors = errors + 1; $display("flash: program without WREN"); end
		else begin
			wip = 1; programs = programs + 1;
			#(PROG_NS);
			wip = 0; wel = 0;
		end
	end
end

endmodule
