// Bitstream switch port (clk_sys), ZX-UNO style: OUT (#FC3B),#E0 selects the register, OUT (#FD3B),v writes it.
// Register #E0 (not #F3..#FF of megabuzz-cores, not #FC / #FD of ZX-UNO): v = %101N SSSS, SSSS = slot 1..13 of the
// configuration flash, N = 1: reconfigure into it now (else from the next power-on). Other values are ignored.
// Raw OUT cycles from zx_sniff (io_we, address w_a, data w_d); the card never answers these ports.
module boot_port #(
	parameter [7:0] REG = 8'hE0,
	parameter [3:0] SLOTS = 4'd13
) (
	input  wire       clk,
	input  wire       io_we,
	input  wire [15:0] w_a,
	input  wire [7:0] w_d,
	output reg        bt_start = 1'b0,   // one clock: save slot bt_slot (and reconfigure if bt_now)
	output reg  [3:0] bt_slot = 4'd1,
	output reg        bt_now = 1'b0
);

reg [7:0] sel = 8'd0;
always @(posedge clk) begin
	bt_start <= 1'b0;
	if (io_we) begin
		if (w_a == 16'hFC3B) sel <= w_d;
		if (w_a == 16'hFD3B && sel == REG && w_d[7:5] == 3'b101 && w_d[3:0] != 4'd0 && w_d[3:0] <= SLOTS) begin
			bt_start <= 1'b1;
			bt_slot <= w_d[3:0];
			bt_now <= w_d[4];
		end
	end
end

endmodule
