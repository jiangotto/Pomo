// Copyright Yuhan Jiang 2025-2026
//
// This source describes Open Hardware and is licensed under the CERN-OHL-S v2
//
// You may redistribute and modify this source and make products using
// it under the terms of the CERN-OHL-S v2 (https://cern.ch/cern-ohl).
// This source is distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY,
// INCLUDING OF MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A
// PARTICULAR PURPOSE. Please see the CERN-OHL-S v2 for applicable conditions.

`timescale 1ns / 1ps
`include "defines.vh"

module vin_mipi (
	input  wire         clk,
	input  wire         rst_n,

	// MIPI PHY pins
	inout  wire         mipi_clk_p,
	inout  wire         mipi_clk_n,
	inout  wire         mipi_lane0_p,
	inout  wire         mipi_lane0_n,
	inout  wire         mipi_lane1_p,
	inout  wire         mipi_lane1_n,
	inout  wire         mipi_lane2_p,
	inout  wire         mipi_lane2_n,
	inout  wire         mipi_lane3_p,
	inout  wire         mipi_lane3_n,

	// Video output: 1 pixel per beat, Y4
	output wire         v_pclk,
	output wire         v_vsync,
	output wire         v_hsync,
	output wire         v_de,     // filtered active-video region
	output wire [3:0]   v_pixel,
	output wire         v_ready,
	output wire         v_lut_clk, v_lut_start, v_lut_done, v_lut_crc_ok,
	output wire [15:0]  v_lut_length,
	output wire [31:0]  v_lut_payload,
	output wire [3:0]   v_lut_payload_dv,
	output wire         v_lut_cmd_valid,
	output wire [1:0]   v_lut_cmd,
	output wire [7:0]   v_lut_value,
	output wire         v_mode_cmd_valid,
	output wire [3:0]   v_mode_cmd_value,
	output wire         v_reinit_cmd_valid,
	output wire         v_power_request,
	output wire         v_stream_fault
);

	// =========================================================================
	// PHY / protocol / pixel-converter internal signals
	// =========================================================================
	wire [1:0] lp_clk_out;
	wire [1:0] lp_data0_out;
	wire       clk_byte_out;
	wire       ready;
	wire       receiver_trained;
	wire       receiver_train_failed;
	wire       receiver_stream_fault;
	wire       converter_stream_fault;
	(* ASYNC_REG="TRUE" *) reg [1:0] phy_fault_sync;
	always @(posedge clk_pixel_out or negedge rst_n)
		if(!rst_n)phy_fault_sync<=0;
		else phy_fault_sync<={phy_fault_sync[0],receiver_stream_fault||receiver_train_failed};
	assign v_stream_fault=converter_stream_fault||phy_fault_sync[1];
	wire [3:0] mipi_data_p_all = {
		mipi_lane3_p, mipi_lane2_p, mipi_lane1_p, mipi_lane0_p};
	wire [3:0] mipi_data_n_all = {
		mipi_lane3_n, mipi_lane2_n, mipi_lane1_n, mipi_lane0_n};
	wire [`MIPI_RX_LANES-1:0] mipi_data_p_bus =
		mipi_data_p_all[`MIPI_RX_LANES-1:0];
	wire [`MIPI_RX_LANES-1:0] mipi_data_n_bus =
		mipi_data_n_all[`MIPI_RX_LANES-1:0];
	wire [`MIPI_RX_LANES*2-1:0] lp_data_out_bus;
	wire [`MIPI_RX_LANES*16-1:0] dphy_data_bus;

	assign lp_data0_out = lp_data_out_bus[1:0];
	reg        hs_en_reg;
	reg [3:0]  hs_tail_cnt;

	// Protocol layer outputs
	wire        o_sp_en;
	wire        o_lp_av_en;
	wire [5:0]  o_dt;
	wire [15:0] o_wc;
	wire [5:0]  o_sp_dt;
	wire [15:0] o_sp_wc;
	wire [`MIPI_RX_LANES*16-1:0] o_payload;
	wire [`MIPI_RX_LANES*2-1:0]  o_payload_dv;
	wire        ecc_ok;
	wire        long_packet_done;
	wire o_long_start;
	wire        payload_crc_ok;
	wire        lp_sp_en;
	wire [5:0]  lp_sp_dt;
	wire [15:0] lp_sp_wc;

    wire hs_lut_command_valid;
    wire [1:0] hs_lut_command;
    wire [7:0] hs_lut_value;

	// Runtime commands are inserted into the continuing video stream.  They
	// must not reset the receiver: doing so resets the destination side of the
	// toggle CDC while its source state survives, which can discard the first
	// command after a reset.  Only the board reset resets the MIPI chain.
	wire stream_reset_request = 1'b0;
	wire rx_stream_rst_n = rst_n;

	// Pixel converter outputs
	wire        clk_pixel_out;
	wire        conv_vsync;
	wire        conv_hsync;
	wire        conv_de;
	wire [23:0] conv_pixel;  // 1 pixel x RGB888

	// =========================================================================
	// MIPI PHY
	// =========================================================================
	mipi_dphy_rx_custom #(
		.LANES    (`MIPI_RX_LANES),
		.AUTO_TRAIN(`MIPI_RX_AUTO_TRAIN),
		.IO_DELAY0(`MIPI_RX_IO_DELAY0),
		.IO_DELAY1(`MIPI_RX_IO_DELAY1),
		.IO_DELAY2(`MIPI_RX_IO_DELAY2),
		.IO_DELAY3(`MIPI_RX_IO_DELAY3)
	) u_mipi_rx_custom (
		.reset_n     (rx_stream_rst_n),
		.mipi_clk_p  (mipi_clk_p),
		.mipi_clk_n  (mipi_clk_n),
		.mipi_data_p (mipi_data_p_bus),
		.mipi_data_n (mipi_data_n_bus),
		.lp_clk_out  (lp_clk_out),
		.lp_clk_in   (2'b00),
		.lp_clk_dir  (1'b0),
		.lp_data_out (lp_data_out_bus),
		.lp_data_in  ({(`MIPI_RX_LANES*2){1'b0}}),
		.lp_data_dir ({`MIPI_RX_LANES{1'b0}}),
		.clk_word    (clk_byte_out),
		.data_out    (dphy_data_bus),
		.hs_en       (hs_en_reg),
		.clk_term_en (1'b1),
		.data_term_en(hs_en_reg),
		.train_packet_done(long_packet_done),
		.train_packet_good(long_packet_done && payload_crc_ok),
		.ready       (ready),
		.trained     (receiver_trained),
		.train_failed(receiver_train_failed),
		.stream_fault(receiver_stream_fault)
	);

	// Passive LPDT tap. LP line transitions clock reception; clk handles CDC. It does not
	// feed back into the D-PHY, HS parser, or automatic IODELAY training.
	mipi_lpdt_rx u_lpdt_rx (
		.clk     (clk),
		.rst_n   (rst_n),
		.lp_data0(lp_data0_out),
		.sp_en   (lp_sp_en),
		.dt      (lp_sp_dt),
		.wc      (lp_sp_wc),
        // Reserved generic LP long-packet interface. No LUT writes from LP.
        .event_valid(), .event_type(), .event_data(), .long_length()
	);

	// Gowin only accepts IO_TYPE=MIPI on a pin backed by a MIPI primitive.
	// Keep the PCB's unused lanes electrically configured as receive-only MIPI
	// inputs without instantiating their deserializers or alignment logic.  The
	// generate conditions disappear automatically when a lane becomes active.
	generate
		if (`MIPI_RX_LANES < 2) begin : g_unused_lane1
			wire unused_lp_p;
			wire unused_lp_n;
			reg [1:0] lp_monitor /* synthesis syn_dont_touch = 1 */;
			MIPI_IBUF u_unused_lane_ibuf (
				.I(1'b0), .IB(1'b0), .OEN(1'b1), .OENB(1'b1),
				.IO(mipi_lane1_p), .IOB(mipi_lane1_n), .HSREN(1'b0),
				.OL(unused_lp_p), .OB(unused_lp_n), .OH()
			);
			always @(posedge clk or negedge rst_n)
				if (!rst_n) lp_monitor <= 2'b00;
				else        lp_monitor <= {unused_lp_p, unused_lp_n};
		end
		if (`MIPI_RX_LANES < 4) begin : g_unused_lane2
			wire unused_lp_p;
			wire unused_lp_n;
			reg [1:0] lp_monitor /* synthesis syn_dont_touch = 1 */;
			MIPI_IBUF u_unused_lane_ibuf (
				.I(1'b0), .IB(1'b0), .OEN(1'b1), .OENB(1'b1),
				.IO(mipi_lane2_p), .IOB(mipi_lane2_n), .HSREN(1'b0),
				.OL(unused_lp_p), .OB(unused_lp_n), .OH()
			);
			always @(posedge clk or negedge rst_n)
				if (!rst_n) lp_monitor <= 2'b00;
				else        lp_monitor <= {unused_lp_p, unused_lp_n};
		end
		if (`MIPI_RX_LANES < 4) begin : g_unused_lane3
			wire unused_lp_p;
			wire unused_lp_n;
			reg [1:0] lp_monitor /* synthesis syn_dont_touch = 1 */;
			MIPI_IBUF u_unused_lane_ibuf (
				.I(1'b0), .IB(1'b0), .OEN(1'b1), .OENB(1'b1),
				.IO(mipi_lane3_p), .IOB(mipi_lane3_n), .HSREN(1'b0),
				.OL(unused_lp_p), .OB(unused_lp_n), .OH()
			);
			always @(posedge clk or negedge rst_n)
				if (!rst_n) lp_monitor <= 2'b00;
				else        lp_monitor <= {unused_lp_p, unused_lp_n};
		end
	endgenerate

	// The D-PHY receiver uses MIPI IO, so HS input and termination follow the
	// data-lane LP state. HS entry is LP11 -> LP01 -> LP00. Escape/LPDT entry is
	// LP11 -> LP10 -> LP00 -> LP01 -> LP00 and contains the same final edge;
	// ignore it until the lane returns to LP11 instead of starting a false HS
	// burst for each LPDT command bit.
	reg [1:0] lp_data0_d0;
	reg [1:0] lp_data0_d1;
	reg [1:0] lp_data0_d2;
	reg       lp_escape_active;

	always @(posedge clk_byte_out or negedge rx_stream_rst_n) begin
		if (!rx_stream_rst_n) begin
			lp_data0_d0 <= 2'b11;
			lp_data0_d1 <= 2'b11;
			lp_data0_d2 <= 2'b11;
			lp_escape_active <= 1'b0;
		end else begin
			lp_data0_d0 <= lp_data0_out;
			lp_data0_d1 <= lp_data0_d0;
			lp_data0_d2 <= lp_data0_d1;
			if (lp_data0_d1 == 2'b11)
				lp_escape_active <= 1'b0;
			else if (lp_data0_d2 == 2'b11 && lp_data0_d1 == 2'b10)
				lp_escape_active <= 1'b1;
		end
	end

	wire enter_hs = !lp_escape_active &&
		(lp_data0_d2 == 2'b01) && (lp_data0_d1 == 2'b00);
	wire leave_hs = (lp_data0_d2 != 2'b11) && (lp_data0_d1 == 2'b11);

	always @(posedge clk_byte_out or negedge rx_stream_rst_n) begin
		if (!rx_stream_rst_n) begin
			hs_en_reg   <= 1'b0;
			hs_tail_cnt <= 4'd0;
		end else if (enter_hs) begin
			hs_en_reg   <= 1'b1;
			hs_tail_cnt <= 4'd0;
		end else if (leave_hs && hs_en_reg) begin
			// The former 1:8 path used 16 byte-clock cycles to drain the RX
			// alignment pipeline. A 1:16 word clock carries twice as many bits,
			// so eight cycles preserve exactly the same physical drain time.
			hs_tail_cnt <= 4'd8;
		end else if (hs_tail_cnt != 0) begin
			hs_tail_cnt <= hs_tail_cnt - 1'b1;
			if (hs_tail_cnt == 4'd1)
				hs_en_reg <= 1'b0;
		end
	end

//  reg ready_dl;
//  reg [7:0] data_out0_dl;
//  reg [7:0] data_out1_dl;

//  always @(posedge clk_byte_out) begin
//      ready_dl <= ready;
//      data_out0_dl <= data_out0;
//      data_out1_dl <= data_out1;
//  end

	// =========================================================================
	// Protocol parser
	// =========================================================================
	mipi_dsi_rx_custom #(
		.LANES    (`MIPI_RX_LANES),
		// .CHECK_CRC(1), // Retained for re-enabling HS payload CRC16.
		.CHECK_CRC(0), // Skip CRC validation; still consume both footer bytes.
		.ACCEPT_GENERIC_LONG(`MIPI_RX_LANES == 2)
	) u_mipi_protocol (
		.reset_n   (rx_stream_rst_n),
		.clk_word  (clk_byte_out),
		.ready     (ready),
		.ref_dt    (6'h3e),
		.data_in   (dphy_data_bus),
		.sp_en     (o_sp_en),
		.lp_en     (o_long_start),
		.lp_av_en  (o_lp_av_en),
		.ecc_ok    (ecc_ok),
		.ecc       (),
		.wc        (o_wc),
		.vc        (),
		.dt        (o_dt),
		.sp_wc     (o_sp_wc),
		.sp_dt     (o_sp_dt),
		.payload   (o_payload),
		.payload_dv(o_payload_dv),
		.long_packet_done(long_packet_done),
		.payload_crc_ok(payload_crc_ok)
	);

    // LUT transport merge: HS runtime uploads only. LP generic packets have
    // no connection to the loader. Keep the existing HS clock crossing.
    assign v_lut_clk = clk;
    wire hs_start = o_long_start && o_dt == 6'h29;
    wire hs_done = long_packet_done && o_dt == 6'h29;
    reg hs_first_pending;
    wire hs_data = o_dt == 6'h29 && o_payload_dv[0] &&
                   (hs_start || hs_first_pending || o_payload_dv[3]);
    wire [7:0] hs_byte = (hs_start || hs_first_pending) ? o_payload[7:0] : o_payload[31:24];
    always @(posedge clk_byte_out or negedge rst_n)
        if (!rst_n) hs_first_pending <= 0;
        else if (o_dt == 6'h29) begin
            if (hs_start) hs_first_pending <= 1;
            if (o_payload_dv[0]) hs_first_pending <= 0;
        end

    // A 16-entry BSRAM queue absorbs one standard 64-byte wire packet.
    // Both frontends use events 0..3=commands, 4=start, 5=byte, 6=done.
    // HS event 7 combines start+byte for a header ending within a word.
    // A valid multiple-of-four payload cannot end with a decoded byte and
    // CRC on the same word; reject such malformed input rather than lose data.
    wire hs_bad_start = hs_start && (o_wc == 0 || o_wc[1:0] != 0);
    wire hs_event = hs_lut_command_valid || hs_start || hs_data || hs_done;
    wire hs_begin = hs_lut_command_valid && hs_lut_command == 0 && hs_lut_value == 8'hA6;
    wire [2:0] hs_kind = hs_lut_command_valid ? {1'b0,hs_lut_command} :
        (hs_bad_start || (hs_done && hs_data)) ? 3'd2 :
        hs_start ? (hs_data ? 3'd7 : 3'd4) : hs_done ? 3'd6 : 3'd5;
    wire [10:0] hs_event_in = {hs_kind, hs_lut_command_valid ? hs_lut_value :
        hs_done ? {7'd0,payload_crc_ok} : hs_byte};
    wire [15:0] hs_event_out;
    wire hs_event_full, hs_event_empty;
    reg hs_event_overflow;
    wire hs_event_write = hs_event && (!hs_event_overflow || hs_begin);
    always @(posedge clk_byte_out or negedge rst_n)
        if (!rst_n) hs_event_overflow <= 0;
        else if (hs_event_write && hs_event_full) hs_event_overflow <= 1;
        else if (hs_begin) hs_event_overflow <= 0;
    // Dedicated 16x16 HS-to-SYS event queue; one SDPB, no video path changes.
    reg [4:0] event_wp,event_rp,event_wg,event_rg;
    (* ASYNC_REG="TRUE" *) reg [4:0] event_rm,event_rs,event_wm,event_ws;
    wire [4:0] event_wn=event_wp+1'b1,event_rn=event_rp+1'b1;
    assign hs_event_full=event_wg=={~event_rs[4:3],event_rs[2:0]};
    assign hs_event_empty=event_rg==event_ws;
    wire event_pop=!hs_event_empty;
    wire [3:0] event_read_address=event_pop?event_rn[3:0]:event_rp[3:0];
    wire [31:0] event_read_word;
    SDPB #(.READ_MODE(1'b0),.BIT_WIDTH_0(16),.BIT_WIDTH_1(16),.RESET_MODE("ASYNC")) u_lut_event_ram (
        .DO(event_read_word),.CLKA(clk_byte_out),.CEA(hs_event_write&&!hs_event_full&&rst_n),.RESETA(1'b0),
        .CLKB(clk),.CEB(1'b1),.RESETB(!rst_n),.OCE(1'b1),.BLKSELA(3'd0),.BLKSELB(3'd0),
        .ADA({6'd0,event_wp[3:0],4'd3}),.ADB({6'd0,event_read_address,4'd0}),.DI({21'd0,hs_event_in}));
    assign hs_event_out=event_read_word[15:0];
    always @(posedge clk_byte_out or negedge rst_n)
        if(!rst_n)begin event_wp<=0;event_wg<=0;event_rm<=0;event_rs<=0;end
        else begin
            event_rm<=event_rg;event_rs<=event_rm;
            if(hs_event_write&&!hs_event_full)begin event_wp<=event_wn;event_wg<=event_wn^(event_wn>>1);end
        end
    always @(posedge clk or negedge rst_n)
        if(!rst_n)begin event_rp<=0;event_rg<=0;event_wm<=0;event_ws<=0;end
        else begin
            event_wm<=event_wg;event_ws<=event_wm;
            if(event_pop)begin event_rp<=event_rn;event_rg<=event_rn^(event_rn>>1);end
        end
    (* ASYNC_REG="TRUE" *) reg [1:0] hs_overflow_sync;
    reg hs_overflow_seen;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) begin hs_overflow_sync <= 0; hs_overflow_seen <= 0; end
        else begin
            hs_overflow_sync <= {hs_overflow_sync[0],hs_event_overflow};
            hs_overflow_seen <= hs_overflow_sync[1];
        end
    wire hs_poison = hs_overflow_sync[1] && !hs_overflow_seen;
    wire hs_fire = !hs_event_empty;
    wire event_fire = hs_fire;
    wire [2:0] event_kind = hs_event_out[10:8];
    wire [7:0] event_value = hs_event_out[7:0];
    assign v_lut_cmd_valid = hs_poison || (event_fire && !event_kind[2]);
    assign v_lut_cmd = hs_poison ? 2'd2 : event_kind[1:0];
    assign v_lut_value = event_value;
    assign v_lut_start = event_fire && (event_kind == 4 || event_kind == 7);
    assign v_lut_done = event_fire && event_kind == 6;
    assign v_lut_crc_ok = event_value[0];
    // The HS frontend validates wire length before emitting a start event.
    assign v_lut_length = 16'd4;
    assign v_lut_payload = {4{event_value}};
    assign v_lut_payload_dv = {4{event_fire && (event_kind == 5 || event_kind == 7)}};



	reg o_sp_en_dl;
	reg o_lp_av_en_dl;
	reg [5:0]  o_dt_dl;
	reg [15:0] o_wc_dl;
	reg [5:0]  o_sp_dt_dl;
	reg [`MIPI_RX_LANES*16-1:0] o_payload_dl;
	reg [`MIPI_RX_LANES*2-1:0]  o_payload_dv_dl;

	always @(posedge clk_byte_out or negedge rx_stream_rst_n) begin
		if (!rx_stream_rst_n) begin
			o_sp_en_dl      <= 1'b0;
			o_lp_av_en_dl   <= 1'b0;
			o_dt_dl         <= 6'd0;
			o_wc_dl         <= 16'd0;
			o_sp_dt_dl      <= 6'd0;
			o_payload_dl    <= {(`MIPI_RX_LANES*16){1'b0}};
			o_payload_dv_dl <= {(`MIPI_RX_LANES*2){1'b0}};
		end else begin
			o_sp_en_dl      <= o_sp_en & ecc_ok;
			o_lp_av_en_dl   <= o_lp_av_en & ecc_ok;
			o_dt_dl         <= o_dt;
			o_wc_dl         <= o_wc;
			o_sp_dt_dl      <= o_sp_dt;
			o_payload_dl    <= o_payload;
			o_payload_dv_dl <= (o_dt == 6'h3e) ? o_payload_dv : 0;
		end
	end

	//wire w_sp_en    = o_sp_en    & ecc_ok;
	//wire w_lp_av_en = o_lp_av_en & ecc_ok;

	// =========================================================================
	// Pixel clock generation
	// =========================================================================

	wire lock;
	wire [5:0] pixel_pll_odsel;
	wire       pixel_pll_reset;
	wire       pixel_pll_ready;
	// The requested default is ON, but never energize the panel rails until
	// the physical MIPI clock chain is valid. This leaves both supported PMICs
	// in STANDBY at boot when no source is connected.
	wire tcon_power_request;
	assign v_power_request = tcon_power_request && receiver_trained && pixel_pll_ready && lock;

	mipi_pll_odiv_ctrl #(
		.LANES (`MIPI_RX_LANES)
	) u_pixel_pll_ctrl (
		.clk_ref   (clk),
		.clk_byte  (clk_byte_out),
		.rst_n     (rst_n),
		.pll_lock  (lock),
		.odsel     (pixel_pll_odsel),
		.pll_reset (pixel_pll_reset),
		.pll_ready (pixel_pll_ready)
	);


	// The 1:16 word clock transports 16 bits per lane each cycle.  Select the
	// compile-time PLL ratio that converts aggregate link throughput to one
	// RGB888 pixel per pixel-clock cycle.  Only one branch is elaborated, so the
	// three supported configurations still consume one physical PLLVR.
	generate
		if (`MIPI_RX_LANES == 1) begin : g_pixel_pll_1lane
			Gowin_PLLVR_M2D3 u_pll_v_pclk(
				.clkout (clk_pixel_out), .lock (lock),
				.reset (pixel_pll_reset), .clkin (clk_byte_out),
				.odsel (pixel_pll_odsel)
			);
		end else if (`MIPI_RX_LANES == 2) begin : g_pixel_pll_2lane
			Gowin_PLLVR_M4D3 u_pll_v_pclk(
				.clkout (clk_pixel_out), .lock (lock),
				.reset (pixel_pll_reset), .clkin (clk_byte_out),
				.odsel (pixel_pll_odsel)
			);
		end else begin : g_pixel_pll_4lane
			Gowin_PLLVR_M8D3 u_pll_v_pclk(
				.clkout (clk_pixel_out), .lock (lock),
				.reset (pixel_pll_reset), .clkin (clk_byte_out),
				.odsel (pixel_pll_odsel)
			);
		end
	endgenerate

	assign v_pclk = clk_pixel_out;

	// =========================================================================
	// Byte/pixel-domain reset release
	// =========================================================================
	// pixel_pll_ready is generated in the 27 MHz reference-clock domain.  It
	// may assert or deassert at any phase of clk_byte_out and clk_pixel_out.
	// Assert reset asynchronously so loss of PLL readiness takes effect at
	// once, but release it through a separate three-stage synchronizer in each
	// destination domain.  Downstream logic therefore never observes an
	// asynchronous reset release edge.
	wire domain_reset_n_async = rst_n & receiver_trained & pixel_pll_ready;
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [2:0] byte_reset_sync;
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [2:0] pixel_reset_sync;

	always @(posedge clk_byte_out or negedge domain_reset_n_async) begin
		if (!domain_reset_n_async)
			byte_reset_sync <= 3'b000;
		else
			byte_reset_sync <= {byte_reset_sync[1:0], 1'b1};
	end

	always @(posedge clk_pixel_out or negedge domain_reset_n_async) begin
		if (!domain_reset_n_async)
			pixel_reset_sync <= 3'b000;
		else
			pixel_reset_sync <= {pixel_reset_sync[1:0], 1'b1};
	end

	wire rst_n_byte_sync  = byte_reset_sync[2];
	wire rst_n_pixel_sync = pixel_reset_sync[2];
	assign v_ready = rst_n_pixel_sync;

	// Runtime TCON register bank. vin_mipi only supplies validated protocol
	// fields; register meanings and clock-domain transfers live in one place.
	tcon_regs u_tcon_regs (
		.rst_n         (rst_n),
		.sys_clk       (clk),
		.byte_clk      (clk_byte_out),
		.pixel_clk     (clk_pixel_out),
		.pixel_rst_n   (rst_n_pixel_sync),
		.sp_en         (o_sp_en),
		.ecc_ok        (ecc_ok),
		.dt            (o_sp_dt),
		.wc            (o_sp_wc),
		.lp_sp_en      (lp_sp_en),
		.lp_dt         (lp_sp_dt),
		.lp_wc         (lp_sp_wc),
		.lut_command_valid(hs_lut_command_valid), .lut_command(hs_lut_command), .lut_value(hs_lut_value),
		.mode_write    (v_mode_cmd_valid),
		.mode_value    (v_mode_cmd_value),
		.panel_power   (tcon_power_request),
		.reinit_request(v_reinit_cmd_valid)
	);

	// =========================================================================
	// Byte stream -> 1-pixel RGB888 stream
	// =========================================================================
//  wire o_dt_err;
//  wire o_wc_err;
//  wire o_align_err;
//  wire o_fifo_full;
//  wire o_fifo_empty;

//    MIPI_Byte_to_Pixel_Converter_Top u_pixel_converter(
//        .I_RSTN      (rst_n & lock),
//        .I_BYTE_CLK  (clk_byte_out),
//        .I_PIXEL_CLK (clk_pixel_out),
//        .I_SP_EN     (o_sp_en_dl),
//        .I_LP_AV_EN  (o_lp_av_en_dl),
//        .I_DT        (o_dt_dl),
//        .I_WC        (o_wc_dl),
//        .I_PAYLOAD_DV(o_payload_dv_dl),
//        .I_PAYLOAD   (o_payload_dl),
//        .O_VSYNC     (conv_vsync),
//        .O_HSYNC     (conv_hsync),
//        .O_DE        (conv_de),
//        .O_PIXEL     (conv_pixel),
//      .o_dt_err    (o_dt_err), //output o_dt_err
//      .o_wc_err    (o_wc_err), //output o_wc_err
//      .o_align_err (o_align_err), //output o_align_err
//      .o_fifo_full (o_fifo_full), //output o_fifo_full
//      .o_fifo_empty(o_fifo_empty) //output o_fifo_empty
//    );

	mipi_b2p_custom #(
		.LANES        (`MIPI_RX_LANES),
		.HSYNC_WIDTH (`DEFAULT_HSYNC),   // hsync pulse width in pixel clocks
		.VSYNC_LINES (`DEFAULT_VSYNC)    // vsync pulse width in pixel clocks
	) u_pixel_converter (
		.clk_byte       (clk_byte_out),
		.rst_n_byte     (rst_n_byte_sync),
		.i_sp_en        (o_sp_en_dl),        // o_sp_en & ecc_ok
		.i_sp_dt        (o_sp_dt_dl),
		.i_lp_av_en     (o_lp_av_en_dl),     // o_lp_av_en & ecc_ok
		.i_dt           (o_dt_dl),
		.i_wc           (o_wc_dl),           // word count (payload bytes)
		.i_payload      (o_payload_dl),      // two bytes per enabled lane
		.i_payload_dv   (o_payload_dv_dl),   // byte-valid per payload byte
		.i_stream_reset (stream_reset_request),
		.clk_pixel      (clk_pixel_out),
		.rst_n_pixel    (rst_n_pixel_sync),
		.o_vsync        (conv_vsync),
		.o_hsync        (conv_hsync),
		.o_de           (conv_de),
		.o_pixel        (conv_pixel),         // RGB888
		.o_stream_fault (converter_stream_fault)
	);

	// =========================================================================
	// RGB888 -> Y4
	// =========================================================================
	wire [7:0] r_pix = conv_pixel[7:0];
	wire [7:0] g_pix = conv_pixel[15:8];
	wire [7:0] b_pix = conv_pixel[23:16];
	wire [3:0] y_pix;

	rgb888_to_y4 u_rgb888_to_y4 (
		.r(r_pix),
		.g(g_pix),
		.b(b_pix),
		.y(y_pix)
	);

	reg [3:0]  v_pixel_dl;
	reg        v_vsync_dl;
	reg        v_hsync_dl;
	reg        v_de_dl;

	always @(posedge clk_pixel_out or negedge rst_n_pixel_sync) begin
		if (!rst_n_pixel_sync) begin
			v_pixel_dl <= 4'd0;
			v_vsync_dl <= 1'b0;
			v_hsync_dl <= 1'b0;
			v_de_dl    <= 1'b0;
		end else begin
			v_pixel_dl <= y_pix;
			v_vsync_dl <= conv_vsync;
			v_hsync_dl <= conv_hsync;
			v_de_dl    <= conv_de;
		end
	end

	assign v_pixel = v_pixel_dl;
	assign v_vsync = v_vsync_dl;
	assign v_hsync = v_hsync_dl;
	assign v_de    = v_de_dl;

endmodule
