// Pentagon 256x192 renderer, clk_sys, one step per host T state (t_tick), like the ULA:
// the bytes of an 8-pixel group are fetched FETCH_LEAD T states before the group is shown, the border colour is
// the port value at that T state. Each T state gives 2 host pixels = 4 output pixels (doubled) into the line buffer.
// Window (host coordinates, T 0 = frame start): lines VIS_V0..VIS_V0+287, T states VIS_H0..VIS_H0+179;
// paper from line PAPER_V, T state PAPER_H (Pentagon: T 17988 = 80 x 224 + 68).
// Line buffer entry: {bright, G, R, B}, address {line[0], x}.
module zx_render #(
	parameter PAPER_V = 80,
	parameter PAPER_H = 68,
	parameter VIS_V0 = 32,
	parameter VIS_H0 = 42,
	parameter FETCH_LEAD = 3      // 1..4
) (
	input  wire        clk,
	input  wire        t_tick,
	input  wire [8:0]  hpos,
	input  wire [8:0]  line,
	input  wire        frame_tick,
	input  wire [2:0]  border,
	input  wire        scr,          // #7FFD D3: screen in page 7
	output reg  [14:0] vram_raddr = 15'd0,
	input  wire [7:0]  vram_rdata,
	output reg         lb_we = 1'b0,
	output reg  [10:0] lb_addr = 11'd0,
	output reg  [3:0]  lb_data = 4'd0
);

localparam VIS_H1 = VIS_H0 + 180, VIS_V1 = VIS_V0 + 288;

reg [4:0] fcnt = 5'd0;
always @(posedge clk) if (frame_tick) fcnt <= fcnt + 5'd1;
wire flash = fcnt[4];

// ---------------------------------------------------------------- fetch
wire [8:0] py = line - PAPER_V;
wire in_py = (line >= PAPER_V) && (line < PAPER_V + 192);
wire [8:0] fh = hpos + FETCH_LEAD - PAPER_H;
wire in_f = (hpos + FETCH_LEAD >= PAPER_H) && (hpos + FETCH_LEAD < PAPER_H + 128) && (fh[1:0] == 2'd0);
wire [4:0] fcol = fh[6:2];

reg [2:0] fst = 3'd0;
reg [7:0] nxt_pix = 8'd0, nxt_attr = 8'd0;
reg [4:0] col_r = 5'd0;
reg [7:0] py_r = 8'd0;
always @(posedge clk) begin
	case (fst)
		3'd0: if (t_tick && in_py && in_f) begin
			vram_raddr <= {scr, 1'b0, py[7:6], py[2:0], py[5:3], fcol};
			col_r <= fcol; py_r <= py[7:0];
			fst <= 3'd1;
		end
		3'd1: begin vram_raddr <= {scr, 4'b0110, py_r[7:3], col_r}; fst <= 3'd2; end
		3'd2: fst <= 3'd3;
		3'd3: begin nxt_pix <= vram_rdata; fst <= 3'd4; end
		default: begin nxt_attr <= vram_rdata; fst <= 3'd0; end
	endcase
end

// ---------------------------------------------------------------- pixels
wire vis = (line >= VIS_V0) && (line < VIS_V1) && (hpos >= VIS_H0) && (hpos < VIS_H1);
wire [8:0] ph = hpos - PAPER_H;
wire paper = in_py && (hpos >= PAPER_H) && (hpos < PAPER_H + 128);
wire grp = (ph[1:0] == 2'd0);
reg [7:0] cur_pix = 8'd0, cur_attr = 8'd0;
wire [7:0] bp = grp ? nxt_pix : cur_pix;
wire [7:0] ba = grp ? nxt_attr : cur_attr;
wire [2:0] b = {ph[1:0], 1'b0};
wire px0 = bp[3'd7 - b] ^ (ba[7] & flash);
wire px1 = bp[3'd6 - b] ^ (ba[7] & flash);
wire [3:0] ink = {ba[6], ba[2:0]};
wire [3:0] pap = {ba[6], ba[5:3]};

wire [8:0] hx = hpos - VIS_H0;
wire [9:0] x0 = {hx[7:0], 2'b00};

reg [2:0] wcnt = 3'd0;
reg [3:0] c0 = 4'd0, c1 = 4'd0;
reg [9:0] xb = 10'd0;
reg lp = 1'b0;

always @(posedge clk) begin
	lb_we <= 1'b0;
	if (t_tick) begin
		if (paper && grp) begin cur_pix <= nxt_pix; cur_attr <= nxt_attr; end
		if (vis) begin
			if (paper) begin
				c0 <= px0 ? ink : pap;
				c1 <= px1 ? ink : pap;
			end else begin
				c0 <= {1'b0, border};
				c1 <= {1'b0, border};
			end
			xb <= x0;
			lp <= line[0];
			wcnt <= 3'd4;
		end
	end else if (wcnt != 3'd0) begin
		wcnt <= wcnt - 3'd1;
		lb_we <= 1'b1;
		lb_addr <= {lp, xb + (3'd4 - wcnt)};
		lb_data <= (wcnt > 3'd2) ? c0 : c1;
	end
end

endmodule
