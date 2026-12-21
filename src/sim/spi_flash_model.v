// SPI flash model (W25Q64 subset, mode 0) for the OSD settings: 03 read, 05 status, 06 write enable,
// D8 64 KB erase, 20 4 KB erase, 02 page program. Only 256 bytes from BASE and 256 from BASE2 (the boot record of
// the loader) are stored (other addresses read FF).
// Busy (WIP) for ERASE_NS / PROG_NS after CS rises; any command but 05 while busy, or an erase / program without
// write enable, counts as an error.
`timescale 1ns/1ps
module spi_flash_model #(
	parameter [23:0] BASE = 24'h7F0000,
	parameter [23:0] BASE2 = 24'h7E0000,
	parameter ERASE_NS = 50000,
	parameter PROG_NS = 5000
) (
	input  wire sck,
	input  wire ncs,
	input  wire mosi,
	output reg  miso = 1'b1
);

reg [7:0] mem [0:255];
reg [7:0] mem2 [0:255];
integer i, errors = 0, erases = 0, erases4k = 0, programs = 0;
initial for (i = 0; i < 256; i = i + 1) begin mem[i] = 8'hFF; mem2[i] = 8'hFF; end

reg wel = 0, wip = 0;
reg [7:0] sh = 0, cmd = 0;
reg [23:0] addr = 0;
integer bitc = 0, nbytes = 0;

function [7:0] rd(input [23:0] a);
	rd = (a >= BASE && a < BASE + 256) ? mem[a - BASE] : (a >= BASE2 && a < BASE2 + 256) ? mem2[a - BASE2] : 8'hFF;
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
			if (cmd == 8'h03 || cmd == 8'h02 || cmd == 8'hD8 || cmd == 8'h20) addr = {addr[15:0], sh};
		end
		else if (cmd == 8'h02) begin
			if (addr >= BASE && addr < BASE + 256) mem[addr - BASE] = mem[addr - BASE] & sh;
			if (addr >= BASE2 && addr < BASE2 + 256) mem2[addr - BASE2] = mem2[addr - BASE2] & sh;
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
	if ((cmd == 8'hD8 || cmd == 8'h20) && nbytes >= 4) begin
		if (!wel) begin errors = errors + 1; $display("flash: erase without WREN"); end
		else begin
			wip = 1;
			if (cmd == 8'h20) erases4k = erases4k + 1; else erases = erases + 1;
			#(ERASE_NS);
			if (cmd == 8'hD8 ? ea[23:16] == BASE[23:16] : ea[23:12] == BASE[23:12])
				for (i = 0; i < 256; i = i + 1) mem[i] = 8'hFF;
			if (cmd == 8'hD8 ? ea[23:16] == BASE2[23:16] : ea[23:12] == BASE2[23:12])
				for (i = 0; i < 256; i = i + 1) mem2[i] = 8'hFF;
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
