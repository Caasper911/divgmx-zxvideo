// 16 colours on 1024x768 (clk_sys side): fetches one 16C line (256 points) from the SDRAM shadow into one half of
// the 1024x768 line buffer, on a request from the output (toggle req_tg, line req_y, held until the next request).
// A cell (8 points) is the bytes C = page 4 / 6 #0000, A = page 5 / 7 #0000, D = page 4 / 6 #2000, B = page 5 / 7
// #2000 at the pixel address, shown in this order; a byte = two points: left D6 D2 D1 D0, right D7 D5 D4 D3
// (I G R B), looked up in the Pentagon palette (third port, combinational). #7FFD D3 (scr): pages 7 / 6.
// Buffer entry: 12 bits {R, G, B}, address {line[0], point}.
module full16 (
	input  wire        clk,
	input  wire        req_tg,       // clk_pix toggle
	input  wire [7:0]  req_y,        // stable long before the toggle reaches clk_sys
	input  wire        scr,
	output reg         sd_rd = 1'b0,
	output reg  [16:0] sd_addr = 17'd0,
	input  wire        sd_done,
	input  wire [7:0]  sd_data,
	output wire        busy,
	output wire [3:0]  pidx,         // palette read index
	input  wire [11:0] prgb,
	output reg         fb_we = 1'b0,
	output reg  [8:0]  fb_addr = 9'd0,
	output reg  [11:0] fb_data = 12'd0
);

reg [2:0] tg_s = 3'd0;
always @(posedge clk) tg_s <= {tg_s[1:0], req_tg};
wire go = tg_s[2] != tg_s[1];

localparam S_IDLE = 2'd0, S_WAIT = 2'd1, S_LEFT = 2'd2, S_RIGHT = 2'd3;
reg [1:0] st = S_IDLE;
reg [7:0] y = 8'd0;
reg [4:0] col = 5'd0;
reg [1:0] k = 2'd0;          // byte of the cell: 0 C, 1 A, 2 D, 3 B
reg [7:0] byt = 8'd0;
reg scr_q = 1'b0;
assign busy = (st != S_IDLE);

// byte k of cell col: page {1, scr, k[0]} (k odd = page 5 / 7), offset {k[1], pixel address}
function [16:0] baddr(input [1:0] kk, input s, input [4:0] c);
	baddr = {1'b1, s, kk[0], kk[1], y[7:6], y[2:0], y[5:3], c};
endfunction

assign pidx = (st == S_LEFT) ? {byt[6], byt[2:0]} : {byt[7], byt[5:3]};

always @(posedge clk) begin
	sd_rd <= 1'b0;
	fb_we <= 1'b0;
	case (st)
		S_IDLE: if (go) begin
			y <= req_y; col <= 5'd0; k <= 2'd0; scr_q <= scr;
			sd_addr <= {1'b1, scr, 1'b0, 1'b0, req_y[7:6], req_y[2:0], req_y[5:3], 5'd0};
			sd_rd <= 1'b1;
			st <= S_WAIT;
		end
		S_WAIT: if (sd_done) begin byt <= sd_data; st <= S_LEFT; end
		S_LEFT: begin
			fb_we <= 1'b1; fb_addr <= {y[0], col, k, 1'b0}; fb_data <= prgb;
			st <= S_RIGHT;
		end
		default: begin
			fb_we <= 1'b1; fb_addr <= {y[0], col, k, 1'b1}; fb_data <= prgb;
			if (k == 2'd3 && col == 5'd31)
				st <= S_IDLE;
			else begin
				sd_addr <= (k == 2'd3) ? baddr(2'd0, scr_q, col + 5'd1) : baddr(k + 2'd1, scr_q, col);
				sd_rd <= 1'b1;
				st <= S_WAIT;
			end
			k <= k + 2'd1;
			if (k == 2'd3) col <= col + 5'd1;
		end
	endcase
end

endmodule
