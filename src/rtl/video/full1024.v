// 1024x768 output, clk_sys side: fetches one line of 512 points from the SDRAM shadow into one half of the 1024x768
// line buffer, on a request from the output (toggle req_tg; req_y, req_x384, req_s held until the next request).
// Modes (taken at the request): 16 colours (m16), the standard screen (std: only for Layer 2 over it), 512x192 mono /
// colour / multicolour (m512, mono, mc). A cell = 16 points (8 in 16C / standard) = up to 4 bytes read (b0..b3), then
// the buffer writes:
//   16C: b0 = C page 4 / 6 #0000, b1 = A page 5 / 7 #0000, b2 = D page 4 / 6 #2000, b3 = B page 5 / 7 #2000 (pixel
//        address), shown in this order, a byte = two points (left D6 D2 D1 D0, right D7 D5 D4 D3 = I G R B), 256
//        points at {half, 0, x} (the other quarter of the half: Layer 2)
//   standard: b0 = points #0000, b1 = attribute #1800 (8x8), 256 points at {half, 0, x}; scr1: points #2000,
//        attribute #3800 (Timex screen 1, the paper of 384x304); hic: attribute of every point byte at #2000 + its
//        address (Timex hicolour, multicolour 8x1, the paper of 384x304 with multicolour)
//   hires (Timex 512x192): as 512 mono, ink = 8 + hcol, paper = 8 + ~hcol
//   512: b0 = points #0000 (left 8), b1 = their attribute, b2 = points #2000 (right 8), b3 = their attribute;
//        attribute: colour #1800 / #3800 + attribute address (8x8), multicolour page 4 / 6 #0000 / #2000 + pixel
//        address (8x1); mono: no attributes, white (7) on black (0). FLASH swaps INK / PAPER (fl).
// Screen: 512x384 (req_x384): req_s (0: pages 5 / 4, 1: 7 / 6); else #7FFD D3 (scr). Colours: the Pentagon
// palette (third port, combinational). Buffer entry 12 bits {R, G, B}, address {half, point}.
module full1024 (
	input  wire        clk,
	input  wire        req_tg,       // clk_pix toggle
	input  wire [7:0]  req_y,        // stable long before the toggle reaches clk_sys
	input  wire        req_half,
	input  wire        req_x384,
	input  wire        req_s,
	input  wire        scr,
	input  wire        m16,
	input  wire        std,
	input  wire        scr1,
	input  wire        hic,
	input  wire        hires,
	input  wire [2:0]  hcol,
	input  wire        mono,
	input  wire        mc,
	input  wire        fl,           // FLASH phase (inverted points of FLASH cells)
	output reg         sd_rd = 1'b0,
	output reg  [16:0] sd_addr = 17'd0,
	input  wire        sd_done,
	input  wire [7:0]  sd_data,
	output wire        busy,
	output wire        go,           // a request came (pulse; req_y, req_half valid)
	output reg  [15:0] late = 16'd0, // requests that came while a line was still being fetched
	output wire [3:0]  pidx,         // palette read index
	input  wire [11:0] prgb,
	output reg         fb_we = 1'b0,
	output reg  [9:0]  fb_addr = 10'd0,
	output reg  [11:0] fb_data = 12'd0
);

reg [2:0] tg_s = 3'd0;
always @(posedge clk) tg_s <= {tg_s[1:0], req_tg};
assign go = tg_s[2] != tg_s[1];

localparam S_IDLE = 2'd0, S_START = 2'd1, S_WAIT = 2'd2, S_PUT = 2'd3;
reg [1:0] st = S_IDLE;
reg [7:0] y = 8'd0;
reg half = 1'b0, s = 1'b0, f16 = 1'b0, fstd = 1'b0, fmono = 1'b0, fmc = 1'b0, fs1 = 1'b0, fhic = 1'b0, fhr = 1'b0;
reg [2:0] fhc = 3'd0;
wire w256 = f16 || fstd;      // 256 points a line: every second point j written, once
reg [4:0] col = 5'd0;
reg [1:0] rk = 2'd0;          // byte being read
reg [3:0] j = 4'd0;           // point being written
reg [7:0] b0 = 8'd0, b1 = 8'd0, b2 = 8'd0, b3 = 8'd0;
assign busy = (st != S_IDLE);

wire [12:0] pix = {y[7:6], y[2:0], y[5:3], col};
wire [9:0] att = {y[7:3], col};
// address of byte k of the current cell
function [16:0] baddr(input [1:0] k);
	if (f16)
		baddr = {1'b1, s, k[0], k[1], pix};
	else if (fstd)
		baddr = (k == 2'd0) ? {1'b1, s, 1'b1, fs1, pix} :
		        fhic ? {1'b1, s, 1'b1, 1'b1, pix} : {1'b1, s, 1'b1, fs1, 3'b110, att};
	else case (k)
		2'd0: baddr = {1'b1, s, 1'b1, 1'b0, pix};
		2'd2: baddr = {1'b1, s, 1'b1, 1'b1, pix};
		2'd1: baddr = fmc ? {1'b1, s, 1'b0, 1'b0, pix} : {1'b1, s, 1'b1, 4'b0110, att};
		default: baddr = fmc ? {1'b1, s, 1'b0, 1'b1, pix} : {1'b1, s, 1'b1, 4'b1110, att};
	endcase
endfunction
wire [1:0] rk_next = fstd ? ((rk == 2'd0) ? 2'd1 : 2'd0) :       // standard: b0, b1
                     (fmono && !f16) ? rk + 2'd2 : rk + 2'd1;   // mono: b0, b2 only

// colour index of point j
wire [7:0] cb = (j[3:2] == 2'd0) ? b0 : (j[3:2] == 2'd1) ? b1 : (j[3:2] == 2'd2) ? b2 : b3;
wire [3:0] i16 = j[1] ? {cb[7], cb[5:3]} : {cb[6], cb[2:0]};
wire [7:0] pb = (j[3] && !fstd) ? b2 : b0;
wire [7:0] ab = (j[3] && !fstd) ? b3 : b1;
wire [2:0] pbit = fstd ? j[3:1] : j[2:0];
wire pt = pb[3'd7 - pbit] ^ (ab[7] & fl & !fmono);
wire [3:0] i512 = fhr ? (pt ? {1'b1, fhc} : {1'b1, ~fhc}) : fmono ? (pt ? 4'd7 : 4'd0) :
	pt ? {ab[6], ab[2:0]} : {ab[6], ab[5:3]};
// one register stage: the index of point j, then the palette and the buffer write a clock later
reg [3:0] pi_q = 4'd0;
reg we1 = 1'b0;
reg [9:0] a1 = 10'd0;
assign pidx = pi_q;

always @(posedge clk) begin
	sd_rd <= 1'b0;
	we1 <= 1'b0;
	fb_we <= we1; fb_addr <= a1; fb_data <= prgb;
	if (go && st != S_IDLE) late <= late + 16'd1;
	case (st)
		S_IDLE: if (go) begin
			y <= req_y; half <= req_half; s <= req_x384 ? req_s : scr;
			f16 <= m16; fstd <= std && !m16; fmono <= (mono || hires) && !std; fmc <= mc && !std && !hires;
			fs1 <= scr1; fhic <= hic; fhr <= hires && !std; fhc <= hcol;
			col <= 5'd0;
			st <= S_START;
		end
		S_START: begin                                   // first byte of cell col
			rk <= 2'd0; sd_addr <= baddr(2'd0); sd_rd <= 1'b1;
			st <= S_WAIT;
		end
		S_WAIT: if (sd_done) begin
			case (rk)
				2'd0: b0 <= sd_data;
				2'd1: b1 <= sd_data;
				2'd2: b2 <= sd_data;
				default: b3 <= sd_data;
			endcase
			if (rk_next == 2'd0) begin                   // the cell's bytes are in: write its 16 points
				j <= 4'd0; st <= S_PUT;
			end else begin
				rk <= rk_next; sd_addr <= baddr(rk_next); sd_rd <= 1'b1;
			end
		end
		default: begin                                   // S_PUT: point j
			we1 <= 1'b1; a1 <= w256 ? {half, 1'b0, col, j[3:1]} : {half, col, j}; pi_q <= f16 ? i16 : i512;
			j <= j + (w256 ? 4'd2 : 4'd1);
			if (j[3:1] == 3'd7 && (w256 || j[0])) begin
				col <= col + 5'd1;
				st <= (col == 5'd31) ? S_IDLE : S_START;
			end
		end
	endcase
end

endmodule
