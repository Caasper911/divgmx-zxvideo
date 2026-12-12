// DVI output: three TMDS encoders (pixel clock) + 10:1 serialisation as 5 DDR steps at clk_tmds = 5 x clk_pix.
// TMDS[7:0] pins (pseudo-differential, board DivGMX rev.A): {D2+, D2-, D1+, D1-, D0+, D0-, CLK+, CLK-}.
module dvi_out (
	input  wire       clk_pix,
	input  wire       clk_tmds,
	input  wire [7:0] r,
	input  wire [7:0] g,
	input  wire [7:0] b,
	input  wire       hs,     // sync levels as sent (576p: active low)
	input  wire       vs,
	input  wire       de,
	output wire [7:0] tmds
);

wire [9:0] q_r, q_g, q_b;
tmds_encoder u_enc_b (.clk(clk_pix), .d(b), .c({vs, hs}), .de(de), .q(q_b));
tmds_encoder u_enc_g (.clk(clk_pix), .d(g), .c(2'b00),    .de(de), .q(q_g));
tmds_encoder u_enc_r (.clk(clk_pix), .d(r), .c(2'b00),    .de(de), .q(q_r));

// clk_tmds domain: a free-running modulo-5 counter loads the words (related clocks of one PLL, timed by STA)
reg [2:0] phase = 3'd0;
reg [9:0] s_r = 10'd0, s_g = 10'd0, s_b = 10'd0, s_c = 10'd0;

always @(posedge clk_tmds) begin
	if (phase == 3'd4) begin
		phase <= 3'd0;
		s_r <= q_r;
		s_g <= q_g;
		s_b <= q_b;
		s_c <= 10'b0000011111;
	end else begin
		phase <= phase + 3'd1;
		s_r <= {2'b00, s_r[9:2]};
		s_g <= {2'b00, s_g[9:2]};
		s_b <= {2'b00, s_b[9:2]};
		s_c <= {2'b00, s_c[9:2]};
	end
end

// bit 0 goes out on the high half (first), bit 1 on the low half
wire [7:0] dh = {s_r[0], ~s_r[0], s_g[0], ~s_g[0], s_b[0], ~s_b[0], s_c[0], ~s_c[0]};
wire [7:0] dl = {s_r[1], ~s_r[1], s_g[1], ~s_g[1], s_b[1], ~s_b[1], s_c[1], ~s_c[1]};

`ifdef SIM
reg [7:0] dout;
always @(clk_tmds or dh or dl) dout = clk_tmds ? dh : dl;
assign tmds = dout;
`else
altddio_out #(
	.extend_oe_disable      ("OFF"),
	.intended_device_family ("Cyclone IV E"),
	.invert_output          ("OFF"),
	.lpm_hint               ("UNUSED"),
	.lpm_type               ("altddio_out"),
	.oe_reg                 ("UNREGISTERED"),
	.power_up_high          ("OFF"),
	.width                  (8)
) u_ddio (
	.datain_h   (dh),
	.datain_l   (dl),
	.outclock   (clk_tmds),
	.dataout    (tmds),
	.aclr       (1'b0),
	.aset       (1'b0),
	.oe         (1'b1),
	.oe_out     (),
	.outclocken (1'b1),
	.sclr       (1'b0),
	.sset       (1'b0)
);
`endif

endmodule
