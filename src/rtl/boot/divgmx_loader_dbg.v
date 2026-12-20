// Debug build of the loader (make loader-dbg): the loader with its values on the HDMI (720x576p50, seven-segment
// hex digits), held DBG_HOLD before every reconfiguration so the screen can be photographed. Rows (8 digits each):
//   1 (yellow) boot record from the flash (4442 slot ~slot)
//   2 (cyan)   boot address of the previous load as the remote update block gives it (param 4, source 1)
//   3 (cyan)   the same for the load before it (source 2)
//   4 (white)  trigger of the previous load (2 digits: 00 power-up, 02 watchdog, 04 nSTATUS, 08 CRC, 10 nCONFIG /
//              JTAG), of the one before (2 digits), state (7 = going to reconfigure, 9 = stays), address mode, slot, 0
//   5 (green)  value written as the boot address (data_in, 22 bits)
// A bar under the digits: green while waiting to reconfigure, red when the loader stays.
module divgmx_loader_dbg (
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
	output wire        BUS_NIORQGE,
	output wire [7:0]  TMDS
);

localparam [27:0] HOLD = 28'd50000000;    // 4 s at 12.5 MHz

wire [159:0] dbg;
divgmx_loader #(.DBG_HOLD(HOLD), .DBG_AUTO(1)) u_ld (.CLK_50MHZ(CLK_50MHZ), .DATA0(DATA0), .ASDO(ASDO), .DCLK(DCLK),
	.NCSO(NCSO), .SD_NCS(SD_NCS), .BUF_DIR(BUF_DIR), .BUS_NINT(BUS_NINT), .BUS_NWAIT(BUS_NWAIT),
	.BUS_NBUSRQ(BUS_NBUSRQ), .BUS_NROMOE(BUS_NROMOE), .BUS_NIORQGE(BUS_NIORQGE), .dbg(dbg));

wire clk_pix, clk_tmds, locked;
pll u_pll (.clk50(CLK_50MHZ), .clk_pix(clk_pix), .clk_tmds(clk_tmds), .clk_sys(), .clk_sdr(), .clk_tmds2(),
	.locked(locked));

wire [9:0] h, v;
wire hs, vs, de;
video_timing u_vt (.clk(clk_pix), .long_frame(1'b0), .sync_ev(1'b0), .h(h), .v(v), .hs(hs), .vs(vs), .de(de),
	.frame_start());

// values into the pixel clock domain once a frame (static anyway)
reg [159:0] d = 160'd0;
always @(posedge clk_pix) if (h == 10'd0 && v == 10'd600) d <= dbg;

// grid: rows at y = 40 + 96 k (64 high), digits at x = 104 + 64 c (40 wide)
reg [2:0] row;
reg [6:0] cy;
always @* begin
	if (v >= 10'd40 && v < 10'd104)       begin row = 3'd0; cy = v - 10'd40; end
	else if (v >= 10'd136 && v < 10'd200) begin row = 3'd1; cy = v - 10'd136; end
	else if (v >= 10'd232 && v < 10'd296) begin row = 3'd2; cy = v - 10'd232; end
	else if (v >= 10'd328 && v < 10'd392) begin row = 3'd3; cy = v - 10'd328; end
	else if (v >= 10'd424 && v < 10'd488) begin row = 3'd4; cy = v - 10'd424; end
	else                                  begin row = 3'd7; cy = 7'd0; end
end
wire [9:0] xh = h - 10'd104;
wire [2:0] col = xh[8:6];
wire [5:0] cx = xh[5:0];
wire in_digit = (h >= 10'd104) && (h < 10'd104 + 10'd512) && (cx < 6'd40) && (row != 3'd7);

wire [31:0] word = row == 3'd0 ? d[159:128] : row == 3'd1 ? d[127:96] : row == 3'd2 ? d[95:64] :
	row == 3'd3 ? d[63:32] : d[31:0];
wire [3:0] nib = word[31 - {col, 2'b00} -: 4];

reg [6:0] seg;   // a b c d e f g
always @* case (nib)
	4'h0: seg = 7'b1111110; 4'h1: seg = 7'b0110000; 4'h2: seg = 7'b1101101; 4'h3: seg = 7'b1111001;
	4'h4: seg = 7'b0110011; 4'h5: seg = 7'b1011011; 4'h6: seg = 7'b1011111; 4'h7: seg = 7'b1110000;
	4'h8: seg = 7'b1111111; 4'h9: seg = 7'b1111011; 4'hA: seg = 7'b1110111; 4'hB: seg = 7'b0011111;
	4'hC: seg = 7'b1001110; 4'hD: seg = 7'b0111101; 4'hE: seg = 7'b1001111; default: seg = 7'b1000111;
endcase
localparam T = 6;
wire top = cy < T, bot = cy >= 64 - T, mid = cy >= 29 && cy < 35, up = cy < 32;
wire lft = cx < T, rgt = cx >= 40 - T;
wire on = in_digit && (
	(seg[6] && top) || (seg[5] && rgt && up) || (seg[4] && rgt && !up) || (seg[3] && bot) ||
	(seg[2] && lft && !up) || (seg[1] && lft && up) || (seg[0] && mid));

wire [3:0] st = d[47:44];
wire bar = v >= 10'd520 && v < 10'd536 && h >= 10'd104 && h < 10'd616;
wire bar_on = bar && (st == 4'd9 || st == 4'd7);
reg [7:0] r, g, b;
always @(posedge clk_pix) begin
	if (on) begin
		r <= (row == 3'd0 || row == 3'd3) ? 8'hFF : 8'h40;
		g <= 8'hFF;
		b <= (row == 3'd1 || row == 3'd2 || row == 3'd3) ? 8'hFF : 8'h40;
	end else if (bar_on) begin
		r <= st == 4'd9 ? 8'hFF : 8'h00; g <= st == 4'd9 ? 8'h00 : 8'hC0; b <= 8'h00;
	end else begin
		r <= 8'h10; g <= 8'h10; b <= 8'h30;
	end
end
reg hs1 = 1'b1, vs1 = 1'b1, de1 = 1'b0;
always @(posedge clk_pix) begin hs1 <= hs; vs1 <= vs; de1 <= de; end

dvi_out u_dvi (.clk_pix(clk_pix), .clk_tmds(clk_tmds), .r(r), .g(g), .b(b), .hs(hs1), .vs(vs1), .de(de1), .tmds(TMDS));

endmodule
