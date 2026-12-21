# DivGMX ZX video card: timing constraints
create_clock -period 20.000 -name CLK_50MHZ [get_ports {CLK_50MHZ}]
derive_pll_clocks
# remote update block clock (rtl/boot/ru_block.v): CLK_50MHZ / 4, only the reboot level crosses into it
create_generated_clock -name clk_ru -source [get_ports {CLK_50MHZ}] -divide_by 4 [get_registers {ru_div[1]}]
set_false_path -to [get_registers {reboot_s[0]}]
derive_clock_uncertainty

# ZX bus inputs are asynchronous: they are sampled by 2-3 FF synchronisers in clk_sys
set_false_path -from [get_ports {BUS_* BUF_*}]

# clk_sys -> clk_pix through 2-3 FF synchronisers (lock, genlock toggle)
set_false_path -to [get_registers {*u_core|sync_s[0] *u_core|lock_s[0] *u_core|full_s[0]}]
# clk_pix -> clk_sys: the 16C 1024x768 line request toggle (the line number is set long before)
set_false_path -to [get_registers {*u_core|u_full|tg_s[0]}]

# HDMI clocks through the clock control blocks: 27 / 135 MHz (720x576) or 54 / 270 MHz (1024x768), never both:
# no paths between the two sets (clk[3] = 54 MHz is also the SDRAM clock, which has no paths to the HDMI side)
set_clock_groups -exclusive \
	-group [get_clocks {u_pll|u_pll|auto_generated|pll1|clk[0] u_pll|u_pll|auto_generated|pll1|clk[1]}] \
	-group [get_clocks {u_pll|u_pll|auto_generated|pll1|clk[3] u_pll|u_pll|auto_generated|pll1|clk[4]}]

# outputs that never toggle (released bus lines, idle flash / SD / audio)
set_false_path -to [get_ports {BUF_DIR[*] BUS_N* BUS_D[*] NCSO ASDO DCLK SD_NCS OUT_L OUT_R I2C_*}]

# SDRAM at 54 MHz: DRAM_CLK = clk_sdr through DDIO; commands / data out on the falling edge, read data in on a
# rising edge (MT48LC32M8A2-75, CL2: tAC 6 ns, tOH 2.7 ns, tIS 1.5 ns, tIH 0.8 ns)
create_generated_clock -name DRAM_CLK_OUT -source [get_pins {u_pll|u_pll|auto_generated|pll1|clk[3]}] [get_ports {DRAM_CLK}]
set_output_delay -clock DRAM_CLK_OUT -max 1.5 [get_ports {DRAM_A[*] DRAM_BA[*] DRAM_NRAS DRAM_NCAS DRAM_NWE DRAM_DQM DRAM_DQ[*]}]
set_output_delay -clock DRAM_CLK_OUT -min -0.8 [get_ports {DRAM_A[*] DRAM_BA[*] DRAM_NRAS DRAM_NCAS DRAM_NWE DRAM_DQM DRAM_DQ[*]}]
set_input_delay -clock DRAM_CLK_OUT -max 6.5 [get_ports {DRAM_DQ[*]}]
set_input_delay -clock DRAM_CLK_OUT -min 2.7 [get_ports {DRAM_DQ[*]}]
# read data: launched by the SDRAM edge T1 after the READ taken at T0 (CL2), captured at the next rising edge (P3)

# the Ф0 test picture is shown only without a host, so never at 54 MHz (16C 1024x768 needs the host)
set_false_path -from [get_clocks {u_pll|u_pll|auto_generated|pll1|clk[3]}] -to [get_registers {*u_core|test_pattern:u_pattern|*}]
