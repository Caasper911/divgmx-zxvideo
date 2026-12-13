// PLL: 50 MHz -> 27 MHz (pixel, 720x576p), 135 MHz (TMDS DDR, 5 x pixel), 108 MHz (system / bus sampling),
// 54 MHz (SDRAM, and the pixel clock of 16C 1024x768), 270 MHz (TMDS DDR of 1024x768).
// All come from one VCO (1080 MHz), so they are phase related.
module pll (
	input  wire clk50,
	output wire clk_pix,   // 27 MHz
	output wire clk_tmds,  // 135 MHz
	output wire clk_sys,   // 108 MHz
	output wire clk_sdr,   // 54 MHz
	output wire clk_tmds2, // 270 MHz
	output wire locked
);

wire [4:0] clk;
assign clk_pix  = clk[0];
assign clk_tmds = clk[1];
assign clk_sys  = clk[2];
assign clk_sdr  = clk[3];
assign clk_tmds2 = clk[4];

altpll #(
	.bandwidth_type          ("AUTO"),
	.clk0_divide_by          (50),
	.clk0_duty_cycle         (50),
	.clk0_multiply_by        (27),
	.clk0_phase_shift        ("0"),
	.clk1_divide_by          (10),
	.clk1_duty_cycle         (50),
	.clk1_multiply_by        (27),
	.clk1_phase_shift        ("0"),
	.clk2_divide_by          (25),
	.clk2_duty_cycle         (50),
	.clk2_multiply_by        (54),
	.clk2_phase_shift        ("0"),
	.clk3_divide_by          (25),
	.clk3_duty_cycle         (50),
	.clk3_multiply_by        (27),
	.clk3_phase_shift        ("0"),
	.clk4_divide_by          (5),
	.clk4_duty_cycle         (50),
	.clk4_multiply_by        (27),
	.clk4_phase_shift        ("0"),
	.compensate_clock        ("CLK0"),
	.inclk0_input_frequency  (20000),
	.intended_device_family  ("Cyclone IV E"),
	.lpm_hint                ("CBX_MODULE_PREFIX=pll"),
	.lpm_type                ("altpll"),
	.operation_mode          ("NORMAL"),
	.pll_type                ("AUTO"),
	.port_activeclock        ("PORT_UNUSED"),
	.port_areset             ("PORT_UNUSED"),
	.port_clkbad0            ("PORT_UNUSED"),
	.port_clkbad1            ("PORT_UNUSED"),
	.port_clkloss            ("PORT_UNUSED"),
	.port_clkswitch          ("PORT_UNUSED"),
	.port_configupdate       ("PORT_UNUSED"),
	.port_fbin               ("PORT_UNUSED"),
	.port_inclk0             ("PORT_USED"),
	.port_inclk1             ("PORT_UNUSED"),
	.port_locked             ("PORT_USED"),
	.port_pfdena             ("PORT_UNUSED"),
	.port_phasecounterselect ("PORT_UNUSED"),
	.port_phasedone          ("PORT_UNUSED"),
	.port_phasestep          ("PORT_UNUSED"),
	.port_phaseupdown        ("PORT_UNUSED"),
	.port_pllena             ("PORT_UNUSED"),
	.port_scanaclr           ("PORT_UNUSED"),
	.port_scanclk            ("PORT_UNUSED"),
	.port_scanclkena         ("PORT_UNUSED"),
	.port_scandata           ("PORT_UNUSED"),
	.port_scandataout        ("PORT_UNUSED"),
	.port_scandone           ("PORT_UNUSED"),
	.port_scanread           ("PORT_UNUSED"),
	.port_scanwrite          ("PORT_UNUSED"),
	.port_clk0               ("PORT_USED"),
	.port_clk1               ("PORT_USED"),
	.port_clk2               ("PORT_USED"),
	.port_clk3               ("PORT_USED"),
	.port_clk4               ("PORT_USED"),
	.port_clk5               ("PORT_UNUSED"),
	.port_clkena0            ("PORT_UNUSED"),
	.port_clkena1            ("PORT_UNUSED"),
	.port_clkena2            ("PORT_UNUSED"),
	.port_clkena3            ("PORT_UNUSED"),
	.port_clkena4            ("PORT_UNUSED"),
	.port_clkena5            ("PORT_UNUSED"),
	.port_extclk0            ("PORT_UNUSED"),
	.port_extclk1            ("PORT_UNUSED"),
	.port_extclk2            ("PORT_UNUSED"),
	.port_extclk3            ("PORT_UNUSED"),
	.self_reset_on_loss_lock ("OFF"),
	.width_clock             (5)
) u_pll (
	.inclk  ({1'b0, clk50}),
	.clk    (clk),
	.locked (locked)
);

endmodule
