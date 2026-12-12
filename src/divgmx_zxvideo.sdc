# DivGMX ZX video card: timing constraints
create_clock -period 20.000 -name CLK_50MHZ [get_ports {CLK_50MHZ}]
derive_pll_clocks
derive_clock_uncertainty

# ZX bus inputs are asynchronous: they are sampled by 2-3 FF synchronisers in clk_sys
set_false_path -from [get_ports {BUS_* BUF_*}]

# clk_sys -> clk_pix through 2-3 FF synchronisers (lock, genlock toggle)
set_false_path -to [get_registers {*u_core|sync_s[0] *u_core|lock_s[0]}]

# outputs that never toggle in Ф0 (passive bus levels, idle SDRAM / flash)
set_false_path -to [get_ports {BUF_DIR[*] BUS_N* NCSO ASDO DCLK SD_NCS OUT_L OUT_R DRAM_* I2C_*}]
