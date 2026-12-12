#!/bin/sh
# iverilog tests (msys2 ucrt64 iverilog). Usage: sh sim/run_sim.sh [f0|f1|all]   (from src/; default all)
#   f0: unit tests (video timing, TMDS, probe), ~1.5 min
#   f1: system test: Pentagon host model -> zx_core -> out/f1.ppm + out/f1.png, several minutes
set -e
cd "$(dirname "$0")"
IV=/c/msys64/ucrt64/bin
WHAT=${1:-all}
mkdir -p out
if [ "$WHAT" = f0 ] || [ "$WHAT" = all ]; then
	$IV/iverilog -g2005 -DSIM -o out/tb_f0.vvp tb_f0.v \
		../rtl/video/video_timing.v ../rtl/hdmi/tmds_encoder.v ../rtl/bus/zxbus_probe.v
	$IV/vvp -n out/tb_f0.vvp | tee out/tb_f0.log
	grep -q '^PASS' out/tb_f0.log
fi
if [ "$WHAT" = f1 ] || [ "$WHAT" = all ]; then
	$IV/iverilog -g2005 -DSIM -o out/tb_f1.vvp tb_f1.v ../rtl/zx_core.v ../rtl/bus/zx_host.v \
		../rtl/bus/zx_sniff.v ../rtl/video/zx_vram.v ../rtl/video/zx_render.v ../rtl/video/line_buf.v \
		../rtl/video/video_timing.v ../rtl/video/test_pattern.v
	$IV/vvp -n out/tb_f1.vvp | tee out/tb_f1.log
	powershell -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w ppm2png.ps1)" "$(cygpath -w out/f1.ppm)" "$(cygpath -w out/f1.png)" || true
	grep -q '^PASS' out/tb_f1.log
fi
