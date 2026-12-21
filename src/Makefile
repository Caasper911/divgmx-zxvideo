# DivGMX ZX video card. Quartus II 13.0sp1 (quartus_sh in PATH).
#   make        - full compile: output_files/divgmx_zxvideo.sof + .jic (EPCS64 / W25Q64 via JTAG)
#   make prog   - load the .sof over JTAG (USB-Blaster)
#   make flash  - write the .jic into the flash over JTAG
#   make sim    - iverilog unit tests (sim/run_sim.sh)
#   make kit    - ../build/divgmx_zxvideo/ + .zip: .sof / .jic + flash.bat (quartus_pgm) to flash on another Windows PC
#   make loader - loader/output_files/divgmx_loader.sof: the factory image of bank 0 (remote update, rtl/boot)
#   make multi  - output_files/multi/divgmx_multi.jic: loader + slot 1 = the card + slot 2 = the card with the
#                 BOOT_MARK=2 test mark (revision divgmx_zxvideo_m2, made from the .qsf)
#   make multi-kit - ../build/divgmx_multi/ + .zip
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

LOADER = loader/output_files/divgmx_loader.sof
loader: $(LOADER)
$(LOADER): loader/divgmx_loader.qsf loader/divgmx_loader.sdc rtl/boot/divgmx_loader.v rtl/boot/ru_block.v
	cd loader && quartus_sh --flow compile divgmx_loader

# debug loader: its values on the HDMI, 4 s before every reconfiguration (rtl/boot/divgmx_loader_dbg.v)
loader-dbg: loader/output_dbg/divgmx_loader_dbg.sof
loader/output_dbg/divgmx_loader_dbg.sof: loader/divgmx_loader_dbg.qsf loader/divgmx_loader_dbg.sdc $(wildcard rtl/boot/*.v)
	cd loader && quartus_sh --flow compile divgmx_loader -c divgmx_loader_dbg
multi-dbg: loader/output_dbg/divgmx_loader_dbg.sof $(OUT)/$(PROJECT).sof $(M2) tools/mkmulti.py
	python tools/mkmulti.py $(OUT)/multi_dbg/divgmx_multi_dbg.jic $< 1=$(OUT)/$(PROJECT).sof 2=$(M2)

# the card with BOOT_MARK=2 (two white squares in the corner): the second slot of the multi-bitstream test
M2 = output_m2/$(PROJECT)_m2.sof
$(PROJECT)_m2.qsf: $(PROJECT).qsf
	sed -e 's/^set_global_assignment -name PROJECT_OUTPUT_DIRECTORY .*/set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_m2/' \
	    -e 's/^set_global_assignment -name VERILOG_MACRO "QUARTUS=1"/&\nset_global_assignment -name VERILOG_MACRO "BOOT_MARK=2"/' $< > $@
$(M2): $(PROJECT)_m2.qsf $(PROJECT).sdc $(shell find rtl -name '*.v')
	quartus_sh --flow compile $(PROJECT) -c $(PROJECT)_m2

MULTI = $(OUT)/multi/divgmx_multi.jic
multi: $(MULTI)
$(MULTI): $(LOADER) $(OUT)/$(PROJECT).sof $(M2) tools/mkmulti.py
	python tools/mkmulti.py $@ $(LOADER) 1=$(OUT)/$(PROJECT).sof 2=$(M2)

MKIT = ../build/divgmx_multi
multi-kit: $(MULTI)
	rm -rf $(MKIT) $(MKIT).zip
	mkdir -p $(MKIT)
	cp $(MULTI) $(MKIT)/
	cp $(OUT)/multi/divgmx_multi.map $(MKIT)/
	cp soft/switch/switch.tap soft/ramtest/ramtest.tap $(MKIT)/
	python tools/crlf.py tools/multi_flash.bat $(MKIT)/flash.bat
	python tools/crlf.py tools/multi_readme.txt $(MKIT)/README.txt
	git log -1 --format='%h %cd' --date=short > $(MKIT)/VERSION.txt
	cd ../build && python -c "import shutil; shutil.make_archive('divgmx_multi', 'zip', '.', 'divgmx_multi')"
	@echo "$(MKIT).zip: copy it to the other PC, unpack, run flash.bat"

prog: $(OUT)/$(PROJECT).sof
	quartus_pgm -c USB-Blaster -m JTAG -o "p;$(OUT)/$(PROJECT).sof"

flash: $(OUT)/$(PROJECT).jic
	quartus_pgm -c USB-Blaster -m JTAG -o "pvi;$(OUT)/$(PROJECT).jic"

sim:
	sh sim/run_sim.sh

clean:
	rm -rf db incremental_db $(OUT) output_m2 $(PROJECT)_m2.qsf greybox_tmp *.qws
	cd loader && rm -rf db incremental_db output_files greybox_tmp *.qws

KIT = ../build/divgmx_zxvideo
CHECK ?= tools/check_f4.txt

kit: $(OUT)/$(PROJECT).jic
	rm -rf $(KIT)/* $(KIT).zip
	mkdir -p $(KIT)
	cp $(OUT)/$(PROJECT).sof $(OUT)/$(PROJECT).jic $(KIT)/
	mkdir -p $(KIT)/soft && cp soft/*/*.tap soft/*/*.sna $(KIT)/soft/
	python tools/crlf.py tools/flash.bat $(KIT)/flash.bat
	python tools/crlf.py tools/kit_readme.txt $(KIT)/README.txt
	python tools/crlf.py $(CHECK) $(KIT)/CHECK.txt
	git log -1 --format='%h %cd' --date=short > $(KIT)/VERSION.txt
	cd ../build && python -c "import shutil; shutil.make_archive('divgmx_zxvideo', 'zip', '.', 'divgmx_zxvideo')"
	@echo "$(KIT).zip: copy it to the other PC, unpack, run flash.bat"

.PHONY: all prog flash sim kit clean loader multi multi-kit loader-dbg multi-dbg
