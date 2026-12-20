// Bitstream switch test. A: card side, boot_port + osd_flash + the flash model: OUT (#FC3B),#E0 / OUT (#FD3B),v
// saves the boot record 44 42 slot ~slot at #7E0000 (4 KB erase), "now" sets reboot, wrong values are ignored, the
// OSD settings record stays. B: the loader (divgmx_loader with an altremote_update stand-in) in several cases:
// record -> its slot, no record -> 1, failed load -> 1, two failed loads -> stays, watchdog off before reconfig.
`timescale 1ns/1ps
module tb_boot;

integer fails = 0;
task check(input c, input [8*48-1:0] what);
	begin
		if (!c) begin fails = fails + 1; $display("FAIL: %0s", what); end
		else $display("ok:   %0s", what);
	end
endtask

// ---------------------------------------------------------------- A: card side (clk_sys 108 MHz)
reg clk = 0;
always #4.63 clk = ~clk;

reg io_we = 0;
reg [15:0] w_a = 0;
reg [7:0] w_d = 0;
wire bt_start, bt_now, bt_done, bt_ok;
wire [3:0] bt_slot;
boot_port u_bp (.clk(clk), .io_we(io_we), .w_a(w_a), .w_d(w_d), .bt_start(bt_start), .bt_slot(bt_slot), .bt_now(bt_now));

wire spi_clk, spi_ncs, spi_mosi, spi_miso;
wire ld_done, ld_ok, sv_busy, sv_done, sv_ok;
wire [31:0] ld_set;
osd_flash #(.MS(1000), .START_MS(2), .TIMEOUT_MS(400)) u_fl (.clk(clk), .ld_done(ld_done), .ld_ok(ld_ok), .ld_set(ld_set),
	.sv_start(1'b0), .sv_set(32'd0), .sv_busy(sv_busy), .sv_done(sv_done), .sv_ok(sv_ok),
	.bt_start(bt_start), .bt_slot(bt_slot), .bt_done(bt_done), .bt_ok(bt_ok),
	.spi_clk(spi_clk), .spi_ncs(spi_ncs), .spi_mosi(spi_mosi), .spi_miso(spi_miso));
spi_flash_model #(.ERASE_NS(50000), .PROG_NS(5000)) u_fm (.sck(spi_clk), .ncs(spi_ncs), .mosi(spi_mosi), .miso(spi_miso));

reg reboot = 0;
integer n_done = 0;
always @(posedge clk) begin
	if (bt_done && bt_ok && bt_now) reboot <= 1'b1;
	if (bt_done) n_done = n_done + 1;
end

task out(input [15:0] a, input [7:0] d);
	begin
		@(posedge clk) begin io_we <= 1; w_a <= a; w_d <= d; end
		@(posedge clk) io_we <= 0;
		repeat (20) @(posedge clk);
	end
endtask

task wait_done(input integer n);
	integer t;
	begin
		t = 0;
		while (n_done < n && t < 2000000) begin @(posedge clk); t = t + 1; end
	end
endtask

// ---------------------------------------------------------------- B: loader (CLK_50MHZ)
reg clk50 = 0;
always #10 clk50 = ~clk50;
reg run_ld = 0;
wire l_dclk, l_ncs, l_asdo, l_miso;
wire [1:0] l_dir;
wire l_nint, l_nwait, l_nbusrq, l_nromoe, l_niorqge, l_sdncs;
reg ld_rst = 1;   // held: the loader starts when released (each case = a new configuration)
divgmx_loader #(.WAIT(16'd50)) u_ld (.CLK_50MHZ(clk50 & !ld_rst), .DATA0(l_miso), .ASDO(l_asdo), .DCLK(l_dclk), .NCSO(l_ncs),
	.SD_NCS(l_sdncs), .BUF_DIR(l_dir), .BUS_NINT(l_nint), .BUS_NWAIT(l_nwait), .BUS_NBUSRQ(l_nbusrq),
	.BUS_NROMOE(l_nromoe), .BUS_NIORQGE(l_niorqge));
spi_flash_model u_fm2 (.sck(l_dclk), .ncs(l_ncs), .mosi(l_asdo), .miso(l_miso));

// restart the loader as after a reconfiguration
task ld_case(input [4:0] t1, input [4:0] t2, input integer clocks);
	begin
		ld_rst = 1;
		#100;
		u_ld.st = 0; u_ld.t = 0; u_ld.ru_cfg = 0; u_ld.NCSO = 1; u_ld.DCLK = 0; u_ld.rec = 32'hFFFFFFFF;
		u_ld.u_ru.u_ru.trig1 = t1; u_ld.u_ru.u_ru.trig2 = t2; u_ld.u_ru.u_ru.n_wr = 0;
		u_ld.u_ru.u_ru.wr_addr = 22'h3FFFFF; u_ld.u_ru.u_ru.wr_wdog = 1;
		ld_rst = 0;
		repeat (clocks) @(posedge clk50);
	end
endtask

integer i;
initial begin
	// ---- A
	wait (ld_done);
	check(!ld_ok, "A: no OSD record at start");
	out(16'hFC3B, 8'hE0);
	out(16'hFD3B, 8'hA0);                 // slot 0: ignored
	out(16'hFD3B, 8'hAE);                 // slot 14: ignored
	out(16'hFD3B, 8'h83);                 // no signature: ignored
	out(16'hFC3B, 8'hE1);
	out(16'hFD3B, 8'hA3);                 // other register: ignored
	repeat (2000) @(posedge clk);
	check(n_done == 0 && u_fm.erases4k == 0, "A: wrong writes ignored");
	out(16'hFC3B, 8'hE0);
	out(16'hFD3B, 8'hA5);                 // slot 5, from the next power-on
	wait_done(1);
	check(bt_ok && !reboot, "A: slot 5 saved, no reboot");
	check(u_fm.mem2[0] == 8'h44 && u_fm.mem2[1] == 8'h42 && u_fm.mem2[2] == 8'h05 && u_fm.mem2[3] == 8'hFA,
		"A: record 44 42 05 FA");
	check(u_fm.erases4k == 1 && u_fm.erases == 0, "A: one 4 KB erase, no 64 KB erase");
	out(16'hFD3B, 8'hB3);                 // slot 3 now (the register stays selected)
	wait_done(2);
	repeat (5) @(posedge clk);
	check(bt_ok && reboot, "A: slot 3 saved, reboot");
	check(u_fm.mem2[2] == 8'h03 && u_fm.mem2[3] == 8'hFC, "A: record 44 42 03 FC");
	check(u_fm.mem[0] == 8'hFF && u_fm.errors == 0, "A: OSD record untouched, no flash errors");

	// ---- B: the loader reads the same flash contents (copied into its model)
	for (i = 0; i < 256; i = i + 1) u_fm2.mem2[i] = u_fm.mem2[i];
	ld_case(5'd0, 5'd0, 5000);
	check(u_ld.ru_cfg && u_ld.u_ru.u_ru.wr_addr == (24'h180000 >> 2) && !u_ld.u_ru.u_ru.wr_wdog,
		"B: power-up, record 3: boot #180000, wdog off");
	check(l_dir == 2'b00 && l_nromoe == 0 && l_niorqge == 0 && l_nint && l_nwait && l_nbusrq, "B: bus released");
	ld_case(5'h10, 5'd0, 5000);
	check(u_ld.ru_cfg && u_ld.u_ru.u_ru.wr_addr == (24'h180000 >> 2), "B: after JTAG (nCONFIG): slot 3");
	ld_case(5'h01, 5'd0, 5000);
	check(u_ld.ru_cfg && u_ld.u_ru.u_ru.wr_addr == (24'h180000 >> 2), "B: after a reboot of the card: slot 3");
	ld_case(5'h04, 5'd0, 5000);
	check(u_ld.ru_cfg && u_ld.u_ru.u_ru.wr_addr == (24'h080000 >> 2), "B: slot failed (nSTATUS): slot 1");
	ld_case(5'h08, 5'h04, 5000);
	check(!u_ld.ru_cfg && u_ld.st == 9 && u_ld.u_ru.u_ru.n_wr == 0, "B: two failed loads: stays");
	for (i = 0; i < 256; i = i + 1) u_fm2.mem2[i] = 8'hFF;
	ld_case(5'd0, 5'd0, 5000);
	check(u_ld.ru_cfg && u_ld.u_ru.u_ru.wr_addr == (24'h080000 >> 2), "B: no record: slot 1");
	u_fm2.mem2[0] = 8'h44; u_fm2.mem2[1] = 8'h42; u_fm2.mem2[2] = 8'h0D; u_fm2.mem2[3] = 8'hF2;
	ld_case(5'd0, 5'd0, 5000);
	check(u_ld.ru_cfg && u_ld.u_ru.u_ru.wr_addr == (24'h680000 >> 2), "B: record 13: boot #680000");
	u_fm2.mem2[3] = 8'hF3;
	ld_case(5'd0, 5'd0, 5000);
	check(u_ld.ru_cfg && u_ld.u_ru.u_ru.wr_addr == (24'h080000 >> 2), "B: bad check byte: slot 1");

	if (fails == 0) $display("PASS"); else $display("FAILED: %0d", fails);
	$finish;
end

initial begin #200000000; $display("FAIL: timeout"); $finish; end

endmodule
