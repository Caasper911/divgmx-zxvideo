// The card without board specifics (PLL, TMDS pins): bus listener, host time base, video RAM, renderer,
// line buffer, 720x576 output with genlock. Locked to a host: the ZX picture (host lines 32..319, each twice,
// one host line behind); no host: the Ф0 test picture at 50 Hz.
module zx_core #(
	parameter FETCH_LEAD = 3,
	parameter SDRAM_INIT = 8192    // power-up wait of the SDRAM in 54 MHz clocks (shorter in simulation)
) (
	input  wire        clk_sys,      // 108 MHz
	input  wire        clk_pix,      // 27 MHz, same PLL
	input  wire        clk_sdr,      // 54 MHz, same PLL (DRAM_CLK made outside from it)
	input  wire        bus_clk,
	input  wire        bus_nint,
	input  wire [15:0] bus_a,
	input  wire [7:0]  bus_d,
	input  wire        bus_nmreq,
	input  wire        bus_niorq,
	input  wire        bus_nwr,
	input  wire        bus_nm1,
	input  wire        bus_nreset,
	// settings (OSD later; the top ties them for now)
	input  wire        opt_pal,      // palette on (off: the standard colours)
	input  wire        opt_timex,    // Timex port #FF on
	output reg  [7:0]  r = 8'd0,
	output reg  [7:0]  g = 8'd0,
	output reg  [7:0]  b = 8'd0,
	output wire        hs,
	output wire        vs,
	output wire        de,
	// SDRAM
	inout  wire [7:0]  dram_dq,
	output wire [12:0] dram_a,
	output wire [1:0]  dram_ba,
	output wire        dram_dqm,
	output wire        dram_nras,
	output wire        dram_ncas,
	output wire        dram_nwe,
	output wire [9:0]  dbg_h,
	output wire [9:0]  dbg_v,
	output wire        dbg_locked
);

// ---------------------------------------------------------------- clk_sys: host side
wire t_tick, locked, frame_tick;
wire [8:0] hpos, line;
zx_host u_host (.clk(clk_sys), .bus_clk(bus_clk), .bus_nint(bus_nint),
	.t_tick(t_tick), .hpos(hpos), .line(line), .locked(locked), .frame_tick(frame_tick));

wire vram_we;
wire [14:0] vram_waddr, vram_raddr;
wire [7:0] vram_wd, vram_rd;
wire [2:0] border;
wire border_bri;
wire [7:0] p7ffd, pff, peff7;
wire sh_we;
wire [16:0] sh_addr;
wire dos, host_reset, pal_we;
wire [11:0] pal_d;
zx_sniff u_sniff (.clk(clk_sys), .bus_a(bus_a), .bus_d(bus_d), .bus_nmreq(bus_nmreq), .bus_niorq(bus_niorq),
	.bus_nwr(bus_nwr), .bus_nm1(bus_nm1), .bus_nreset(bus_nreset), .timex_en(opt_timex),
	.vram_we(vram_we), .vram_addr(vram_waddr), .vram_d(vram_wd), .border(border), .border_bri(border_bri), .p7ffd(p7ffd), .pff(pff),
	.peff7(peff7), .dos(dos), .host_reset(host_reset), .pal_we(pal_we), .pal_d(pal_d),
	.sh_we(sh_we), .sh_addr(sh_addr));

// SDRAM: shadow of the whole host RAM (16 colours read pages 4 / 6 from it)
wire sd_rd, sd_done, sd_ready, sd_req, sd_we, sd_ack;
wire [16:0] sd_raddr, sd_addr;
wire [7:0] sd_rdata, sd_wdata, sd_q;
wire [15:0] sd_late;
wire sd_overflow;
sdram_port u_sdp (.clk(clk_sys), .ready(sd_ready), .wr(sh_we), .wr_addr(sh_addr), .wr_data(vram_wd),
	.rd(sd_rd), .rd_addr(sd_raddr), .rd_done(sd_done), .rd_data(sd_rdata), .overflow(sd_overflow),
	.req(sd_req), .we(sd_we), .addr(sd_addr), .wdata(sd_wdata), .ack(sd_ack), .rdata(sd_q));
sdram_ctrl #(.INIT_WAIT(SDRAM_INIT)) u_sdc (.clk(clk_sdr), .req(sd_req), .we(sd_we), .addr(sd_addr), .wdata(sd_wdata), .ack(sd_ack),
	.rdata(sd_q), .ready(sd_ready), .dram_dq(dram_dq), .dram_a(dram_a), .dram_ba(dram_ba), .dram_dqm(dram_dqm),
	.dram_nras(dram_nras), .dram_ncas(dram_ncas), .dram_nwe(dram_nwe));

zx_vram u_vram (.clk(clk_sys), .we(vram_we), .waddr(vram_waddr), .wdata(vram_wd), .raddr(vram_raddr), .rdata(vram_rd));

wire lb_we;
wire [10:0] lb_waddr;
wire [3:0] lb_wd, idx_out;
wire [11:0] lb_rgb;
zx_render #(.FETCH_LEAD(FETCH_LEAD)) u_render (.clk(clk_sys), .t_tick(t_tick), .hpos(hpos), .line(line),
	.frame_tick(frame_tick), .border(border), .border_bri(opt_pal && border_bri), .scr(p7ffd[3]), .pff(opt_timex ? pff : 8'd0), .m16(peff7[0]),
	.sd_rd(sd_rd), .sd_addr(sd_raddr), .sd_done(sd_done), .sd_data(sd_rdata), .sd_late(sd_late),
	.vram_raddr(vram_raddr), .vram_rdata(vram_rd), .lb_we(lb_we), .lb_addr(lb_waddr), .lb_data(lb_wd), .idx_out(idx_out));

// palette: looked up as the renderer writes the line buffer (a change shows from that host T state on)
zx_palette u_pal (.clk(clk_sys), .rst(host_reset), .we(pal_we), .widx(idx_out), .wd(pal_d), .en(opt_pal),
	.ridx(lb_wd), .rgb(lb_rgb));

// genlock event: host line 33, T 0 (line 32 is complete in the line buffer)
reg sync_tg = 1'b0;
always @(posedge clk_sys) if (t_tick && locked && line == 9'd33 && hpos == 9'd0) sync_tg <= ~sync_tg;

// ---------------------------------------------------------------- clk_pix: output side
reg [2:0] sync_s = 3'd0;
reg [1:0] lock_s = 2'd0;
always @(posedge clk_pix) begin
	sync_s <= {sync_s[1:0], sync_tg};
	lock_s <= {lock_s[0], locked};
end
wire host = lock_s[1];
wire sync_ev = host && (sync_s[2] != sync_s[1]);

wire [9:0] h, v;
wire frame_start;
// the event reaches clk_pix ~3 clocks after the host position: target h = 3
video_timing #(.TARGET_H(3), .TARGET_V(0)) u_timing (.clk(clk_pix), .long_frame(host), .sync_ev(sync_ev),
	.h(h), .v(v), .hs(hs), .vs(vs), .de(de), .frame_start(frame_start));
assign dbg_h = h;
assign dbg_v = v;
assign dbg_locked = host;

// output line v shows host line 32 + v / 2: line buffer parity = v[1]
wire [11:0] lb_q;
line_buf u_lb (.wclk(clk_sys), .we(lb_we), .waddr(lb_waddr), .wdata(lb_rgb),
	.rclk(clk_pix), .raddr({v[1], h}), .rdata(lb_q));

wire [7:0] tr, tg, tb;
test_pattern u_pattern (.clk(clk_pix), .h(h), .v(v),
	.row0(20'd0), .row1(20'd0), .row2(20'd0), .row3(20'd0), .row4(20'd0), .row5(20'd0), .row6(20'd0),
	.int_blink(1'b0), .clk_alive(1'b0), .int_alive(1'b0), .long_frame(1'b0), .r(tr), .g(tg), .b(tb));

// palette levels 0..15 -> 8 bits (x 17)
always @* begin
	if (host) begin
		r = {lb_q[11:8], lb_q[11:8]};
		g = {lb_q[7:4], lb_q[7:4]};
		b = {lb_q[3:0], lb_q[3:0]};
	end else begin
		r = tr; g = tg; b = tb;
	end
end

endmodule
