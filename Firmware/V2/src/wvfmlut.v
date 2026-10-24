// Copyright Wenting Zhang 2024
// Copyright Yuhan Jiang 2025-2026
//
// This source describes Open Hardware and is licensed under the CERN-OHL-S v2
//
// You may redistribute and modify this source and make products using
// it under the terms of the CERN-OHL-S v2 (https://cern.ch/cern-ohl).
// This source is distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY,
// INCLUDING OF MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A
// PARTICULAR PURPOSE. Please see the CERN-OHL-S v2 for applicable conditions.
//
// This file incorporates source code from the Caster project
// (CERN-OHL-P v2, Copyright Wenting Zhang 2024).
// A copy of CERN-OHL-P v2 is provided in LICENSE-CERN-OHL-P.
//
// Modified by Yuhan Jiang on 2025-2026:
//   - Adapted for Gowin GW1NSR-4C FPGA platform (Gowin_SDPB_LUT16 IP)
//   - Preserved one-cycle read latency and added an independent write port
//   - Runtime HS upload uses the MIPI write clock and a separate read port
//   - Simplified interface for EPD driver use

`timescale 1ns / 1ps

module wvfmlut(
	input  wire        wr_clk,
	input  wire        wr_en,
	input  wire [11:0] wr_addr,
	input  wire [7:0]  wr_data,
	input  wire        clk,
	input  wire        rst,
	input  wire        en,
	input  wire [13:0] addr,
	output wire [1:0]  dout
);

	reg  [1:0] bsel;
	wire [7:0] bram_dout;

	always @(posedge clk) begin
		if (en)
			bsel <= addr[1:0];
	end

	Gowin_SDPB_LUT16 bram_rom0 (
		.dout   (bram_dout),
		.clka   (wr_clk),
		.cea    (wr_en),
		.reseta (1'b0),
		.ada    (wr_addr),
		.din    (wr_data),
		.clkb   (clk),
		.ceb    (en),
		.resetb (rst),
		.oce    (1'b1),
		.adb    (addr[13:2])
	);

	assign dout =
		(bsel == 2'd0) ? bram_dout[1:0] :
		(bsel == 2'd1) ? bram_dout[3:2] :
		(bsel == 2'd2) ? bram_dout[5:4] :
						 bram_dout[7:6];

endmodule