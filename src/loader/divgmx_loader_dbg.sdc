# DivGMX loader: timing constraints
create_clock -period 20.000 -name CLK_50MHZ [get_ports {CLK_50MHZ}]
create_generated_clock -name clk_ld -source [get_ports {CLK_50MHZ}] -divide_by 4 [get_registers {u_ld|div[1]}]
derive_clock_uncertainty
set_false_path -from [get_ports {DATA0}]
set_false_path -to [get_ports {BUF_DIR[*] BUS_N* NCSO ASDO DCLK SD_NCS}]
derive_pll_clocks
set_false_path -to [get_registers {d[*]}]
set_false_path -to [get_ports {TMDS[*]}]
