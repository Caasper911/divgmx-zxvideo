# DivGMX ZX video card: timing constraints
create_clock -period 20.000 -name CLK_50MHZ [get_ports {CLK_50MHZ}]
derive_pll_clocks
derive_clock_uncertainty

# ZX bus inputs are asynchronous: they are sampled by 2-3 FF synchronisers in clk_sys
set_false_path -from [get_ports {BUS_* BUF_*}]

# clk_sys -> clk_pix through 2-3 FF synchronisers (lock, genlock toggle)
set_false_path -to [get_registers {*u_core|sync_s[0] *u_core|lock_s[0]}]

# outputs that never toggle (passive bus levels, idle flash / SD / audio)
set_false_path -to [get_ports {BUF_DIR[*] BUS_N* BUS_D[*] NCSO ASDO DCLK SD_NCS OUT_L OUT_R I2C_*}]

# SDRAM at 54 MHz: DRAM_CLK = clk_sdr through DDIO; commands / data out on the falling edge, read data in on a
# rising edge (MT48LC32M8A2-75, CL2: tAC 6 ns, tOH 2.7 ns, tIS 1.5 ns, tIH 0.8 ns)
create_generated_clock -name DRAM_CLK_OUT -source [get_pins {u_pll|u_pll|auto_generated|pll1|clk[3]}] [get_ports {DRAM_CLK}]
set_output_delay -clock DRAM_CLK_OUT -max 1.5 [get_ports {DRAM_A[*] DRAM_BA[*] DRAM_NRAS DRAM_NCAS DRAM_NWE DRAM_DQM DRAM_DQ[*]}]
set_output_delay -clock DRAM_CLK_OUT -min -0.8 [get_ports {DRAM_A[*] DRAM_BA[*] DRAM_NRAS DRAM_NCAS DRAM_NWE DRAM_DQM DRAM_DQ[*]}]
set_input_delay -clock DRAM_CLK_OUT -max 6.5 [get_ports {DRAM_DQ[*]}]
set_input_delay -clock DRAM_CLK_OUT -min 2.7 [get_ports {DRAM_DQ[*]}]
# read data: launched by the SDRAM edge T1 after the READ taken at T0 (CL2), captured at the next rising edge (P3)
