# DivGMX ZX video card. Quartus II 13.0sp1 (quartus_sh in PATH: /d/c/13.0sp1/quartus/bin64).
#   make        - full compile: output_files/divgmx_zxvideo.sof + .jic (EPCS64 / W25Q64 via JTAG)
#   make prog   - load the .sof over JTAG (USB-Blaster)
#   make flash  - write the .jic into the flash over JTAG
#   make sim    - iverilog unit tests (sim/run_sim.sh)
#   make kit    - ../build/divgmx_zxvideo/ + .zip: SVF files + flash.bat (openocd) to flash on another Windows PC
PROJECT = divgmx_zxvideo

ifneq ($(filter MINGW% MSYS%,$(shell uname -s)),)
# msys make passes no LOCALAPPDATA / USERPROFILE / TMP to Windows programs: the python of the Python install
# manager then installs a runtime into the current dir, Quartus has no temp dir
export LOCALAPPDATA := $(shell cygpath -w -F 0x1c)
export USERPROFILE := $(shell cygpath -w -F 0x28)
export TMP := $(shell cygpath -w /tmp)
export TEMP := $(TMP)
endif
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

KIT = ../build/divgmx_zxvideo
SVF_OPT = -c -q 6.0MHz -g 3.3 -n p

kit: $(OUT)/$(PROJECT).jic
	rm -rf $(KIT) $(KIT).zip
	mkdir -p $(KIT)
	quartus_cpf $(SVF_OPT) $(OUT)/$(PROJECT).sof $(KIT)/$(PROJECT)_load.svf
	quartus_cpf $(SVF_OPT) $(OUT)/$(PROJECT).jic $(KIT)/$(PROJECT)_flash.svf
	cp $(OUT)/$(PROJECT).sof $(OUT)/$(PROJECT).jic $(KIT)/
	python tools/crlf.py tools/ocd.cfg $(KIT)/ocd.cfg
	python tools/crlf.py tools/flash.bat $(KIT)/flash.bat
	python tools/crlf.py tools/kit_readme.txt $(KIT)/README.txt
	python tools/crlf.py tools/check_f0.txt $(KIT)/CHECK.txt
	git log -1 --format='%h %cd' --date=short > $(KIT)/VERSION.txt
	cd ../build && python -c "import shutil; shutil.make_archive('divgmx_zxvideo', 'zip', '.', 'divgmx_zxvideo')"
	@echo "$(KIT).zip: copy it to the other PC, unpack, run flash.bat"

.PHONY: all prog flash sim kit clean
