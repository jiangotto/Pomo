// Copyright Yuhan Jiang 2025-2026
//
// This source describes Open Hardware and is licensed under the CERN-OHL-S v2
//
// You may redistribute and modify this source and make products using
// it under the terms of the CERN-OHL-S v2 (https://cern.ch/cern-ohl).
// This source is distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY,
// INCLUDING OF MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A
// PARTICULAR PURPOSE. Please see the CERN-OHL-S v2 for applicable conditions.

`timescale 1ns/1ps

module top (
	input  wire       sys_clk,

	output wire       pmic_pwrup,
	inout  wire       pmic_sda,
	inout  wire       pmic_scl,

	output wire       epd_gdclk,
	output wire       epd_gdsp,
	output wire       epd_sdclk,
	output wire       epd_sdle,
	output wire       epd_sdce,
	output wire [15:0] epd_data,

	inout  wire       mipi_clk_p,
	inout  wire       mipi_clk_n,
	inout  wire       mipi_lane0_p,
	inout  wire       mipi_lane0_n,
	inout  wire       mipi_lane1_p,
	inout  wire       mipi_lane1_n,
	inout  wire       mipi_lane2_p,
	inout  wire       mipi_lane2_n,
	inout  wire       mipi_lane3_p,
	inout  wire       mipi_lane3_n,

	output wire [0:0] O_hpram_ck,
	output wire [0:0] O_hpram_ck_n,
	output wire [0:0] O_hpram_cs_n,
	output wire [0:0] O_hpram_reset_n,
	inout  wire [7:0] IO_hpram_dq,
	inout  wire [0:0] IO_hpram_rwds
);

	// =========================================================================
	// Wires
	// =========================================================================
	wire [15:0] bi_data;
	wire        bi_clk;
	wire        bi_vsync;
	wire        bi_de;
	wire        bi_den;
	wire [15:0] bo_data;
	wire        bo_clk;
	wire        bo_vsync;
	wire        bo_de;

	wire [15:0] fb_bi_data;
	wire [15:0] fb_bo_data;
	wire        fb_bi_de;
	wire        fb_bi_den;
	wire        fb_bo_de;
	wire        init_done;
	wire        sys_ready;

	// =========================================================================
	// Power-on reset
	// =========================================================================
	reg [5:0] por_cnt = 6'd0;
	wire      sys_rst_n = por_cnt[5];

	always @(posedge sys_clk) begin
		if (!sys_rst_n) begin
			por_cnt <= por_cnt + 6'd1;
		end
	end

	// =========================================================================
	// PMIC control
	// =========================================================================
	wire pmic_ready;
	wire mipi_power_request, mipi_link_ok, mipi_tick;
	wire epd_sdle_raw;
	wire epd_quiet, panel_output_enable, release_source;
	wire vin_pclk;
	wire panel_power_request;
	`ifdef EPD_INTERNAL_TEST
	assign panel_power_request = 1'b1;
	assign panel_output_enable = sys_ready;
	assign release_source = 1'b0;
	`else
	panel_stop u_panel_stop (
		.sys_clk(sys_clk), .pixel_clk(vin_pclk), .rst_n(sys_rst_n),
		.link_ok(mipi_link_ok), .requested(mipi_power_request),
		.tick(mipi_tick), .ready(sys_ready), .quiet(epd_quiet),
		.source_latch(epd_sdle_raw), .release_source(release_source),
		.pmic_on(panel_power_request), .pins_on(panel_output_enable)
	);
	`endif
	assign sys_ready = pmic_ready & init_done;

	pmic_ctrl #(
		.vcom_val      (`VCOM_VOL)
	) u_pmic_ctrl (
		.clk           (sys_clk),
		.rst_n         (sys_rst_n),
		.tick          (mipi_tick),
		.power_on      (panel_power_request),
		.pmic_pwrup    (pmic_pwrup),
		.pmic_sda      (pmic_sda),
		.pmic_scl      (pmic_scl),
		.done_flag     (pmic_ready),
		.error_flag    ()
	);

	// =========================================================================
	// Selectable video input stream
	// =========================================================================
	wire        vin_vsync;
	wire        vin_hsync;
	wire        vin_de;
	wire [3:0]  vin_pixel;
	wire        source_pclk;
	wire        source_vsync;
	wire        source_hsync;
	wire        source_de;
	wire [3:0]  source_pixel;
	wire        mipi_pclk;
	wire        mipi_vsync;
	wire        mipi_hsync;
	wire        mipi_de;
	wire [3:0]  mipi_pixel;
	wire        mipi_ready;
	wire        mipi_mode_cmd_valid;
	wire [3:0]  mipi_mode_cmd_value;
	wire        mipi_reinit_cmd_valid;
	wire [3:0]  active_mode;
	wire [11:0]  pomo_status_word;
	wire        pomo_status_toggle;
	(* syn_keep = 1 *) wire        mipi_stream_fault;

	// Keep the D-PHY instance in both builds: Gowin's MIPI pin constraints are
	// only legal while the corresponding MIPI primitive exists in the netlist.
	// In test mode none of these outputs clock or feed the display pipeline.
	vin_mipi u_vin_mipi (
		.clk         (sys_clk),
		.rst_n       (sys_rst_n),
		.status_word (pomo_status_word),
		.status_toggle(pomo_status_toggle),
		.mipi_clk_p  (mipi_clk_p),
		.mipi_clk_n  (mipi_clk_n),
		.mipi_lane0_p(mipi_lane0_p),
		.mipi_lane0_n(mipi_lane0_n),
		.mipi_lane1_p(mipi_lane1_p),
		.mipi_lane1_n(mipi_lane1_n),
		.mipi_lane2_p(mipi_lane2_p),
		.mipi_lane2_n(mipi_lane2_n),
		.mipi_lane3_p(mipi_lane3_p),
		.mipi_lane3_n(mipi_lane3_n),
		.v_pclk      (mipi_pclk),
		.v_vsync     (mipi_vsync),
		.v_hsync     (mipi_hsync),
		.v_de        (mipi_de),
		.v_pixel     (mipi_pixel),
		.v_ready     (mipi_ready),
		.v_mode_cmd_valid(mipi_mode_cmd_valid),
		.v_mode_cmd_value(mipi_mode_cmd_value),
		.v_reinit_cmd_valid(mipi_reinit_cmd_valid),
		.v_power_request(mipi_power_request),
		.v_link_ok(mipi_link_ok), .v_window_tick(mipi_tick),
		.v_stream_fault(mipi_stream_fault)
	);

`ifdef EPD_INTERNAL_TEST
	wire video_domain_rst_n = sys_rst_n;
	wire selected_mode_cmd_valid = 1'b0;
	wire [3:0] selected_mode_cmd_value = 4'h0;
	wire selected_reinit_cmd_valid = 1'b0;
	wire [31:0] test_frame_count;

	internal_video_gen #(
		.H_ACTIVE      (`DEFAULT_HACT),
		.H_SYNC        (`DEFAULT_HSYNC),
		.H_BACK_PORCH  (`DEFAULT_HBP),
		.H_FRONT_PORCH (`DEFAULT_HFP),
		.V_ACTIVE      (`DEFAULT_VACT),
		.V_SYNC        (`DEFAULT_VSYNC),
		.V_BACK_PORCH  (`DEFAULT_VBP),
		.V_FRONT_PORCH (`DEFAULT_VFP),
		.PATTERN_MODE  (`EPD_TEST_PATTERN_MODE),
		.TOGGLE_FRAMES (`EPD_TEST_CHANGE_FRAMES),
		.CLK_HZ        (`EPD_TEST_SYS_CLK_HZ),
		.TARGET_FPS    (`EPD_TEST_PATTERN_FPS)
	) u_internal_video_gen (
		.clk         (sys_clk),
		.rst_n       (sys_rst_n),
		.enable      (1'b1),
		.pclk        (source_pclk),
		.vsync       (source_vsync),
		.hsync       (source_hsync),
		.de          (source_de),
		.pixel       (source_pixel),
		.frame_count (test_frame_count)
	);
`else
	wire video_domain_rst_n = sys_rst_n & mipi_ready;
	wire selected_mode_cmd_valid = mipi_mode_cmd_valid;
	wire [3:0] selected_mode_cmd_value = mipi_mode_cmd_value;
	wire selected_reinit_cmd_valid = mipi_reinit_cmd_valid;
	assign source_pclk  = mipi_pclk;
	assign source_vsync = mipi_vsync;
	assign source_hsync = mipi_hsync;
	assign source_de    = mipi_de;
	assign source_pixel = mipi_pixel;
`endif

	assign vin_pclk = source_pclk;

`ifdef EPD_PIXEL_REORDER
	epd_pixel_reorder #(
		.IN_HFP   (`DEFAULT_HFP),
		.IN_HSYNC (`DEFAULT_HSYNC),
		.IN_HBP   (`DEFAULT_HBP),
		.IN_HACT  (`DEFAULT_HACT),
		.IN_VFP   (`DEFAULT_VFP),
		.IN_VSYNC (`DEFAULT_VSYNC),
		.IN_VBP   (`DEFAULT_VBP),
		.IN_VACT  (`DEFAULT_VACT)
	) u_epd_pixel_reorder (
		.clk       (vin_pclk),
		.rst_n     (sys_rst_n),
		.in_vsync  (source_vsync),
		.in_hsync  (source_hsync),
		.in_de     (source_de),
		.in_pixel  (source_pixel),
		.out_vsync (vin_vsync),
		.out_hsync (vin_hsync),
		.out_de    (vin_de),
		.out_pixel (vin_pixel)
	);
`else
	assign vin_vsync = source_vsync;
	assign vin_hsync = source_hsync;
	assign vin_de    = source_de;
	assign vin_pixel = source_pixel;
`endif

	// =========================================================================
	// Pomo
	// =========================================================================
	// The video clock can disappear without another edge. Clamp the physical
	// panel interface combinationally before starting the PMIC power-down; this
	// safety path therefore does not depend on the MIPI-derived pixel clock.
	wire        epd_gdclk_raw;
	wire        epd_gdsp_raw;
	wire        epd_sdclk_raw;
	wire        epd_sdce_raw;
	wire [15:0] epd_data_raw;
	localparam [20:0] EPD_OUTPUT_SAFE = {1'b0, 1'b1, 1'b0, 1'b0, 1'b1, 16'b0};

	assign {epd_gdclk, epd_gdsp, epd_sdclk, epd_sdle, epd_sdce, epd_data} =
		panel_output_enable ?
		{epd_gdclk_raw, epd_gdsp_raw, epd_sdclk_raw,
		 epd_sdle_raw, epd_sdce_raw, epd_data_raw} : EPD_OUTPUT_SAFE;

	// Preserve the fixed LUT phase count through the CDC registers. Folding it
	// into the ROM address path increased logic use and reduced timing margin.
	(* syn_preserve = 1 *) reg [5:0] lut_last_phase_hold;
	always @(posedge sys_clk or negedge sys_rst_n)
		if (!sys_rst_n)
			lut_last_phase_hold <= `LUT_FRAMES - 1'b1;
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [5:0] lut_phase_sync0, lut_phase_sync1;
	always @(posedge vin_pclk) begin
		lut_phase_sync0 <= lut_last_phase_hold;
		lut_phase_sync1 <= lut_phase_sync0;
	end
	pomo u_pomo (
		.lut_last_phase(lut_phase_sync1),
		.clk        (vin_pclk),
		.sys_ready  (sys_ready),
		.rst        (~video_domain_rst_n),
		.vin_vsync  (vin_vsync),
		.vin_hsync  (vin_hsync),
		.vin_de     (vin_de),
		.vin_pixel  (vin_pixel),
		.mode_cmd_valid(selected_mode_cmd_valid),
		.mode_cmd_value(selected_mode_cmd_value),
		.reinit_cmd_valid(selected_reinit_cmd_valid),
		.status_fault_input(mipi_stream_fault),
		.bo_clk     (bo_clk),
		.bo_vsync   (bo_vsync),
		.bo_de      (bo_de),
		.bo_data    (bo_data),
		.bi_clk     (bi_clk),
		.bi_vsync   (bi_vsync),
		.bi_de      (bi_de),
		.bi_den     (bi_den),
		.bi_data    (bi_data),
		.active_mode(active_mode),
		.status_word(pomo_status_word),
		.status_toggle(pomo_status_toggle),
		.epd_quiet  (epd_quiet),
		.release_source(release_source),
		.epd_gdclk  (epd_gdclk_raw),
		.epd_gdsp   (epd_gdsp_raw),
		.epd_sdclk  (epd_sdclk_raw),
		.epd_sdle   (epd_sdle_raw),
		.epd_data   (epd_data_raw),
		.epd_sdce   (epd_sdce_raw)
	);

`ifdef EPD_STATE_12BIT
	// Keep the processing pipeline in its original 16-bit state format. Only
	// the framebuffer boundary removes/restores the global mode nibble and
	// packs four 12-bit states into three samples for the proven 16-bit VFB.
	fb_state_packer u_fb_state_packer (
		.rst_n          (video_domain_rst_n),
		.state_mode     (active_mode),
		.pixel_wr_clk   (bo_clk),
		.pixel_wr_de    (bo_de),
		.pixel_wr_data  (bo_data),
		.packed_wr_de   (fb_bo_de),
		.packed_wr_data (fb_bo_data),
		.pixel_rd_clk   (bi_clk),
		.pixel_rd_de    (bi_de),
		.packed_rd_de   (fb_bi_de),
		.packed_rd_den  (fb_bi_den),
		.packed_rd_data (fb_bi_data),
		.pixel_rd_den   (bi_den),
		.pixel_rd_data  (bi_data)
	);
`else
	assign fb_bo_de   = bo_de;
	assign fb_bo_data = bo_data;
	assign fb_bi_de   = bi_de;
	assign bi_den     = fb_bi_den;
	assign bi_data    = fb_bi_data;
`endif

	// =========================================================================
	// Framebuffer HyperRAM
	// =========================================================================

	fb_hpram #(
		.ADDR_WIDTH     (22),  
		.DATA_WIDTH     (32),  
		.WR_VIDEO_WIDTH (`EPD_FB_VIDEO_WIDTH),
		.RD_VIDEO_WIDTH (`EPD_FB_VIDEO_WIDTH)
	) u_fb_hpram (
		.clk            (sys_clk),
		.rst_n          (sys_rst_n),
		.O_hpram_ck     (O_hpram_ck),
		.O_hpram_ck_n   (O_hpram_ck_n),
		.O_hpram_cs_n   (O_hpram_cs_n),
		.O_hpram_reset_n(O_hpram_reset_n),
		.IO_hpram_dq    (IO_hpram_dq),
		.IO_hpram_rwds  (IO_hpram_rwds),
		.bo_clk         (bo_clk),
		.bo_vsync       (bo_vsync),
		.bo_de          (fb_bo_de),
		.bo_data        (fb_bo_data),
		.bi_clk         (bi_clk),
		.bi_vsync       (bi_vsync),
		.bi_de          (fb_bi_de),
		.bi_den         (fb_bi_den),
		.bi_data        (fb_bi_data),
		.init_done      (init_done),
		.vin_fifo_full  (),
		.vout_fifo_empty()
	);











	// =========================================================================
	// Debug: measure sys_clk frequency using vin_pclk as reference
	// vin_pclk is assumed to be 29 MHz
	//
	// sys_clk_freq = sys_clk_cnt_latched * 29 MHz / 1_000_000
	// =========================================================================

//    localparam [23:0] REF_VIN_CNT_MAX = 24'd1_000_000;

	// -------------------------------------------------------------------------
	// vin_pclk domain: generate a toggle every 1,000,000 vin_pclk cycles
	// -------------------------------------------------------------------------
//    reg [23:0] ref_vin_cnt = 24'd0;
//    reg        ref_toggle_vin = 1'b0;

//    always @(posedge vin_pclk or negedge sys_rst_n) begin
//        if (!sys_rst_n) begin
//            ref_vin_cnt    <= 24'd0;
//            ref_toggle_vin <= 1'b0;
//        end else begin
//            if (ref_vin_cnt == REF_VIN_CNT_MAX - 1'b1) begin
//                ref_vin_cnt    <= 24'd0;
//                ref_toggle_vin <= ~ref_toggle_vin;
//            end else begin
//                ref_vin_cnt <= ref_vin_cnt + 1'b1;
//            end
//        end
//    end

	// -------------------------------------------------------------------------
	// sys_clk domain: synchronize toggle
	// -------------------------------------------------------------------------
//    reg ref_toggle_sys_d1 = 1'b0;
//    reg ref_toggle_sys_d2 = 1'b0;
//    reg ref_toggle_sys_d3 = 1'b0;

//    always @(posedge sys_clk or negedge sys_rst_n) begin
//        if (!sys_rst_n) begin
//            ref_toggle_sys_d1 <= 1'b0;
//            ref_toggle_sys_d2 <= 1'b0;
//            ref_toggle_sys_d3 <= 1'b0;
//        end else begin
//            ref_toggle_sys_d1 <= ref_toggle_vin;
//            ref_toggle_sys_d2 <= ref_toggle_sys_d1;
//            ref_toggle_sys_d3 <= ref_toggle_sys_d2;
//        end
//    end

//    wire ref_toggle_edge_sys = ref_toggle_sys_d2 ^ ref_toggle_sys_d3;

	// -------------------------------------------------------------------------
	// sys_clk domain: count sys_clk cycles between two toggle events
	// -------------------------------------------------------------------------
//    (* syn_keep = 1 *) reg [31:0] sys_clk_cnt = 32'd0;
//    (* syn_keep = 1 *) reg [31:0] sys_clk_cnt_latched = 32'd0;
//    (* syn_keep = 1 *) reg        sys_clk_measure_done = 1'b0;

//    always @(posedge sys_clk or negedge sys_rst_n) begin
//        if (!sys_rst_n) begin
//            sys_clk_cnt          <= 32'd0;
//            sys_clk_cnt_latched  <= 32'd0;
//            sys_clk_measure_done <= 1'b0;
//        end else begin
//            sys_clk_measure_done <= 1'b0;

//            sys_clk_cnt <= sys_clk_cnt + 1'b1;

//            if (ref_toggle_edge_sys) begin
//                sys_clk_cnt_latched  <= sys_clk_cnt;
//                sys_clk_cnt          <= 32'd0;
//                sys_clk_measure_done <= 1'b1;
//            end
//        end
//    end

endmodule

// Graceful OFF for a live link. Keep an independent, asynchronous
// hardware clamp on loss of lock, even if there are no more pixel edges.
module panel_stop #(parameter WATCH_BITS = 5) (
	input wire sys_clk, pixel_clk, rst_n, link_ok, requested, ready, quiet, tick,
	input wire source_latch,
	output reg release_source,
	output wire pmic_on, pins_on
);
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [1:0] want;
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [1:0] ack;
	reg parked, latched;
	always @(posedge pixel_clk or negedge rst_n)
		if (!rst_n) begin
			want <= 0;
			parked <= 0;
			release_source <= 0;
			latched <= 0;
		end else begin
			want <= {want[0], requested};
			// A quiet window can occur repeatedly during one VSYNC.
			// Require an actual XLE between two blanks. quiet requires
			// XLE low, so the entire latch pulse precedes the clamp.
			latched <= release_source && (source_latch || latched);
			if (quiet) begin
				release_source <= !want[1];
				parked <= !want[1] && latched;
			end
		end

	// A stopped host can leave the clock running without VSYNC. Bound
	// that failure with 31 ticks of the existing 65536-cycle PLL window.
	reg [WATCH_BITS-1:0] age;
	reg powered;
	reg expired;
	always @(posedge sys_clk or negedge rst_n)
		if (!rst_n) begin
			ack <= 0;
			age <= 0;
			expired <= 0;
			powered <= 0;
		end else begin
			ack <= {ack[0],parked};
			if (requested || !powered) age <= 0;
			else if (tick) age <= age + 1'b1;
			// Register the terminal count so a carry cannot glitch the clamp.
			expired <= !requested && powered && (&age || expired);
			if (!link_ok) powered <= 0;
			else if (requested) powered <= 1;
			else if (ack[1] || expired || !ready) powered <= 0;
		end
	assign pmic_on = powered && link_ok;
	assign pins_on = pmic_on && ready && !parked && !expired;
endmodule
