# DivGMX ZX video card. Quartus II 13.0sp1 (quartus_sh in PATH: /d/c/13.0sp1/quartus/bin64).
#   make        - full compile: output_files/divgmx_zxvideo.sof + .jic (EPCS64 / W25Q64 via JTAG)
#   make prog   - load the .sof over JTAG (USB-Blaster)
#   make flash  - write the .jic into the flash over JTAG
#   make sim    - iverilog unit tests (sim/run_sim.sh)
PROJECT = divgmx_zxvideo
OUT = output_files

all: $(OUT)/$(PROJECT).jic

$(OUT)/$(PROJECT).sof: $(PROJECT).qsf $(PROJECT).sdc $(shell find rtl -name '*.v')
	quartus_sh --flow compile $(PROJECT)
	@grep -A3 -i "Worst-case setup slack\|Timing requirements not met" $(OUT)/$(PROJECT).sta.rpt | head -20 || true

$(OUT)/$(PROJECT).jic: $(OUT)/$(PROJECT).sof $(PROJECT).cof
	quartus_cpf -c $(PROJECT).cof

prog: $(OUT)/$(PROJECT).sof
	quartus_pgm -m JTAG -o "p;$(OUT)/$(PROJECT).sof"

flash: $(OUT)/$(PROJECT).jic
	quartus_pgm -m JTAG -o "pvi;$(OUT)/$(PROJECT).jic"

sim:
	sh sim/run_sim.sh

clean:
	rm -rf db incremental_db $(OUT) greybox_tmp *.qws

.PHONY: all prog flash sim clean
