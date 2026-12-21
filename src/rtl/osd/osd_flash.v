// Settings in the configuration flash (W25Q64, EPCS64 compatible), clk_sys. SPI mode 0 at clk / (2 * DIV);
// the pins are the AS configuration pins (DCLK, nCSO, ASDO, DATA0), regular I/O after configuration.
// Record at ADDR (the last 64 KB sector, far above the bitstream): 5A 57 s[7:0] s[15:8] s[23:16] s[31:24] chk,
// chk = s0 ^ s1 ^ s2 ^ s3 ^ A5; the old record 5A 56 s0 s1 s2 chk (chk = s0 ^ s1 ^ s2 ^ A5) loads with s3 = 0.
// Values out of range count as no record.
//   load (once, START_MS after power-up): 03 + address, 7 bytes -> ld_done, ld_ok, ld_set
//   save (sv_start): 06; D8 + address (64 KB erase); 05 until WIP = 0; 06; 02 + address + 7 bytes; 05 until
//   WIP = 0; read back and compare -> sv_done, sv_ok (timeout TIMEOUT_MS on any wait: not ok)
// Boot record at BADDR (a 4 KB sector of its own 64 KB block, read by the loader in bank 0, see rtl/boot):
// 44 42 slot ~slot; bt_start (any time, kept until the flash is free) saves it as above with a 4 KB erase (20)
// -> bt_done, bt_ok
module osd_flash #(
	parameter MS         = 108000,
	parameter START_MS   = 10,
	parameter TIMEOUT_MS = 4000,
	parameter DIV        = 4,
	parameter [23:0] ADDR = 24'h7F0000,
	parameter [23:0] BADDR = 24'h7E0000
) (
	input  wire        clk,
	output reg         ld_done = 1'b0,
	output reg         ld_ok = 1'b0,
	output reg  [31:0] ld_set = 32'd0,
	input  wire        sv_start,
	input  wire [31:0] sv_set,
	output wire        sv_busy,
	output reg         sv_done = 1'b0,
	output reg         sv_ok = 1'b0,
	input  wire        bt_start,
	input  wire [3:0]  bt_slot,
	output reg         bt_done = 1'b0,
	output reg         bt_ok = 1'b0,
	// SPI
	output reg         spi_clk = 1'b0,
	output reg         spi_ncs = 1'b1,
	output reg         spi_mosi = 1'b0,
	input  wire        spi_miso
);

// ---------------------------------------------------------------- 1 ms tick
reg [16:0] ms_cnt = 17'd0;
reg ms = 1'b0;
always @(posedge clk) begin
	ms <= (ms_cnt == MS - 1);
	ms_cnt <= (ms_cnt == MS - 1) ? 17'd0 : ms_cnt + 17'd1;
end

// ---------------------------------------------------------------- byte shifter
reg x_go = 1'b0;
reg [7:0] x_tx = 8'd0;
reg [7:0] x_sh = 8'd0;
reg [3:0] x_bit = 4'd0;
reg [3:0] x_div = 4'd0;
reg x_busy = 1'b0;
always @(posedge clk) begin
	if (x_go) begin
		x_busy <= 1'b1;
		x_sh <= x_tx;
		x_bit <= 4'd0;
		x_div <= 4'd0;
		spi_mosi <= x_tx[7];
		spi_clk <= 1'b0;
	end else if (x_busy) begin
		x_div <= x_div + 4'd1;
		if (x_div == DIV - 1) begin
			x_div <= 4'd0;
			if (!spi_clk) begin
				spi_clk <= 1'b1;                       // the flash samples MOSI; MISO is valid since the fall
				x_sh <= {x_sh[6:0], spi_miso};
			end else begin
				spi_clk <= 1'b0;
				spi_mosi <= x_sh[7];
				x_bit <= x_bit + 4'd1;
				if (x_bit == 4'd7) x_busy <= 1'b0;
			end
		end
	end
end

// ---------------------------------------------------------------- sequencer
localparam S_WAIT = 0, S_IDLE = 1, S_LOAD = 2, S_WREN1 = 3, S_ERASE = 4, S_POLL1 = 5, S_WREN2 = 6, S_PROG = 7,
	S_POLL2 = 8, S_VERIFY = 9, S_GAP = 10, S_LDONE = 11, S_VDONE = 12;

reg [3:0] st = S_WAIT, st_next = S_IDLE;
reg [3:0] n = 4'd0;              // byte number in the CS frame
reg [12:0] t_ms = 13'd0;
reg [7:0] rx0 = 8'd0, rx1 = 8'd0, rx2 = 8'd0, rx3 = 8'd0, rx4 = 8'd0, rx5 = 8'd0, rx6 = 8'd0;
reg saving = 1'b0;
reg [31:0] sset = 32'd0;
reg [3:0] gap = 4'd0;
reg [3:0] last = 4'd0;
reg [7:0] cmd = 8'd0;
reg poll = 1'b0;                 // status polling frame: 05, then reads until WIP = 0
reg started = 1'b0;
reg boot = 1'b0;                 // the operation is the boot record
reg bt_pend = 1'b0;
reg [3:0] bslot = 4'd1;
assign sv_busy = saving;
wire [23:0] faddr = boot ? BADDR : ADDR;
wire [7:0] b2 = {4'd0, bslot}, b3 = ~b2;
wire bsame = rx0 == 8'h44 && rx1 == 8'h42 && rx2 == b2 && rx3 == b3;
wire [3:0] rec_last = boot ? 4'd7 : 4'd10;

// the record of the settings being saved
wire [7:0] w2 = sset[7:0], w3 = sset[15:8], w4 = sset[23:16], w5 = sset[31:24];
wire [7:0] w6 = w2 ^ w3 ^ w4 ^ w5 ^ 8'hA5;
// the record read (5A 57, or the old 5A 56 without s3)
wire rnew = (rx1 == 8'h57);
wire [31:0] rset = {rnew ? rx5 : 8'd0, rx4, rx3, rx2};
wire signed [4:0] rh = rset[7:3], rv = rset[12:8];
wire rchk = rnew ? (rx6 == (rx2 ^ rx3 ^ rx4 ^ rx5 ^ 8'hA5)) : (rx1 == 8'h56 && rx5 == (rx2 ^ rx3 ^ rx4 ^ 8'hA5));
wire rec_ok = rx0 == 8'h5A && rchk && rx4[2:1] != 2'd3 && rset[31:26] == 6'd0 &&
	rset[1:0] != 2'd3 && rset[14:13] != 2'd3 && rh >= -5'sd8 && rh <= 5'sd8 && rv >= -5'sd8 && rv <= 5'sd8;
wire same = rx0 == 8'h5A && rx1 == 8'h57 && rx2 == w2 && rx3 == w3 && rx4 == w4 && rx5 == w5 && rx6 == w6;

// byte i of a frame: command, address A23..A0, record bytes (the flash ignores MOSI while it sends data)
function [7:0] fbyte(input [3:0] i);
	case (i)
		4'd0: fbyte = cmd;
		4'd1: fbyte = faddr[23:16];
		4'd2: fbyte = faddr[15:8];
		4'd3: fbyte = faddr[7:0];
		4'd4: fbyte = boot ? 8'h44 : 8'h5A;
		4'd5: fbyte = boot ? 8'h42 : 8'h57;
		4'd6: fbyte = boot ? b2 : w2;
		4'd7: fbyte = boot ? b3 : w3;
		4'd8: fbyte = w4;
		4'd9: fbyte = w5;
		default: fbyte = w6;
	endcase
endfunction

wire x_idle = !x_busy && !x_go;

task frame(input [3:0] s, input [7:0] c, input [3:0] l, input p);
	begin
		st <= s; cmd <= c; last <= l; poll <= p; n <= 4'd0; started <= 1'b0; t_ms <= 13'd0;
	end
endtask

always @(posedge clk) begin
	x_go <= 1'b0;
	ld_done <= 1'b0;
	sv_done <= 1'b0;
	bt_done <= 1'b0;
	if (bt_start) begin bt_pend <= 1'b1; bslot <= bt_slot; end
	if (ms && t_ms != 13'h1FFF) t_ms <= t_ms + 13'd1;
	case (st)
		S_WAIT: if (t_ms == START_MS) frame(S_LOAD, 8'h03, 4'd10, 1'b0);
		S_IDLE: if (sv_start) begin
			saving <= 1'b1; sset <= sv_set; boot <= 1'b0;
			frame(S_WREN1, 8'h06, 4'd0, 1'b0); st_next <= S_ERASE;
		end else if (bt_pend && !bt_start) begin
			saving <= 1'b1; boot <= 1'b1; bt_pend <= 1'b0;
			frame(S_WREN1, 8'h06, 4'd0, 1'b0); st_next <= S_ERASE;
		end
		S_LDONE: begin
			ld_done <= 1'b1; ld_ok <= rec_ok; ld_set <= rset; st <= S_IDLE;
		end
		S_VDONE: begin
			if (boot) begin bt_done <= 1'b1; bt_ok <= bsame; end
			else begin sv_done <= 1'b1; sv_ok <= same; end
			saving <= 1'b0; st <= S_IDLE;
		end
		S_GAP: begin                                    // CS high between frames
			gap <= gap + 4'd1;
			if (gap == 4'd15) begin
				gap <= 4'd0;
				case (st_next)
					S_ERASE:  begin frame(S_ERASE,  boot ? 8'h20 : 8'hD8, 4'd3, 1'b0); st_next <= S_POLL1; end
					S_POLL1:  begin frame(S_POLL1,  8'h05, 4'd1, 1'b1); st_next <= S_WREN2; end
					S_WREN2:  begin frame(S_WREN2,  8'h06, 4'd0, 1'b0); st_next <= S_PROG; end
					S_PROG:   begin frame(S_PROG,   8'h02, rec_last, 1'b0); st_next <= S_POLL2; end
					S_POLL2:  begin frame(S_POLL2,  8'h05, 4'd1, 1'b1); st_next <= S_VERIFY; end
					default:  begin frame(S_VERIFY, 8'h03, rec_last, 1'b0); end
				endcase
			end
		end
		default: begin                                  // a frame in progress
			if (!started) begin
				spi_ncs <= 1'b0;
				started <= 1'b1;
				x_tx <= cmd; x_go <= 1'b1;
			end else if (x_idle) begin
				case (n)
					4'd4: rx0 <= x_sh; 4'd5: rx1 <= x_sh; 4'd6: rx2 <= x_sh; 4'd7: rx3 <= x_sh; 4'd8: rx4 <= x_sh; 4'd9: rx5 <= x_sh; 4'd10: rx6 <= x_sh;
					default: ;
				endcase
				if (poll && n != 4'd0 && !x_sh[0]) begin  // WIP = 0
					spi_ncs <= 1'b1; st <= S_GAP;
				end else if (poll && t_ms == TIMEOUT_MS) begin
					spi_ncs <= 1'b1; st <= S_IDLE; saving <= 1'b0;
					if (boot) begin bt_done <= 1'b1; bt_ok <= 1'b0; end
					else begin sv_done <= 1'b1; sv_ok <= 1'b0; end
				end else if (!poll && n == last) begin
					spi_ncs <= 1'b1;
					st <= (st == S_LOAD) ? S_LDONE : (st == S_VERIFY) ? S_VDONE : S_GAP;
				end else begin
					n <= poll ? 4'd1 : n + 4'd1;
					x_tx <= poll ? 8'hFF : fbyte(n + 4'd1);
					x_go <= 1'b1;
				end
			end
		end
	endcase
end

endmodule
