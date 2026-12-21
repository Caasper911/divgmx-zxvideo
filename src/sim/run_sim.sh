#!/bin/sh
# iverilog tests (msys2 ucrt64 iverilog). Usage: sh sim/run_sim.sh [f0|boot|f1|all]   (from src/; default all)
#   f0: unit tests (video timing, TMDS, probe), ~1.5 min
#   boot: bitstream switch (boot_port + osd_flash boot record + loader with an altremote_update stand-in), seconds
#   f1: system test: Pentagon host model + SDRAM + SPI flash models -> zx_core, modes 0 1 2 6 16, 100 (OSD), 200 (gigascreen / noflic), 300 (ULA+), 400 / 401 / 402 (512x192 colour / mono / multicolour), 405 / 406 / 407 (512x384 on 720x576 colour / mono / multicolour), 500 (multicolour 8x1), 501 (FlashColor), 600 / 601 (384x304 / with multicolour), 700..704 (1024x768: 16C, 512 colour, 512 multicolour, 512x384 colour / mono), 705 / 706 (Layer 2 on 1024x768 over the standard screen (ZX) / 16C), 707 / 708 / 709 (1024x768: standard screen (ZX), Timex hicolour / hires (All)), 800 (Next Layer 2)
#       -> out/f1_m<N>.png, a few minutes
set -e
cd "$(dirname "$0")"
IV=${IV:-$(dirname "$(command -v iverilog 2>/dev/null || echo /c/msys64/ucrt64/bin/iverilog)")}
WHAT=${1:-all}
mkdir -p out
if [ "$WHAT" = f0 ] || [ "$WHAT" = all ]; then
	$IV/iverilog -g2005 -DSIM -o out/tb_f0.vvp tb_f0.v \
		../rtl/video/video_timing.v ../rtl/hdmi/tmds_encoder.v ../rtl/bus/zxbus_probe.v
	$IV/vvp -n out/tb_f0.vvp | tee out/tb_f0.log
	grep -q '^PASS' out/tb_f0.log
fi
if [ "$WHAT" = boot ] || [ "$WHAT" = all ]; then
	$IV/iverilog -g2005 -DSIM -o out/tb_boot.vvp tb_boot.v altremote_update_stub.v spi_flash_model.v \
		../rtl/boot/boot_port.v ../rtl/boot/ru_block.v ../rtl/boot/divgmx_loader.v ../rtl/osd/osd_flash.v
	$IV/vvp -n out/tb_boot.vvp | tee out/tb_boot.log
	grep -q '^PASS' out/tb_boot.log
fi
if [ "$WHAT" = f1 ] || [ "$WHAT" = all ]; then
	$IV/iverilog -g2005 -DSIM -o out/tb_f1.vvp tb_f1.v sdram_model.v ../rtl/zx_core.v ../rtl/bus/zx_host.v \
		../rtl/bus/zx_sniff.v ../rtl/video/zx_vram.v ../rtl/video/zx_render.v ../rtl/video/fmix.v ../rtl/video/line_buf.v ../rtl/video/zx_palette.v ../rtl/video/zx_ulapal.v \
		../rtl/video/video_timing.v ../rtl/video/video_timing_xga.v ../rtl/video/full1024.v ../rtl/video/layer2.v ../rtl/video/test_pattern.v ../rtl/sdram/sdram_ctrl.v ../rtl/sdram/sdram_port.v \
		spi_flash_model.v ../rtl/osd/osd_menu.v ../rtl/osd/osd_flash.v ../rtl/osd/osd_draw.v ../rtl/osd/osd_rom.v ../rtl/boot/boot_port.v
	# the screen modes in parallel (~2 min each)
	for m in 0 1 2 6 16 100 200 201 202 300 400 401 402 405 406 407 500 501 600 601 700 701 702 703 704 705 706 707 708 709 800; do
		$IV/vvp -n out/tb_f1.vvp +mode=$m > out/tb_f1_m$m.log 2>&1 &
	done
	wait
	ok=1
	for m in 0 1 2 6 16 100 200 201 202 300 400 401 402 405 406 407 500 501 600 601 700 701 702 703 704 705 706 707 708 709 800; do
		echo "== mode $m"; grep -v '^genlock\|^host' out/tb_f1_m$m.log
		grep -q '^PASS' out/tb_f1_m$m.log || ok=0
		for p in out/f1_m$m.ppm out/f1_m${m}a.ppm out/f1_m${m}b.ppm; do [ -f $p ] && powershell -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w ppm2png.ps1)" \
			"$(cygpath -w $p)" "$(cygpath -w ${p%.ppm}.png)" || true; done
	done
	[ $ok = 1 ]
fi
