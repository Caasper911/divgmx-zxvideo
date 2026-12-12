// Ф0 bus diagnostics: counts BUS_CLK rising edges between falling edges of /INT (Pentagon 3.5 MHz: 71680),
// and reports whether CLK and /INT are alive. Runs in clk_sys (108 MHz, >= 7 samples per 14 MHz CLK period).
// Result for another clock domain: clk_count is held stable for a whole frame and upd toggles after each change.
module zxbus_probe #(
	parameter ALIVE_BITS = 23          // ~78 ms at 108 MHz without an edge = dead
) (
	input  wire        clk,
	input  wire        bus_clk,        // async
	input  wire        bus_nint,       // async
	output reg  [19:0] clk_count = 20'd0,
	output reg         upd = 1'b0,
	output reg         int_tick = 1'b0, // toggles on every INT
	output wire        clk_alive,
	output wire        int_alive
);

reg [2:0] clk_s = 3'b000;
reg [2:0] int_s = 3'b111;
always @(posedge clk) begin
	clk_s <= {clk_s[1:0], bus_clk};
	int_s <= {int_s[1:0], bus_nint};
end
wire clk_rise = (clk_s[2:1] == 2'b01);
wire int_fall = (int_s[2:1] == 2'b10);

reg [19:0] cnt = 20'd0;
reg [ALIVE_BITS-1:0] clk_idle = {ALIVE_BITS{1'b1}};
reg [ALIVE_BITS-1:0] int_idle = {ALIVE_BITS{1'b1}};

assign clk_alive = ~clk_idle[ALIVE_BITS-1];
assign int_alive = ~int_idle[ALIVE_BITS-1];

always @(posedge clk) begin
	if (clk_rise)
		clk_idle <= 0;
	else if (!clk_idle[ALIVE_BITS-1])
		clk_idle <= clk_idle + 1'b1;

	if (int_fall) begin
		int_idle <= 0;
		int_tick <= ~int_tick;
		clk_count <= cnt + clk_rise;
		upd <= ~upd;
		cnt <= 20'd0;
	end else begin
		if (!int_idle[ALIVE_BITS-1])
			int_idle <= int_idle + 1'b1;
		if (clk_rise && cnt != 20'hFFFFF)
			cnt <= cnt + 20'd1;
	end
end

endmodule
