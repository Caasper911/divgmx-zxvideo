// The card without board specifics (PLL, TMDS pins): bus listener, host time base, video RAM, renderer,
// line buffer, 720x576 output with genlock. Locked to a host: the ZX picture (host lines 32..319, each twice,
// one host line behind); no host: the Ф0 test picture at 50 Hz.
module zx_core #(
	parameter FETCH_LEAD = 3,
	parameter SDRAM_INIT = 8192,   // power-up wait of the SDRAM in 54 MHz clocks (shorter in simulation)
	parameter MS = 108000          // clk_sys clocks a millisecond for the OSD timers (shorter in simulation)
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
	input  wire        bus_nrd,
	input  wire        bus_nm1,
	input  wire        bus_nreset,
	// the only bus output: ULA+ data port #FF3B read (the top drives BUS_D, BUF_DIR(1), BUS_NIORQGE while ul_oe)
	output wire        ul_oe,
	output reg  [7:0]  ul_dout = 8'hFF,
	// configuration flash (settings)
	output wire        spi_clk,
	output wire        spi_ncs,
	output wire        spi_mosi,
	input  wire        spi_miso,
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
wire up_we, ulap_on;
wire [5:0] up_idx;
wire [7:0] up_d, up_reg, up_mode, up_last, up_q3;
wire kb_we;
wire [7:0] kb_rows;
wire [4:0] kb_d;
zx_sniff u_sniff (.clk(clk_sys), .bus_a(bus_a), .bus_d(bus_d), .bus_nmreq(bus_nmreq), .bus_niorq(bus_niorq),
	.bus_nwr(bus_nwr), .bus_nrd(bus_nrd), .bus_nm1(bus_nm1), .bus_nreset(bus_nreset),
	.kb_we(kb_we), .kb_rows(kb_rows), .kb_d(kb_d),
	.up_we(up_we), .up_idx(up_idx), .up_d(up_d), .ulap_on(ulap_on), .up_reg(up_reg), .up_mode(up_mode),
	.up_last(up_last),
	.vram_we(vram_we), .vram_addr(vram_waddr), .vram_d(vram_wd), .border(border), .border_bri(border_bri), .p7ffd(p7ffd), .pff(pff),
	.peff7(peff7), .dos(dos), .host_reset(host_reset), .pal_we(pal_we), .pal_d(pal_d),
	.sh_we(sh_we), .sh_addr(sh_addr));

// OSD menu and the settings
wire osd_on, ld_done, ld_ok, sv_start, sv_busy, sv_done, sv_ok;
wire [3:0] sel;
wire [23:0] set, ld_set;
wire [1:0] sv_st;
osd_menu #(.MS(MS)) u_menu (.clk(clk_sys), .kb_we(kb_we), .kb_rows(kb_rows), .kb_d(kb_d),
	.ld_done(ld_done), .ld_ok(ld_ok), .ld_set(ld_set), .sv_start(sv_start), .sv_busy(sv_busy), .sv_done(sv_done),
	.sv_ok(sv_ok), .osd_on(osd_on), .sel(sel), .set(set), .sv_st(sv_st), .keys());
osd_flash #(.MS(MS)) u_flash (.clk(clk_sys), .ld_done(ld_done), .ld_ok(ld_ok), .ld_set(ld_set),
	.sv_start(sv_start), .sv_set(set), .sv_busy(sv_busy), .sv_done(sv_done), .sv_ok(sv_ok),
	.spi_clk(spi_clk), .spi_ncs(spi_ncs), .spi_mosi(spi_mosi), .spi_miso(spi_miso));
wire opt_pal = (set[1:0] == 2'd0);
wire opt_timex = (set[1:0] == 2'd1);
wire opt_m16 = set[2];
wire opt_nofl = !set[15];
wire ulap = ulap_on && !set[16];         // ULA+ palette in use
wire opt_512 = (set[18:17] != 2'd2);     // 512x192 allowed (0 colour, 1 mono, 2 off)
wire m512 = opt_512 && peff7[1] && !(opt_m16 && peff7[0]);
wire mc8 = peff7[5];                     // multicolour 8x1 (16C and 512 come first in the renderer)
wire m384 = peff7[6];                    // 384x304 (16C and 512 come first)
wire opt_fc = set[19];                   // FlashColor
wire nofl_on;
wire signed [4:0] vsh = set[12:8];
// the mode shown in the OSD status row
wire [2:0] mode = (opt_m16 && peff7[0]) ? 3'd4 : m512 ? 3'd7 : nofl_on ? 3'd5 : ulap ? 3'd6 : !opt_timex ? 3'd0 : pff[2] ? 3'd3 : pff[1] ? 3'd2 :
	pff[0] ? 3'd1 : 3'd0;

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
wire [12:0] lb_wd;
wire [3:0] idx_out;
wire [11:0] pc1, pc2, uc1, uc2;
wire [11:0] lb_c1 = ulap ? uc1 : pc1, lb_c2 = ulap ? uc2 : pc2;
// the two colours of a point summed per channel (equal without noflic): levels 0..30; a FlashColor point
// (lb_wd[12]): (INK + 3 PAPER) / 2, the same scale
function [4:0] csum(input [3:0] a, input [3:0] b, input m);
	reg [5:0] t;
	begin
		t = {2'b00, a} + {1'b0, b, 1'b0} + {2'b00, b} + 6'd1;
		csum = m ? t[5:1] : {1'b0, a} + {1'b0, b};
	end
endfunction
// one pipeline stage after the palette reads (108 MHz): the line buffer write follows one clock later
reg lb_we1 = 1'b0, mix1 = 1'b0;
reg [10:0] lb_waddr1 = 11'd0;
reg [11:0] c1q = 12'd0, c2q = 12'd0;
always @(posedge clk_sys) begin
	lb_we1 <= lb_we; lb_waddr1 <= lb_waddr; c1q <= lb_c1; c2q <= lb_c2; mix1 <= lb_wd[12];
end
wire [14:0] lb_rgb = {csum(c1q[11:8], c2q[11:8], mix1), csum(c1q[7:4], c2q[7:4], mix1),
	csum(c1q[3:0], c2q[3:0], mix1)};
zx_render #(.FETCH_LEAD(FETCH_LEAD)) u_render (.clk(clk_sys), .t_tick(t_tick), .hpos(hpos), .line(line),
	.frame_tick(frame_tick), .border(border), .border_bri(opt_pal && border_bri), .scr(p7ffd[3]), .pff(opt_timex ? pff : 8'd0), .m16(opt_m16 && peff7[0]), .m512(m512), .m512_mono(set[17]), .mc8(mc8), .m384(m384), .fc_en(opt_fc), .ulap(ulap), .nofl_en(opt_nofl), .nofl_on(nofl_on),
	.sd_rd(sd_rd), .sd_addr(sd_raddr), .sd_done(sd_done), .sd_data(sd_rdata), .sd_late(sd_late),
	.vram_raddr(vram_raddr), .vram_rdata(vram_rd), .lb_we(lb_we), .lb_addr(lb_waddr), .lb_data(lb_wd), .idx_out(idx_out));

// palette: looked up as the renderer writes the line buffer (a change shows from that host T state on)
zx_palette u_pal (.clk(clk_sys), .rst(host_reset), .we(pal_we), .widx(idx_out), .wd(pal_d), .en(opt_pal),
	.ridx(lb_wd[9:6]), .rgb(pc1), .ridx2(lb_wd[3:0]), .rgb2(pc2));
zx_ulapal u_ulapal (.clk(clk_sys), .we(up_we), .widx(up_idx), .wd(up_d),
	.ridx(lb_wd[11:6]), .rgb(uc1), .ridx2(lb_wd[5:0]), .rgb2(uc2), .ridx3(up_reg[5:0]), .q3(up_q3));

// ULA+ read back (#FF3B): the selected palette entry / the mode byte / the last data byte; answered only with
// ULA+ on in the OSD. ul_oe straight from the bus pins (as divgmx_basic): IN cycle (/IORQ, /RD low, /M1 high),
// full address; the byte is set up long before (the register is selected by an earlier OUT)
always @(posedge clk_sys)
	ul_dout <= (up_reg[7:6] == 2'b00) ? up_q3 : (up_reg == 8'h40) ? up_mode : up_last;
assign ul_oe = !set[16] && !bus_niorq && !bus_nrd && bus_nm1 && bus_a == 16'hFF3B;

// genlock event: host line 33 + shift Y, T 0 (line 32 + shift Y is complete in the line buffer)
wire [8:0] ev_line = 9'd33 + {{4{vsh[4]}}, vsh};
reg sync_tg = 1'b0;
always @(posedge clk_sys) if (t_tick && locked && line == ev_line && hpos == 9'd0) sync_tg <= ~sync_tg;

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

// OSD state into clk_pix (changes rarely: a bit skew lasts one clock)
reg [33:0] osd_s1 = 34'd0, osd_s2 = 34'd0;
always @(posedge clk_pix) begin
	osd_s1 <= {osd_on, sel, set, sv_st, mode};
	osd_s2 <= osd_s1;
end
wire p_on = osd_s2[33];
wire [3:0] p_sel = osd_s2[32:29];
wire [23:0] p_set = osd_s2[28:5];
wire [1:0] p_sv = osd_s2[4:3];
wire [2:0] p_mode = osd_s2[2:0];
wire signed [4:0] p_hsh = p_set[7:3], p_vsh = p_set[12:8];
wire [1:0] p_scl = p_set[14:13];

// output line v shows host line 32 + shift Y + v / 2: line buffer parity = v[1] ^ shift Y[0];
// x = h + 24 - 2 * shift X (the buffer starts at T 36)
wire [14:0] lb_q;
wire [9:0] lb_x = h + 10'd24 - {{4{p_hsh[4]}}, p_hsh, 1'b0};
line_buf u_lb (.wclk(clk_sys), .we(lb_we1), .waddr(lb_waddr1), .wdata(lb_rgb),
	.rclk(clk_pix), .raddr({v[1] ^ p_vsh[0], lb_x}), .rdata(lb_q));

wire [7:0] tr, tg, tb;
test_pattern u_pattern (.clk(clk_pix), .h(h), .v(v),
	.row0(20'd0), .row1(20'd0), .row2(20'd0), .row3(20'd0), .row4(20'd0), .row5(20'd0), .row6(20'd0),
	.int_blink(1'b0), .clk_alive(1'b0), .int_alive(1'b0), .long_frame(1'b0), .r(tr), .g(tg), .b(tb));

// sums of two palette levels 0..30 -> 8 bits (x 8.5: a single colour level x 17); scanlines darken odd output
// lines; then the OSD
function [7:0] lv8(input [4:0] x);
	lv8 = {x, 3'b000} + {4'd0, x[4:1]};
endfunction
wire [7:0] lr = lv8(lb_q[14:10]), lg = lv8(lb_q[9:5]), lb = lv8(lb_q[4:0]);
function [7:0] scan(input [7:0] x, input [1:0] m);
	scan = (m == 2'd1) ? x - {2'b00, x[7:2]} : (m == 2'd2) ? {1'b0, x[7:1]} : x;
endfunction
wire [1:0] scl_now = v[0] ? p_scl : 2'd0;
wire [23:0] pic = host ? {scan(lr, scl_now), scan(lg, scl_now), scan(lb, scl_now)} : {tr, tg, tb};
wire [23:0] orgb;
osd_draw u_osd (.clk(clk_pix), .h(h), .v(v), .on(p_on), .sel(p_sel), .set(p_set), .sv_st(p_sv), .locked(host),
	.mode(p_mode), .pic(pic), .rgb(orgb));
always @* {r, g, b} = orgb;

endmodule
