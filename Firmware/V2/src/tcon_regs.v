// Copyright Yuhan Jiang 2026
//
// This source describes Open Hardware and is licensed under the CERN-OHL-S v2

`timescale 1ns / 1ps
`include "defines.vh"

// Runtime TCON register map carried by DSI Generic Short Write, 2 parameters
// (DT 0x23). The first parameter is the register address and the second is the
// value. The protocol parser presents Param0 in wc[7:0] and Param1 in
// wc[15:8], matching the DSI short-packet wire order.
module tcon_regs (
	input  wire        rst_n,
	input  wire        sys_clk,
	input  wire        byte_clk,
	input  wire        pixel_clk,
	input  wire        pixel_rst_n,
	input  wire        mode_pixel_ready,

	input  wire        sp_en,
	input  wire        ecc_ok,
	input  wire [5:0]  dt,
	input  wire [15:0] wc,
	// LPDT receiver has already checked the DSI header ECC. These fields
	// arrive in the always-on system-clock domain, before HS training.
	input  wire        lp_sp_en,
	input  wire [5:0]  lp_dt,
	input  wire [15:0] lp_wc,

	output wire        mode_write,
	output wire [3:0]  mode_value,
	output wire        panel_power,
	output wire        reinit_request,
	output wire        hs_control_accepted,
	output wire        hs_retrain_request
);
	localparam [7:0] REG_DISPLAY_MODE = 8'h50;
	localparam [7:0] REG_PANEL_POWER  = 8'h51;
	localparam [7:0] REG_REINITIALIZE = 8'h52;
	localparam [7:0] REINITIALIZE_KEY = 8'hA5;

	function is_display_mode;
		input [3:0] mode;
		begin
			is_display_mode = (mode == 4'h8) || (mode == 4'hA) ||
			                  (mode == 4'hB) || (mode == 4'hC) ||
			                  (mode == `MODE_PURE_LUT);
		end
	endfunction

	// Decode each register explicitly. This keeps the externally visible map
	// readable and prevents unsupported values from changing TCON state.
	wire mode_packet = sp_en && ecc_ok && (dt == 6'h23) &&
		(wc[7:0] == REG_DISPLAY_MODE) &&
		is_display_mode(wc[11:8]);

	wire power_packet = sp_en && ecc_ok && (dt == 6'h23) &&
		(wc[7:0] == REG_PANEL_POWER) &&
		((wc[15:8] == 8'h00) || (wc[15:8] == 8'h01));

	wire reinit_packet = sp_en && ecc_ok && (dt == 6'h23) &&
		(wc[7:0] == REG_REINITIALIZE) &&
		(wc[15:8] == REINITIALIZE_KEY);
	assign hs_control_accepted = mode_packet || power_packet || reinit_packet;
	wire lp_mode_packet = lp_sp_en && (lp_dt == 6'h23) &&
		(lp_wc[7:0] == REG_DISPLAY_MODE) && is_display_mode(lp_wc[11:8]);
	wire lp_power_packet = lp_sp_en && (lp_dt == 6'h23) &&
		(lp_wc[7:0] == REG_PANEL_POWER) &&
		((lp_wc[15:8] == 8'h00) || (lp_wc[15:8] == 8'h01));
	wire lp_reinit_packet = lp_sp_en && (lp_dt == 6'h23) &&
		(lp_wc[7:0] == REG_REINITIALIZE) &&
		(lp_wc[15:8] == REINITIALIZE_KEY);

	// Each HS register has an independent one-entry mailbox. A pending
	// write can replace an earlier pending value while the mailbox is busy.
	wire [2:0] hs_write = {reinit_packet, power_packet, mode_packet};
	wire [5:0] hs_write_data = {1'b0, wc[8], wc[11:8]};
	wire [2:0] hs_update;
	wire [5:0] hs_data;
	genvar channel;
	generate for (channel = 0; channel < 3; channel = channel + 1) begin : g_hs_mailbox
		localparam WIDTH = channel == 0 ? 4 : 1;
		localparam OFFSET = channel == 0 ? 0 : channel + 3;
		wire [WIDTH-1:0] write_data = hs_write_data[OFFSET +: WIDTH];
		reg [WIDTH-1:0] pending_data, mailbox_data;
		reg pending, request, consumed;
		(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [1:0] request_sync, ack_sync;
		wire idle = request == ack_sync[1];
		always @(posedge byte_clk or negedge rst_n) begin
			if (!rst_n) begin
				ack_sync <= 0;
				request <= 0;
				pending <= 0;
			end else begin
				ack_sync <= {ack_sync[0], consumed};
				if (idle && (hs_write[channel] || pending)) begin
					mailbox_data <= hs_write[channel] ? write_data : pending_data;
					request <= ~request;
					pending <= 0;
				end else if (hs_write[channel]) begin
					pending_data <= write_data;
					pending <= 1;
				end
			end
		end
		always @(posedge sys_clk or negedge rst_n) begin
			if (!rst_n) begin
				request_sync <= 0;
				consumed <= 0;
			end else begin
				request_sync <= {request_sync[0], request};
				if (hs_update[channel])
					consumed <= request_sync[1];
			end
		end
		// The source holds data from launch until acknowledgement.
		assign hs_data[OFFSET +: WIDTH] = mailbox_data;
		assign hs_update[channel] = request_sync[1] != consumed;
	end endgenerate

	reg [3:0] mode_sys;
	reg mode_valid_sys, mode_toggle_sys;
	reg power_sys, reinit_toggle_sys, reinit_pending_sys;
	reg reinit_toggle_seen;
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [1:0] reinit_ack_sys;
	wire reinit_received = lp_reinit_packet || hs_update[2];
	always @(posedge sys_clk or negedge rst_n) begin
		if (!rst_n) begin
			mode_sys <= 4'h0;
			mode_valid_sys <= 1'b0;
			mode_toggle_sys <= 1'b0;
			power_sys <= 1'b1;
			reinit_toggle_sys <= 1'b0;
			reinit_pending_sys <= 0;
			reinit_ack_sys <= 0;
		end else begin
			if (lp_mode_packet) begin
				mode_sys <= lp_wc[11:8];
				mode_valid_sys <= 1'b1;
				mode_toggle_sys <= ~mode_toggle_sys;
			end else if (hs_update[0]) begin
				mode_sys <= hs_data[3:0];
				mode_valid_sys <= 1'b1;
				mode_toggle_sys <= ~mode_toggle_sys;
			end
			if (lp_power_packet)
				power_sys <= lp_wc[8];
			else if (hs_update[1])
				power_sys <= hs_data[4];
			reinit_ack_sys <= {reinit_ack_sys[0], reinit_toggle_seen};
			if (reinit_toggle_sys == reinit_ack_sys[1] &&
			    (reinit_received || reinit_pending_sys)) begin
				reinit_toggle_sys <= ~reinit_toggle_sys;
				reinit_pending_sys <= 0;
			end else if (reinit_received)
				reinit_pending_sys <= 1;
		end
	end
	assign panel_power = power_sys;

	// Repeating the retained display mode is intentionally not a PHY event.
	// In on-demand video bursts, a DPMS replay of 50 0E must not start an
	// IODELAY rescan that would reset the receiver and force INIT_CLEARING.
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [3:0] mode_sys_byte0, mode_sys_byte1;
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [1:0] mode_valid_byte;
	always @(posedge byte_clk or negedge rst_n) begin
		if (!rst_n) begin
			mode_sys_byte0 <= 4'h0;
			mode_sys_byte1 <= 4'h0;
			mode_valid_byte <= 2'b00;
		end else begin
			mode_sys_byte0 <= mode_sys;
			mode_sys_byte1 <= mode_sys_byte0;
			mode_valid_byte <= {mode_valid_byte[0], mode_valid_sys};
		end
	end
	wire mode_replay = mode_valid_byte[1] && (mode_sys_byte1 == wc[11:8]);
	// Preserve pixel clocks until standby drains the final row.
	assign hs_retrain_request = (power_packet && wc[8]) || reinit_packet ||
		(mode_packet && !mode_replay);

	// Mode writes cross with stable bundled data and become a one-cycle pulse
	// in the pixel domain.
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [2:0] mode_toggle_sync;
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [2:0] mode_valid_sync;
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [3:0] mode_data_sync_0;
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [3:0] mode_data_sync_1;
	reg       mode_toggle_seen;
	reg       mode_initialized;
	reg       mode_write_pixel;
	reg [3:0] mode_value_pixel;

	// Replay the retained mode only when its consumer has left reset.
	always @(posedge pixel_clk or negedge mode_pixel_ready) begin
		if (!mode_pixel_ready) begin
			mode_toggle_sync <= 3'b000;
			mode_valid_sync <= 3'b000;
			mode_data_sync_0 <= 4'h0;
			mode_data_sync_1 <= 4'h0;
			mode_toggle_seen <= 1'b0;
			mode_initialized <= 1'b0;
			mode_write_pixel <= 1'b0;
			mode_value_pixel <= 4'h0;
		end else begin
			mode_toggle_sync <= {mode_toggle_sync[1:0], mode_toggle_sys};
			mode_valid_sync <= {mode_valid_sync[1:0], mode_valid_sys};
			mode_data_sync_0 <= mode_sys;
			mode_data_sync_1 <= mode_data_sync_0;
			mode_write_pixel <= mode_valid_sync[2] &&
				(!mode_initialized || mode_toggle_sync[2] != mode_toggle_seen);
			if (mode_valid_sync[2] &&
			    (!mode_initialized || mode_toggle_sync[2] != mode_toggle_seen)) begin
				mode_initialized <= 1'b1;
				mode_toggle_seen <= mode_toggle_sync[2];
				mode_value_pixel <= mode_data_sync_1;
			end
		end
	end

	// The acknowledgement survives video reset. Consume only when the
	// display pipeline can see the pulse on the same clock edge.
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [1:0] reinit_toggle_sync;
	always @(posedge pixel_clk or negedge rst_n) begin
		if (!rst_n) begin
			reinit_toggle_sync <= 0;
			reinit_toggle_seen <= 0;
		end else begin
			reinit_toggle_sync <= {reinit_toggle_sync[0], reinit_toggle_sys};
			if (reinit_request)
				reinit_toggle_seen <= reinit_toggle_sync[1];
		end
	end

	assign mode_write     = mode_write_pixel;
	assign mode_value     = mode_value_pixel;
	assign reinit_request = mode_pixel_ready && pixel_rst_n &&
	                        (reinit_toggle_sync[1] != reinit_toggle_seen);
endmodule
