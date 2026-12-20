// Remote update block of the Cyclone IV E (altremote_update, operation_mode "remote"), clk below 20 MHz.
// Factory (loader in bank 0): read a parameter (rd one clock: param, source -> dout when busy is low again),
// write one (wr one clock: param, din), reconfig = load the boot address written last. Application (the card):
// reconfig = back to the factory configuration (the boot address can be written only by the factory).
// Quartus 13.0 widths: din 22 bits (a boot address goes in as address[23:2]), dout 29 bits (trigger source in [4:0]).
// Params: 3'b111 trigger source (source 1 = the previous configuration, 2 = the one before it; bit 1 watchdog,
// 2 nSTATUS, 3 CRC, 4 nCONFIG / JTAG, 0 = power-up), 3'b100 boot address, 3'b011 watchdog enable, 3'b010 timeout.
module ru_block (
	input  wire        clk,
	input  wire [2:0]  param,
	input  wire [1:0]  source,
	input  wire        rd,
	input  wire        wr,
	input  wire [21:0] din,
	output wire [28:0] dout,
	output wire        busy,
	input  wire        reconfig
);

altremote_update #(
	.intended_device_family("Cyclone IV E"),
	.operation_mode("remote"),
	.check_app_pof("false"),
	.in_data_width(22),
	.out_data_width(29),
	.lpm_type("altremote_update")
) u_ru (
	.clock(clk), .reset(1'b0), .param(param), .read_source(source), .read_param(rd), .write_param(wr),
	.data_in(din), .data_out(dout), .busy(busy), .reconfig(reconfig), .reset_timer(1'b0)
);

endmodule
