#!/bin/sh
# iverilog unit tests (msys2 ucrt64 iverilog). Usage: sh sim/run_sim.sh   (from src/)
set -e
cd "$(dirname "$0")"
IV=/c/msys64/ucrt64/bin
mkdir -p out
PATH="$IV:$PATH" iverilog -g2005 -DSIM -o out/tb_f0.vvp tb_f0.v \
	../rtl/video/video_timing.v ../rtl/hdmi/tmds_encoder.v ../rtl/bus/zxbus_probe.v
PATH="$IV:$PATH" vvp -n out/tb_f0.vvp | tee out/tb_f0.log
grep -q '^PASS' out/tb_f0.log
