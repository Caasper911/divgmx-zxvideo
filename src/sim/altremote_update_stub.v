// altremote_update stand-in for the loader test (no simulation model in Quartus 13.0): read_param / write_param
// make busy for BUSY clocks; reads of param 7 (trigger source) give trig[read_source]; writes are logged
// (wr_wdog / wr_addr hold the last written values, n_wr counts them); reconfig is seen by the test bench.
`timescale 1ns/1ps
module altremote_update #(
	parameter intended_device_family = "Cyclone IV E",
	parameter operation_mode = "remote",
	parameter check_app_pof = "false",
	parameter in_data_width = 22,
	parameter out_data_width = 29,
	parameter lpm_type = "altremote_update"
) (
	input  wire                      clock,
	input  wire                      reset,
	input  wire [2:0]                param,
	input  wire [1:0]                read_source,
	input  wire                      read_param,
	input  wire                      write_param,
	input  wire [in_data_width-1:0]  data_in,
	output reg  [out_data_width-1:0] data_out = 0,
	output wire                      busy,
	input  wire                      reconfig,
	input  wire                      reset_timer
);

parameter BUSY = 50;
reg [4:0] trig1 = 5'd0, trig2 = 5'd0;
reg [21:0] wr_addr = 22'h3FFFFF;
reg wr_wdog = 1'b1;
integer n_wr = 0, n_rd = 0;
integer cnt = 0;
reg [2:0] p;
reg [1:0] s;
assign busy = (cnt != 0);
always @(posedge clock) begin
	if (cnt != 0) begin
		cnt <= cnt - 1;
		if (cnt == 1) data_out <= (p == 3'b111) ? (s == 2'd1 ? trig1 : s == 2'd2 ? trig2 : 5'd0) : 0;
	end else if (read_param || write_param) begin
		cnt <= BUSY; p <= param; s <= read_source;
		if (read_param) n_rd <= n_rd + 1;
		if (write_param) begin
			n_wr <= n_wr + 1;
			if (param == 3'b100) wr_addr <= data_in;
			if (param == 3'b011) wr_wdog <= data_in[0];
		end
	end
end

endmodule
