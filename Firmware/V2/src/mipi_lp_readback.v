// Copyright Yuhan Jiang 2026
// SPDX-License-Identifier: CERN-OHL-S-2.0
`timescale 1ns/1ps

// Lane 0 responds to DCS 53 with 87 22 flags sequence ECC.
// Snapshot the last completed frame once for the entire response.
module mipi_lp_readback #(
	// Same continuous clock and encoded LP intervals as the fixed-ID test.
    parameter integer LPX_CYCLES = 7,
	parameter integer LPDT_MARK_CYCLES  = 3,
	parameter integer LPDT_SPACE_CYCLES = 4,
	parameter integer TA_SURE_LPX = 1,
	parameter integer TA_GET_LPX  = 5,
	parameter integer TA_GO_LPX   = 4,
	parameter integer BTA_STOP_CYCLES = 16
) (
	input wire [11:0] snapshot, input  wire       clk,
	input  wire       rst_n,

	// Asynchronous request toggle from the passive LP/LPDT receiver.
	input  wire       req_toggle,

	// Lane 0 only.  While this block drives the lane, lp_rx must not be used
	// for control decisions: Gowin MIPI_IBUF OL/OB are not meaningful with
	// OEN asserted.  Turnaround entry is classified before OE is enabled;
	// response timing then follows named protocol intervals until release.
	input  wire [1:0] lp_rx,
	input  wire       hs_en,

	output reg  [1:0] lp_tx,
	output reg        lp_tx_oe,
	output wire       rx_enable,
	output wire       busy,
	output wire       sample_valid,
	output wire       host_ack_seen,
	output wire       host_lp10_seen,
	output wire       host_stop_seen
);
	localparam [3:0]
		ST_IDLE           = 4'd0,
		ST_WAIT_BTA       = 4'd1,
		ST_TA_SURE        = 4'd3,
		ST_PREAMBLE       = 4'd4,
		ST_SEND_MARK      = 4'd5,
		ST_SEND_SPACE     = 4'd6,
		ST_SUFFIX         = 4'd7,
		ST_WAIT_HOST_STOP = 4'd8;

	localparam [5:0]
		LPX_LAST      = LPX_CYCLES - 1,
		LPDT_MARK_LAST  = LPDT_MARK_CYCLES - 1,
		LPDT_SPACE_LAST = LPDT_SPACE_CYCLES - 1,
		BTA_STOP_LAST = BTA_STOP_CYCLES - 1,
		// lp_sync is two word clocks behind the pad transition.  T_TA_SURE is
		// measured from that pad transition, so consume the synchronizer
		// latency out of the same four-clock budget instead of adding it again.
		TA_SURE_LAST  = (TA_SURE_LPX * LPX_CYCLES) - 3,
		TA_GET_LAST   = (TA_GET_LPX  * LPX_CYCLES) - 1,
		TA_GO_LAST    = (TA_GO_LPX   * LPX_CYCLES) - 1;

	reg [3:0] state;
	reg [5:0] timer;
	reg [2:0] step;
	reg [5:0] bit_count;

	// Request toggle CDC from the 27 MHz system/LPDT-decoder domain.
	(* ASYNC_REG = "TRUE" *) reg [1:0] req_sync;
	reg req_seen;
	always @(posedge clk or negedge rst_n) begin
		if (!rst_n) begin
			req_sync <= 2'b00;
			req_seen <= 1'b0;
		end else begin
			req_sync <= {req_sync[0], req_toggle};
			req_seen <= req_sync[1];
		end
	end
	wire req_event = req_sync[1] ^ req_seen;

	// Synchronize the incoming LP pins only while OE is clear.  Entry to and
	// classification of bus turnaround happen entirely in this phase.
	(* ASYNC_REG = "TRUE" *) reg [1:0] lp_meta;
	(* ASYNC_REG = "TRUE" *) reg [1:0] lp_sync;
	reg [1:0] lp_flush_count;
	reg       lp_sample_valid;
	always @(posedge clk or negedge rst_n) begin
		if (!rst_n) begin
			lp_meta <= 2'b11;
			lp_sync <= 2'b11;
			lp_flush_count <= 2'd0;
			lp_sample_valid <= 1'b0;
		end else if (lp_tx_oe) begin
			lp_meta <= 2'b11;
			lp_sync <= 2'b11;
			lp_flush_count <= 2'd0;
			lp_sample_valid <= 1'b0;
		end else begin
			lp_meta <= lp_rx;
			lp_sync <= lp_meta;
			if (lp_flush_count != 2'd2) begin
				lp_flush_count <= lp_flush_count + 1'b1;
				// The two-flop pipeline is fresh after two clocks.
				lp_sample_valid <= (lp_flush_count == 2'd1);
			end else begin
				lp_sample_valid <= 1'b1;
			end
		end
	end

	function [7:0] header_ecc;
		input [23:0] d;
		begin
			header_ecc[0] = d[0]^d[1]^d[2]^d[4]^d[5]^d[7]^d[10]^d[11]^d[13]^d[16]^d[20]^d[21]^d[22]^d[23];
			header_ecc[1] = d[0]^d[1]^d[3]^d[4]^d[6]^d[8]^d[10]^d[12]^d[14]^d[17]^d[20]^d[21]^d[22]^d[23];
			header_ecc[2] = d[0]^d[2]^d[3]^d[5]^d[6]^d[9]^d[11]^d[12]^d[15]^d[18]^d[20]^d[21]^d[22];
			header_ecc[3] = d[1]^d[2]^d[3]^d[7]^d[8]^d[9]^d[13]^d[14]^d[15]^d[19]^d[20]^d[21]^d[23];
			header_ecc[4] = d[4]^d[5]^d[6]^d[7]^d[8]^d[9]^d[16]^d[17]^d[18]^d[19]^d[20]^d[22]^d[23];
			header_ecc[5] = d[10]^d[11]^d[12]^d[13]^d[14]^d[15]^d[16]^d[17]^d[18]^d[19]^d[21]^d[22]^d[23];
			header_ecc[7:6] = 2'b00;
		end
	endfunction

	// One atomic snapshot for both bytes and ECC.
    reg [11:0] reply;
    always @(posedge clk) if (req_event) reply <= snapshot;
    wire [7:0] flags = {reply[11:8],reply[11],3'b001};
    wire [7:0] fixed_ecc = header_ecc({reply[7:0],flags,8'h22});
    reg [7:0] serial_byte;
	always @(*) begin
		case (bit_count[5:3])
			3'd0: serial_byte = 8'h87;
			3'd1: serial_byte = 8'h22;
			3'd2: serial_byte = flags;
			3'd3: serial_byte = reply[7:0];
			3'd4: serial_byte = fixed_ecc;
			default: serial_byte = 8'h00;
		endcase
	end
	wire serial_bit = serial_byte[bit_count[2:0]];

	// Lane-0 output encoding.  OE is clear in IDLE, turnaround acquisition,
	// TA_SURE and after the reverse-BTA release.  The final values are
	// registered on the falling clock edge so state decoding stays out of the
	// MIPI pad path while phase durations remain a whole number of word clocks.
	reg [1:0] tx_decode;
	reg       oe_decode;
	always @(*) begin
		oe_decode = 1'b0;
		tx_decode = 2'b11;
		case (state)
			// Forward turnaround acknowledgement followed by Escape entry.
			ST_PREAMBLE: begin
				oe_decode = 1'b1;
				case (step)
					3'd0: tx_decode = 2'b00;
					3'd1: tx_decode = 2'b10;
					3'd2: tx_decode = 2'b11;
					3'd3: tx_decode = 2'b10;
					3'd4: tx_decode = 2'b00;
					3'd5: tx_decode = 2'b01;
					default: tx_decode = 2'b00;
				endcase
			end
			ST_SEND_MARK: begin
				oe_decode = 1'b1;
				tx_decode = serial_bit ? 2'b10 : 2'b01;
			end
			ST_SEND_SPACE: begin
				oe_decode = 1'b1;
				tx_decode = 2'b00;
			end
			// LPDT exit followed by reverse-BTA handoff to the Host.
			ST_SUFFIX: begin
				oe_decode = 1'b1;
				case (step)
					3'd0, 3'd2, 3'd4: tx_decode = 2'b10;
					3'd3, 3'd5: tx_decode = 2'b00;
					default: tx_decode = 2'b11;
				endcase
			end
		default: begin
				oe_decode = 1'b0;
				tx_decode = 2'b11;
			end
		endcase
	end
	always @(negedge clk or negedge rst_n) begin
		if (!rst_n) begin
			lp_tx    <= 2'b11;
			lp_tx_oe <= 1'b0;
		end else begin
			lp_tx    <= tx_decode;
			lp_tx_oe <= oe_decode;
		end
	end

	assign rx_enable = ~lp_tx_oe;
	assign busy      = (state != ST_IDLE);
	assign sample_valid = lp_sample_valid && !lp_tx_oe;
	// bit_count is idle after the last LPDT bit and is cleared on request,
	// reset and HS.  Reuse three bits as independent, observable Host-event
	// markers without adding storage to the production design.
	assign host_ack_seen  = bit_count[0];
	assign host_lp10_seen = bit_count[1];
	assign host_stop_seen = bit_count[2];

	always @(posedge clk or negedge rst_n) begin
		if (!rst_n) begin
			state     <= ST_IDLE;
			timer     <= 6'd0;
			step      <= 3'd0;
			bit_count <= 6'd0;
		end else if (hs_en && (state != ST_IDLE)) begin
			// A resumed video burst owns its lanes again.
			state     <= ST_IDLE;
			timer     <= 6'd0;
			step      <= 3'd0;
			bit_count <= 6'd0;
		end else begin
			case (state)
			ST_IDLE: begin
				timer <= 6'd0;
				step  <= 3'd0;
				if (req_event) begin
					bit_count <= 6'd0;
					state     <= ST_WAIT_BTA;
				end
			end

			// The initial transmitter (Host) performs Stop followed by the
			// complete four-phase Bridge sequence 10,00,10,00.  Waiting for the
			// second 00 avoids taking the lane during the first half of BTA.
			ST_WAIT_BTA: begin
				if (step == 3'd0) begin
					if (lp_sample_valid && (lp_sync == 2'b11)) begin
						timer <= 6'd0;
						step <= 3'd1;
					end
				end else if (lp_sync == (step[0] ? 2'b10 : 2'b00)) begin
						timer <= 6'd0;
					if (step == 3'd4) begin
						step  <= 3'd0;
						state <= ST_TA_SURE;
					end else begin
						step <= step + 1'b1;
					end
				end else if (lp_sync == 2'b01) begin
					// LP01 is illegal inside the Bridge.  Valid Stop/Bridge
					// phases have no fixed ageing limit; HS, reset or LP01
					// are the only cancellation conditions.
					state <= ST_IDLE;
					timer <= 6'd0;
					step  <= 3'd0;
				end
			end

			// Receiver waits T_TA_SURE while the initial transmitter releases
			// the lane.  OE remains clear throughout this state.
			ST_TA_SURE: begin
				if (lp_sync != 2'b00) begin
					timer <= 6'd0;
					state <= ST_IDLE;
				end else if (timer == TA_SURE_LAST) begin
					timer <= 6'd0;
					step  <= 3'd0;
					state <= ST_PREAMBLE;
				end else begin
					timer <= timer + 1'b1;
				end
			end

			// Step 0 is the T_TA_GET LP00 acknowledgement.  Steps 1..6 are
			// BTA completion (10,11) and LPDT entry (10,00,01,00).
			ST_PREAMBLE: begin
				if (timer == ((step == 3'd0) ? TA_GET_LAST :
					      (step == 3'd2) ? BTA_STOP_LAST : LPX_LAST)) begin
					timer <= 6'd0;
					if (step == 3'd6) begin
						bit_count <= 6'd0;
						step      <= 3'd0;
						state     <= ST_SEND_MARK;
					end else begin
						step <= step + 1'b1;
					end
				end else begin
					timer <= timer + 1'b1;
				end
			end

			ST_SEND_MARK: begin
				if (timer == LPDT_MARK_LAST) begin
					timer <= 6'd0;
					state <= ST_SEND_SPACE;
				end else begin
					timer <= timer + 1'b1;
				end
			end

			ST_SEND_SPACE: begin
				if (timer == LPDT_SPACE_LAST) begin
					timer <= 6'd0;
					if (bit_count == 6'd39) begin
						bit_count <= 6'd0;
						step      <= 3'd0;
						state     <= ST_SUFFIX;
					end else begin
						bit_count <= bit_count + 1'b1;
						state     <= ST_SEND_MARK;
					end
				end else begin
					timer <= timer + 1'b1;
				end
			end

			// Steps 0..5: LPDT exit (10,11), reverse BTA (10,00,10,00).
			// Step 5 is T_TA_GO (4*LPX) and is owned by the final transmitter.
			ST_SUFFIX: begin
				if (timer == ((step == 3'd5) ? TA_GO_LAST : LPX_LAST)) begin
					timer <= 6'd0;
					if (step == 3'd5) begin
						step  <= 3'd0;
						state <= ST_WAIT_HOST_STOP;
					end else begin
						step <= step + 1'b1;
					end
				end else begin
					timer <= timer + 1'b1;
				end
			end

			// FPGA has released the lane.  Host completes its reverse-BTA
			// acknowledgement and brings Lane 0 back to Stop (11).
			ST_WAIT_HOST_STOP: begin
				timer <= 6'd0;
				if (lp_sample_valid) begin
					if (lp_sync == 2'b00) bit_count[0] <= 1'b1;
					if (lp_sync == 2'b10) bit_count[1] <= 1'b1;
					if (lp_sync == 2'b11) bit_count[2] <= 1'b1;
				end
				if (lp_sample_valid && host_ack_seen && host_lp10_seen &&
				    (lp_sync == 2'b11))
					state <= ST_IDLE;
			end

			default: state <= ST_IDLE;
			endcase
		end
	end
endmodule
