// The card without board specifics (PLL, TMDS pins): bus listener, host time base, video RAM, renderer,
// line buffer, 720x576 output with genlock. Locked to a host: the ZX picture (host lines 32..319, each twice,
// one host line behind); no host: the Ф0 test picture at 50 Hz.
// 1024x768 (OSD item: Off / 16C / 16C + 512 / 16C + 512 as 512x384): with 16 colours (or 512x192) on, the output
// switches to 1024x768 at 54 MHz (full = 1: the top selects clk_pix 54 / TMDS 270 MHz): the paper without border,
// 16C x 4, 512x192 x 2 / x 4, 512x384 x 2 (even lines screen 5, odd lines screen 7); lines of 512 points fetched
// from the SDRAM by full1024 (frame locked to the host, the lines are read at output time).
// Next Layer 2 (OSD item, 720x576 only): layer2 keeps the 256x192 x 8-bit layer in the SDRAM and fetches a line
// every host line into fbuf (free outside 1024x768); a non-transparent Layer 2 point covers the ULA picture.
module zx_core #(
	parameter FETCH_LEAD = 3,
	parameter SDRAM_INIT = 8192,   // power-up wait of the SDRAM in 54 MHz clocks (shorter in simulation)
	parameter MS = 108000,         // clk_sys clocks a millisecond for the OSD timers (shorter in simulation)
	parameter FULL_FR = 8,         // 16C 1024x768 switches after this many frames in a row
	parameter SD_BURST = 1,        // Layer 2 reads: 1 = SDRAM bursts of 8 READs, 0 = 8 single READs
	parameter NF_OFF = 25          // noflic Auto: off after this many frames without flicker (shorter in simulation)
) (
	input  wire        clk_sys,      // 108 MHz
	input  wire        clk_pix,      // 27 MHz (54 MHz while full), same PLL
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
	input  wire        bus_nnmi,     // host /NMI (the NMI button): video reset with the OSD item NMI reset on
	// the only bus outputs: ULA+ data port #FF3B read (the top drives BUS_D, BUF_DIR(1), BUS_NIORQGE while ul_oe)
	output wire        ul_oe,
	// and the host ROM block (BUS_NROMOE = 1) in a write into #0000-#3FFF with the Layer 2 write mapping on
	output wire        rom_blk,
	output reg  [7:0]  ul_dout = 8'hFF,
	// configuration flash (settings)
	output wire        spi_clk,
	output wire        spi_ncs,
	output wire        spi_mosi,
	input  wire        spi_miso,
	// bitstream switch (rtl/boot): reconfigure into the loader in bank 0 (level, held)
	output reg         reboot = 1'b0,
	output reg  [7:0]  r = 8'd0,
	output reg  [7:0]  g = 8'd0,
	output reg  [7:0]  b = 8'd0,
	output reg         hs = 1'b1,
	output reg         vs = 1'b1,
	output reg         de = 1'b0,
	output reg         full = 1'b0,  // 1024x768 output: clk_pix 54 MHz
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
reg nmi_rst;
wire [11:0] pal_d;
wire up_we, ulap_on;
wire [5:0] up_idx;
wire [7:0] up_d, up_reg, up_mode, up_last, up_q3;
wire kb_we;
wire [7:0] kb_rows;
wire [4:0] kb_d;
wire mw_we, io_we, mw_end;
wire [15:0] w_a, we_a;
wire [7:0] w_d, we_d;
zx_sniff u_sniff (.clk(clk_sys), .bus_a(bus_a), .bus_d(bus_d), .bus_nmreq(bus_nmreq), .bus_niorq(bus_niorq),
	.bus_nwr(bus_nwr), .bus_nrd(bus_nrd), .bus_nm1(bus_nm1), .bus_nreset(bus_nreset), .vid_rst(nmi_rst),
	.kb_we(kb_we), .kb_rows(kb_rows), .kb_d(kb_d),
	.up_we(up_we), .up_idx(up_idx), .up_d(up_d), .ulap_on(ulap_on), .up_reg(up_reg), .up_mode(up_mode),
	.up_last(up_last),
	.vram_we(vram_we), .vram_addr(vram_waddr), .vram_d(vram_wd), .border(border), .border_bri(border_bri), .p7ffd(p7ffd), .pff(pff),
	.peff7(peff7), .dos(dos), .host_reset(host_reset), .pal_we(pal_we), .pal_d(pal_d),
	.sh_we(sh_we), .sh_addr(sh_addr), .mw_we(mw_we), .io_we(io_we), .w_a(w_a), .w_d(w_d),
	.mw_end(mw_end), .we_a(we_a), .we_d(we_d));

// OSD menu and the settings
wire osd_on, ld_done, ld_ok, sv_start, sv_busy, sv_done, sv_ok;
wire bt_start, bt_now, bt_done, bt_ok;
wire [3:0] bt_slot;
wire [3:0] sel;
wire [31:0] set, ld_set;
wire [1:0] sv_st;
osd_menu #(.MS(MS)) u_menu (.clk(clk_sys), .kb_we(kb_we), .kb_rows(kb_rows), .kb_d(kb_d),
	.ld_done(ld_done), .ld_ok(ld_ok), .ld_set(ld_set), .sv_start(sv_start), .sv_busy(sv_busy), .sv_done(sv_done),
	.sv_ok(sv_ok), .osd_on(osd_on), .sel(sel), .set(set), .sv_st(sv_st), .keys());
osd_flash #(.MS(MS)) u_flash (.clk(clk_sys), .ld_done(ld_done), .ld_ok(ld_ok), .ld_set(ld_set),
	.sv_start(sv_start), .sv_set(set), .sv_busy(sv_busy), .sv_done(sv_done), .sv_ok(sv_ok),
	.bt_start(bt_start), .bt_slot(bt_slot), .bt_done(bt_done), .bt_ok(bt_ok),
	.spi_clk(spi_clk), .spi_ncs(spi_ncs), .spi_mosi(spi_mosi), .spi_miso(spi_miso));
// bitstream switch: register #E0 of the ZX-UNO ports saves the slot for the loader; "now" reconfigures after the
// record is in the flash (not if the save failed)
boot_port u_bport (.clk(clk_sys), .io_we(io_we), .w_a(w_a), .w_d(w_d), .bt_start(bt_start), .bt_slot(bt_slot),
	.bt_now(bt_now));
// (set and cleared: a register that is only ever set is "stuck at VCC" for Quartus, power-up value ignored: the card
// then reconfigured into the loader right after every load)
always @(posedge clk_sys) reboot <= (reboot || (bt_done && bt_ok && bt_now)) && !host_reset;
// NMI reset (OSD item, set[25]): host /NMI low for 15 clocks -> one pulse: the video state as after /RESET (#FF,
// #EFF7, ULA+ mode, Layer 2, palettes), #7FFD and TR-DOS kept
reg [1:0] nmi_s = 2'b11;
reg [3:0] nmi_cnt = 4'd0;
initial nmi_rst = 1'b0;
always @(posedge clk_sys) begin
	nmi_s <= {nmi_s[0], bus_nnmi};
	nmi_rst <= set[25] && !nmi_s[1] && (nmi_cnt == 4'd14);
	if (nmi_s[1]) nmi_cnt <= 4'd0; else if (nmi_cnt != 4'd15) nmi_cnt <= nmi_cnt + 4'd1;
end
wire vid_reset = host_reset || nmi_rst;
wire opt_pal = (set[1:0] == 2'd0);
wire opt_timex = (set[1:0] == 2'd1);
wire opt_m16 = set[2];
wire [1:0] nf_mode = set[15] ? 2'd2 : set[24] ? 2'd1 : 2'd0;   // noflic: 0 Auto, 1 On, 2 Off
wire ulap = ulap_on && !set[16];         // ULA+ palette in use
wire opt_512 = (set[18:17] != 2'd2);     // 512x192 allowed (0 colour, 1 mono, 2 off)
wire m512 = opt_512 && peff7[1] && !(opt_m16 && peff7[0]);
wire mc8 = peff7[5];                     // multicolour 8x1 (16C and 512 come first in the renderer)
wire m384 = peff7[6];                    // 384x304 (16C and 512 come first)
wire opt_fc = set[19];                   // FlashColor
wire m16_on = opt_m16 && peff7[0];
// 16C 1024x768: on / off after FULL_FR frames in a row with the other state wanted (a program switching 16C
// back and forth must not make the monitor resync all the time); off at once without the host
// set[21:20]: 0 off, 1 16C, 2 (3) 16C + 512x192; set[22]: 512x192 shown as 512x384 (both outputs, mono / colour
// 8x8 / multicolour)
// set[21:20]: 1 16C: 1024x768 with 16 colours on; 2 ZX: with every mode 1024x768 shows as on 720x576 (standard
// screen, 16C, Layer 2, 512x192 / 512x384): not with Timex, multicolour 8x1, 384x304, ULA+, noflic (those on
// 720x576); 3 all: always (Timex / multicolour / the paper of 384x304 drawn too; no border, ULA+, noflic,
// FlashColor). Layer 2 is not shown over 512x192 on 1024x768 (512 points + the layer do not fit a buffer half).
wire l2_vis_r;
wire fm_on;
wire [7:0] tx = opt_timex ? pff : 8'd0;
wire g256 = !m16_on && !m512;                            // a 256-point ULA mode (not 16C, not 512)
wire f_scr1 = m384 ? !mc8 : (!mc8 && !tx[2] && !tx[1] && tx[0]);
wire f_hic = m384 ? mc8 : (mc8 || (!tx[2] && tx[1]));
wire f_hires = g256 && !m384 && !mc8 && tx[2];
// noflic in effect: on (detected / forced) with a mixable mode (standard screen, Timex screen 1 / hicolour,
// multicolour 8x1; not ULA+, hires, 16C, 512, 384x304)
wire nofl_on = fm_on && !ulap && g256 && !m384 && !f_hires;
wire zx_ok = !g256 || !(m384 || mc8 || tx[2:0] != 3'd0 || ulap || nofl_on);
wire full_want = locked && (set[21:20] == 2'd3 || (set[21:20] == 2'd1 && m16_on) || (set[21:20] == 2'd2 && zx_ok));
wire full_x384 = set[22] && m512 && !m16_on;
wire x384_720 = set[22] && m512 && !full;
reg [3:0] full_cnt = 4'd0;
always @(posedge clk_sys) begin
	if (!locked) begin
		full <= 1'b0; full_cnt <= 4'd0;
	end else if (frame_tick) begin
		if (full_want == full) full_cnt <= 4'd0;
		else if (full_cnt == FULL_FR - 1) begin full <= full_want; full_cnt <= 4'd0; end
		else full_cnt <= full_cnt + 4'd1;
	end
end
wire signed [4:0] vsh = set[12:8];
// the mode shown in the OSD status row (8: 16C 1024x768, 9: 512 multicolour, 10: 512 on 1024x768, 11: 512x384,
// 12: Layer 2 shown, 13: Layer 2 on 1024x768, 14: the standard / Timex screen on 1024x768)
wire l2_shown;
wire [3:0] mode = full ? (l2_shown ? 4'd13 : m16_on ? 4'd8 : m512 ? (full_x384 ? 4'd11 : 4'd10) : 4'd14) :
	l2_shown ? 4'd12 : (opt_m16 && peff7[0]) ? 4'd4 :
	m512 ? (x384_720 ? 4'd11 : (mc8 && !set[17]) ? 4'd9 : 4'd7) : nofl_on ? 4'd5 : ulap ? 4'd6 : !opt_timex ? 4'd0 : pff[2] ? 4'd3 : pff[1] ? 4'd2 :
	pff[0] ? 4'd1 : 4'd0;

// SDRAM: shadow of the whole host RAM (16 colours read pages 4 / 6 from it)
wire sd_rd, sd_done, sd_ready, sd_req, sd_we, sd_ack, r_sd_rd, f_sd_rd, f_busy;
wire [16:0] sd_raddr, r_sd_addr, f_sd_addr;
wire [21:0] sd_addr;
wire sd_bl8, l2_sw, l2_brd, l2_bdone;
wire [21:0] l2_sw_addr, l2_baddr;
wire [7:0] l2_sw_data;
wire [63:0] sd_q64, l2_bdata;
// reads: the renderer, or full1024 (1024x768: the renderer then has no SDRAM mode)
assign sd_rd = r_sd_rd | f_sd_rd;
assign sd_raddr = f_busy ? f_sd_addr : r_sd_addr;
wire [7:0] sd_rdata, sd_wdata, sd_q;
wire [15:0] sd_late;
wire sd_overflow;
wire fm_crd, fm_cwe, fm_cdone;
wire [21:0] fm_caddr;
wire [63:0] fm_cwdata, sd_wd64;
sdram_port u_sdp (.clk(clk_sys), .ready(sd_ready), .wr(sh_we), .wr_addr({5'd0, sh_addr}), .wr_data(vram_wd),
	.wr2(l2_sw), .wr2_addr(l2_sw_addr), .wr2_data(l2_sw_data),
	.rd(sd_rd), .rd_addr({5'd0, sd_raddr}), .rd_done(sd_done), .rd_data(sd_rdata), .overflow(sd_overflow),
	.b_rd(l2_brd), .b_addr(l2_baddr), .b_done(l2_bdone), .b_data(l2_bdata),
	.c_rd(fm_crd), .c_we(fm_cwe), .c_addr(fm_caddr), .c_wdata(fm_cwdata), .c_done(fm_cdone),
	.req(sd_req), .we(sd_we), .bl8(sd_bl8), .addr(sd_addr), .wdata(sd_wdata), .wdata64(sd_wd64), .ack(sd_ack), .rdata(sd_q), .rdata64(sd_q64));
sdram_ctrl #(.INIT_WAIT(SDRAM_INIT), .BURST(SD_BURST)) u_sdc (.clk(clk_sdr), .req(sd_req), .we(sd_we), .bl8(sd_bl8), .addr(sd_addr), .wdata(sd_wdata), .wdata64(sd_wd64), .ack(sd_ack),
	.rdata(sd_q), .rdata64(sd_q64), .ready(sd_ready), .dram_dq(dram_dq), .dram_a(dram_a), .dram_ba(dram_ba), .dram_dqm(dram_dqm),
	.dram_nras(dram_nras), .dram_ncas(dram_ncas), .dram_nwe(dram_nwe));

zx_vram u_vram (.clk(clk_sys), .we(vram_we), .waddr(vram_waddr), .wdata(vram_wd), .raddr(vram_raddr), .rdata(vram_rd));

wire lb_we;
wire [10:0] lb_waddr;
wire [12:0] lb_wd;
wire [3:0] idx_out;
wire [11:0] pc1, pc2, uc1, uc2;
// the line buffer keeps the two colours of a point (equal without noflic / 512x384); the output sums them per
// channel (levels 0..30) or, in 512x384, shows the first on the first output line and the second on the second.
// A FlashColor point (lb_wd[12]): S = (INK + 3 PAPER) / 2 on the 0..30 scale, kept as floor(S / 2), ceil(S / 2)
// so the sum is S
function [7:0] cmix(input [3:0] a, input [3:0] b);   // {floor(S / 2), ceil(S / 2)}
	reg [5:0] t;
	reg [4:0] s;
	begin
		t = {2'b00, a} + {1'b0, b, 1'b0} + {2'b00, b} + 6'd1;
		s = t[5:1];
		cmix = {s[4:1], s[4:1] + {3'd0, s[0]}};
	end
endfunction
// two pipeline stages after the palette reads (108 MHz): the line buffer write follows two clocks later
reg lb_we1 = 1'b0, mix1 = 1'b0;
reg [10:0] lb_waddr1 = 11'd0;
reg [11:0] c1q = 12'd0, c2q = 12'd0;
reg ulq = 1'b0;
// the ULA+ palette is read synchronously (its own output register, the same clock as c1q / c2q)
wire [11:0] c1v = ulq ? uc1 : c1q, c2v = ulq ? uc2 : c2q;
reg lb_we2 = 1'b0, mix2 = 1'b0;
reg [10:0] lb_waddr2 = 11'd0;
reg [11:0] c1r = 12'd0, c2r = 12'd0;
always @(posedge clk_sys) begin
	lb_we1 <= lb_we; lb_waddr1 <= lb_waddr; c1q <= pc1; c2q <= pc2; ulq <= ulap; mix1 <= lb_wd[12];
	lb_we2 <= lb_we1; lb_waddr2 <= lb_waddr1; c1r <= c1v; c2r <= c2v; mix2 <= mix1;
end
wire [7:0] mx_r = cmix(c1r[11:8], c2r[11:8]), mx_g = cmix(c1r[7:4], c2r[7:4]), mx_b = cmix(c1r[3:0], c2r[3:0]);
wire [23:0] lb_rgb = mix2 ? {mx_r[7:4], mx_g[7:4], mx_b[7:4], mx_r[3:0], mx_g[3:0], mx_b[3:0]} : {c1r, c2r};
zx_render #(.FETCH_LEAD(FETCH_LEAD)) u_render (.clk(clk_sys), .t_tick(t_tick), .hpos(hpos), .line(line),
	.frame_tick(frame_tick), .border(border), .border_bri(opt_pal && border_bri), .scr(p7ffd[3]), .pff(opt_timex ? pff : 8'd0), .m16(m16_on && !full), .m512(m512 && !full), .m512_mono(set[17]), .x384(x384_720), .mc8(mc8), .m384(m384 && !full), .fc_en(opt_fc), .ulap(ulap), .fm_cur(fm_cur), .fm_prev(fm_prev), .fm_mix(fm_mix),
	.sd_rd(r_sd_rd), .sd_addr(r_sd_addr), .sd_done(sd_done), .sd_data(sd_rdata), .sd_late(sd_late),
	.vram_raddr(vram_raddr), .vram_rdata(vram_rd), .lb_we(lb_we), .lb_addr(lb_waddr), .lb_data(lb_wd), .idx_out(idx_out));

// noflic: frame mixing (frame buffer in the SDRAM, detection)
wire [7:0] fm_cur, fm_prev;
wire fm_mix;
wire [15:0] fm_late;
fmix #(.OFF_FR(NF_OFF)) u_fmix (.clk(clk_sys), .t_tick(t_tick), .hpos(hpos), .line(line), .frame_tick(frame_tick), .locked(locked),
	.nmode(nf_mode), .scr(p7ffd[3]), .cur(fm_cur), .prev(fm_prev), .mix(fm_mix), .on(fm_on),
	.c_rd(fm_crd), .c_we(fm_cwe), .c_addr(fm_caddr), .c_wdata(fm_cwdata), .c_done(fm_cdone), .c_data(l2_bdata),
	.late(fm_late));

// palette: looked up as the renderer writes the line buffer (a change shows from that host T state on)
zx_palette u_pal (.clk(clk_sys), .rst(vid_reset), .we(pal_we), .widx(idx_out), .wd(pal_d), .en(opt_pal),
	.ridx(lb_wd[9:6]), .rgb(pc1), .ridx2(lb_wd[3:0]), .rgb2(pc2), .ridx3(f_pidx), .rgb3(f_prgb));

// 1024x768: line fetch from the SDRAM into the 1024x768 line buffer; FLASH phase as the renderer (not with FlashColor)
wire fr_tg, fr_half, fr_s;
wire [7:0] fr_y;
reg [4:0] ffc = 5'd0;
always @(posedge clk_sys) if (frame_tick) ffc <= ffc + 5'd1;
wire [3:0] f_pidx;
wire [11:0] f_prgb;
wire fb_we;
wire [9:0] fb_waddr;
wire [15:0] f_late;
wire [11:0] fb_wd;
wire f_go;
full1024 u_full (.clk(clk_sys), .req_tg(fr_tg), .req_y(fr_y), .req_half(fr_half), .req_x384(full_x384),
	.req_s(fr_s), .scr(p7ffd[3]), .m16(m16_on), .std(g256 && !f_hires), .scr1(f_scr1), .hic(f_hic), .hires(f_hires),
	.hcol(tx[5:3]), .go(f_go), .mono(set[17]), .mc(mc8), .fl(ffc[4] && !opt_fc),
	.sd_rd(f_sd_rd), .sd_addr(f_sd_addr), .sd_done(sd_done), .sd_data(sd_rdata), .busy(f_busy), .late(f_late),
	.pidx(f_pidx), .prgb(f_prgb), .fb_we(fb_we), .fb_addr(fb_waddr), .fb_data(fb_wd));
// Next Layer 2 (set[23] = off)
wire l2_fb_we;
wire [9:0] l2_fb_addr;
wire [12:0] l2_fb_data;
wire [15:0] l2_late;
wire l2_wmap;
wire l2_rdy;
layer2 u_l2 (.clk(clk_sys), .rst(vid_reset), .en(locked && !set[23] && !(full && (m512 || f_hires))), .io_we(io_we), .mw_end(mw_end),
	.full(full), .f_go(f_go), .f_y(fr_y), .f_half(fr_half), .fb_rdy(l2_rdy), .vis_o(l2_vis_r),
	.ea(we_a), .ed(we_d), .wa(w_a), .wd(w_d), .wmap_on(l2_wmap), .t_tick(t_tick), .hpos(hpos), .line(line),
	.sw(l2_sw), .sw_addr(l2_sw_addr), .sw_data(l2_sw_data),
	.b_rd(l2_brd), .b_addr(l2_baddr), .b_done(l2_bdone), .b_data(l2_bdata),
	.fb_we(l2_fb_we), .fb_addr(l2_fb_addr), .fb_data(l2_fb_data), .shown(l2_shown), .late(l2_late));
zx_ulapal u_ulapal (.clk(clk_sys), .rst(vid_reset), .we(up_we), .widx(up_idx), .wd(up_d),
	.ridx(lb_wd[11:6]), .rgb(uc1), .ridx2(lb_wd[5:0]), .rgb2(uc2), .ridx3(up_reg[5:0]), .q3(up_q3));

// ULA+ read back (#FF3B): the selected palette entry / the mode byte / the last data byte; answered only with
// ULA+ on in the OSD. ul_oe straight from the bus pins (as divgmx_basic): IN cycle (/IORQ, /RD low, /M1 high),
// full address; the byte is set up long before (the register is selected by an earlier OUT)
always @(posedge clk_sys)
	ul_dout <= (up_reg[7:6] == 2'b00) ? up_q3 : (up_reg == 8'h40) ? up_mode : up_last;
assign ul_oe = !set[16] && !bus_niorq && !bus_nrd && bus_nm1 && bus_a == 16'hFF3B;
// Layer 2 write mapping: the host ROM of the Pentagon drives the bus in writes into #0000-#3FFF too; blocked while
// /MREQ and /WR are low there (straight from the pins: a write of a /BUSRQ copier keeps /WR low for 1 T only),
// only with the mapping on and Layer 2 on in the OSD; the byte is taken at the end of /WR
assign rom_blk = l2_wmap && !set[23] && !bus_nmreq && !bus_nwr && bus_a[15:14] == 2'b00;

// genlock event: host line 33 + shift Y, T 0 (line 32 + shift Y is complete in the line buffer); 16C 1024x768:
// host line FULL_EV (the output paper, 768 lines = 284 host lines, ends before the next INT)
localparam FULL_EV = 9'd30;
wire [8:0] ev_line = full ? FULL_EV : 9'd33 + {{4{vsh[4]}}, vsh};
reg sync_tg = 1'b0;
always @(posedge clk_sys) if (t_tick && locked && line == ev_line && hpos == 9'd0) sync_tg <= ~sync_tg;

// ---------------------------------------------------------------- clk_pix: output side
reg [2:0] sync_s = 3'd0;
reg [1:0] lock_s = 2'd0, full_s = 2'd0, x384_s = 2'd0, x7_s = 2'd0, l2_s = 2'd0, w256_s = 2'd0;
always @(posedge clk_pix) begin
	sync_s <= {sync_s[1:0], sync_tg};
	lock_s <= {lock_s[0], locked};
	full_s <= {full_s[0], full};
	x384_s <= {x384_s[0], full_x384};
	x7_s <= {x7_s[0], x384_720};
	l2_s <= {l2_s[0], l2_shown};
	w256_s <= {w256_s[0], m16_on || (g256 && !f_hires)};
end
wire p_w256 = w256_s[1];                              // 1024x768: 256 points a line (16C / standard + Layer 2)
wire p_l2 = l2_s[1];                                  // Layer 2 shown
wire p_x7 = x7_s[1];                                  // 512x384 on 720x576
wire p_full = full_s[1];
wire p_x384 = x384_s[1];
wire host = lock_s[1];
wire sync_ev = host && (sync_s[2] != sync_s[1]);

wire [9:0] h, v;
wire frame_start;
// the event reaches clk_pix ~3 clocks after the host position: target h = 3
wire hs7, vs7, de7;
video_timing #(.TARGET_H(3), .TARGET_V(0)) u_timing (.clk(clk_pix), .long_frame(host), .sync_ev(sync_ev && !p_full),
	.h(h), .v(v), .hs(hs7), .vs(vs7), .de(de7), .frame_start(frame_start));

// 1024x768: buffer point xh / 2 (512 a line; 16C points written twice). 16C / 512x192: output line xv shows line
// xv / 4 (half y[0]); line y + 1 is asked for at the start of line 4 y into the other half. 512x384: output lines
// 2 q, 2 q + 1 show line q / 2 of screen q[0] (half q[0]); pair q + 1 is asked for at the start of pair q. Line 0
// / pair 0 at output line 768. A 512 line takes ~35 us (pair: 47 us).
wire [10:0] xh;
wire [9:0] xv;
wire hsx, vsx, dex;
video_timing_xga #(.TARGET_H(3), .TARGET_V(0)) u_timing_x (.clk(clk_pix), .sync_ev(sync_ev && p_full),
	.h(xh), .v(xv), .hs(hsx), .vs(vsx), .de(dex));
reg fr_tg_r = 1'b0, fr_half_r = 1'b0, fr_s_r = 1'b0;
reg [7:0] fr_y_r = 8'd0;
wire [8:0] q1 = xv[9:1] + 9'd1;                       // next pair (512x384)
wire [7:0] y1 = xv[9:2] + 8'd1;                       // next line
always @(posedge clk_pix) if (p_full && xh == 11'd0) begin
	if (xv == 10'd768) begin
		fr_y_r <= 8'd0; fr_half_r <= 1'b0; fr_s_r <= 1'b0; fr_tg_r <= ~fr_tg_r;
	end else if (p_x384) begin
		if (xv < 10'd766 && xv[0] == 1'b0) begin
			fr_y_r <= q1[8:1]; fr_half_r <= q1[0]; fr_s_r <= q1[0]; fr_tg_r <= ~fr_tg_r;
		end
	end else if (xv < 10'd764 && xv[1:0] == 2'd0) begin
		fr_y_r <= y1; fr_half_r <= y1[0]; fr_s_r <= 1'b0; fr_tg_r <= ~fr_tg_r;
	end
end
assign fr_tg = fr_tg_r;
assign fr_y = fr_y_r;
assign fr_half = fr_half_r;
assign fr_s = fr_s_r;
// fbuf: 1024x768 lines (full1024), else the Layer 2 lines {transparent, R G B} at {host line[0], 0, x}
reg [12:0] fbuf [0:1023];
reg [12:0] fb_q = 13'd0;
// writes: full1024 first; Layer 2 through an 8-entry FIFO (both write in 1024x768; layer2 waits while 4+ are queued)
reg [22:0] l2q [0:7];
reg [2:0] l2q_wp = 3'd0, l2q_rp = 3'd0;
reg [3:0] l2q_n = 4'd0;
assign l2_rdy = (l2q_n < 4'd4);
wire l2q_pop = !fb_we && (l2q_n != 4'd0);
always @(posedge clk_sys) begin
	if (l2_fb_we) begin l2q[l2q_wp] <= {l2_fb_addr, l2_fb_data}; l2q_wp <= l2q_wp + 3'd1; end
	if (l2q_pop) l2q_rp <= l2q_rp + 3'd1;
	l2q_n <= l2q_n + {3'd0, l2_fb_we} - {3'd0, l2q_pop};
end
wire [22:0] l2q_o = l2q[l2q_rp];
wire fbw = fb_we || l2q_pop;
wire [9:0] fbw_a = fb_we ? fb_waddr : l2q_o[22:13];
wire [12:0] fbw_d = fb_we ? {1'b0, fb_wd} : l2q_o[12:0];
always @(posedge clk_sys) if (fbw) fbuf[fbw_a] <= fbw_d;
wire [9:0] lb_x;
wire [9:0] l2x = lb_x - 10'd128;                      // paper from line buffer x 128 (T 68), 2 points a pixel
wire l2_in = (lb_x >= 10'd128) && (lb_x < 10'd640);
reg l2_in_q = 1'b0;

wire hs_n = p_full ? hsx : hs7;
wire vs_n = p_full ? vsx : vs7;
wire de_n = p_full ? dex : de7;
assign dbg_h = h;
assign dbg_v = v;
assign dbg_locked = host;

// OSD state into clk_pix (changes rarely: a bit skew lasts one clock)
reg [42:0] osd_s1 = 43'd0, osd_s2 = 43'd0;
always @(posedge clk_pix) begin
	osd_s1 <= {osd_on, sel, set, sv_st, mode};
	osd_s2 <= osd_s1;
end
wire p_on = osd_s2[42];
wire [3:0] p_sel = osd_s2[41:38];
wire [31:0] p_set = osd_s2[37:6];
wire [1:0] p_sv = osd_s2[5:4];
wire [3:0] p_mode = osd_s2[3:0];
wire signed [4:0] p_hsh = p_set[7:3], p_vsh = p_set[12:8];
wire [1:0] p_scl = p_set[14:13];

// output line v shows host line 32 + shift Y + v / 2: line buffer parity = v[1] ^ shift Y[0];
// x = h + 24 - 2 * shift X (the buffer starts at T 36)
wire [23:0] lb_q;
assign lb_x = h + 10'd24 - {{4{p_hsh[4]}}, p_hsh, 1'b0};
// 1024x768 with 256 points (p_w256): a point = 4 clocks; during point g - 1 the screen point g ({half, 0, g}, clock
// 0) and the layer point g ({half, 1, g}, clock 1) are read, taken at clocks 1 / 2, shown from clock 0 of point g
// (one clock behind xh, as the 512 path); the last clocks of a line read point 0 of the next line
wire [8:0] xg = xh[10:2] + 9'd1;
wire xwrap = (xh[10:2] == 9'd319);
wire [9:0] xvn = xwrap ? xv + 10'd1 : xv;
wire [7:0] gn = xwrap ? 8'd0 : xg[7:0];
reg [12:0] u_n = 13'd0, l_n = 13'd0, u_c = 13'd0, l_c = 13'd0;
always @(posedge clk_pix) begin
	fb_q <= fbuf[!p_full ? {v[1] ^ p_vsh[0], 1'b1, l2x[8:1]} : !p_w256 ? {p_x384 ? xv[1] : xv[2], xh[9:1]} :
		{xvn[2], xh[1:0] == 2'd1, gn}];
	l2_in_q <= l2_in && p_l2;
	if (xh[1:0] == 2'd1) u_n <= fb_q;
	if (xh[1:0] == 2'd2) l_n <= fb_q;
	if (xh[1:0] == 2'd0) begin u_c <= u_n; l_c <= l_n; end
end
wire [11:0] fpt = !p_w256 ? fb_q[11:0] : (p_l2 && !l_c[12]) ? l_c[11:0] : u_c[11:0];
line_buf u_lb (.wclk(clk_sys), .we(lb_we2), .waddr(lb_waddr2), .wdata(lb_rgb),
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
// 512x384: output line v[0] = 0 -> colour 1 (screen 5), 1 -> colour 2 (screen 7), doubled; else the sum
wire [11:0] lq1 = lb_q[23:12], lq2 = lb_q[11:0];
wire [11:0] lqs = v[0] ? lq2 : lq1;
function [4:0] ch2(input [3:0] a, input [3:0] b, input one, input [3:0] c);
	ch2 = one ? {c, 1'b0} : {1'b0, a} + {1'b0, b};
endfunction
// Layer 2 over it: a non-transparent point shown as one colour
wire l2_pt = l2_in_q && !fb_q[12];
wire [7:0] lr = lv8(ch2(lq1[11:8], lq2[11:8], p_x7 || l2_pt, l2_pt ? fb_q[11:8] : lqs[11:8])),
	lg = lv8(ch2(lq1[7:4], lq2[7:4], p_x7 || l2_pt, l2_pt ? fb_q[7:4] : lqs[7:4])),
	lb = lv8(ch2(lq1[3:0], lq2[3:0], p_x7 || l2_pt, l2_pt ? fb_q[3:0] : lqs[3:0]));
function [7:0] scan(input [7:0] x, input [1:0] m);
	scan = (m == 2'd1) ? x - {2'b00, x[7:2]} : (m == 2'd2) ? {1'b0, x[7:1]} : x;
endfunction
wire [1:0] scl_now = (p_full ? xv[0] : v[0]) ? p_scl : 2'd0;
wire [7:0] fr = {2{fpt[11:8]}}, fg = {2{fpt[7:4]}}, fbb = {2{fpt[3:0]}};
wire [23:0] pic = p_full ? {scan(fr, scl_now), scan(fg, scl_now), scan(fbb, scl_now)} :
	host ? {scan(lr, scl_now), scan(lg, scl_now), scan(lb, scl_now)} : {tr, tg, tb};
// the OSD window (512 x 288 at 104, 176 of 720x576) centred on 1024x768: coordinates - (152, 96)
wire [10:0] oxh = xh - 11'd152;
wire [9:0] oxv = xv - 10'd96;
wire [9:0] o_h = !p_full ? h : (xh >= 11'd152 && xh < 11'd1176) ? oxh[9:0] : 10'h3FF;
wire [9:0] o_v = !p_full ? v : (xv >= 10'd96) ? oxv : 10'h3FF;
wire [23:0] orgb;
osd_draw u_osd (.clk(clk_pix), .h(o_h), .v(o_v), .on(p_on), .sel(p_sel), .set(p_set), .sv_st(p_sv), .locked(host),
	.mode(p_mode), .pic(pic), .rgb(orgb));
// one register stage before the TMDS encoders (54 MHz in 1024x768): picture and syncs together
always @(posedge clk_pix) begin
	{r, g, b} <= orgb;
	hs <= hs_n; vs <= vs_n; de <= de_n;
end

endmodule
