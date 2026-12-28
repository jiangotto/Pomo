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

module mipi_b2p_custom #(
	parameter HSYNC_WIDTH  = 32,  // hsync pulse width, in pixel clocks
	parameter VSYNC_LINES  = 8    // vsync duration, in hsync pulses (lines)
) (
	// === byte clock domain inputs (from protocol parser) ===
	input  wire        clk_byte,
	input  wire        rst_n_byte,

	input  wire        i_sp_en,        // o_sp_en & ecc_ok
	input  wire [5:0]  i_sp_dt,        // short-packet DT
	input  wire        i_lp_av_en,     // o_lp_av_en & ecc_ok
	input  wire [5:0]  i_dt,
	input  wire [15:0] i_wc,           // word count (payload bytes)
	input  wire [31:0] i_payload,    // four bytes per word across two lanes
	input  wire [3:0]  i_payload_dv, // byte-valid in stream order
	input  wire        i_stream_reset, // async assertion from stable sys_clk

	// === pixel clock domain outputs ===
	input  wire        clk_pixel,
	input  wire        rst_n_pixel,

	output wire        o_vsync,
	output wire        o_hsync,
	output wire        o_de,
	output wire [23:0] o_pixel,         // RGB888
	output wire        o_stream_fault
);

	// The MIPI clocks can stop while the host sends a command. Assert reset
	// asynchronously so stopped domains are still cleared, then release it
	// through a local three-stage synchronizer in each clock domain.
	// An incomplete packet may leave a WC-based line descriptor waiting for
	// bytes that will never arrive. Flush this converter at the next VSS, not
	// in the middle of a panel scan. That VSS is discarded; a later clean VSS
	// starts output again. The PHY and protocol parser are not reset.
	reg recovery_pending;
	reg recovery_fault;
	reg recovery_reset;
	reg [1:0] recovery_state;
	reg packet_active;
	(* ASYNC_REG = "TRUE" *) reg [1:0] recovery_seen_pixel;
	(* ASYNC_REG = "TRUE" *) reg [1:0] recovery_seen_byte;
	(* ASYNC_REG = "TRUE" *) reg [1:0] recovery_fault_pixel;
	wire recovery_error;
	wire recovery_vss;
	always @(posedge clk_pixel or negedge rst_n_pixel) begin
		if (!rst_n_pixel) begin
			recovery_seen_pixel <= 2'b00;
			recovery_fault_pixel <= 2'b00;
		end else begin
			recovery_seen_pixel <= {recovery_seen_pixel[0], recovery_reset};
			recovery_fault_pixel <= {recovery_fault_pixel[0], recovery_fault};
		end
	end
	always @(posedge clk_byte or negedge rst_n_byte or posedge i_stream_reset) begin
		if (!rst_n_byte || i_stream_reset) begin
			recovery_pending <= 1'b0;
			recovery_fault <= 1'b0;
			recovery_reset <= 1'b0;
			recovery_state <= 2'd0;
			recovery_seen_byte <= 2'b00;
		end else begin
			recovery_seen_byte <= {recovery_seen_byte[0], recovery_seen_pixel[1]};
			if (recovery_state == 2'd0 && recovery_error) begin
				recovery_pending <= 1'b1;
				recovery_fault <= 1'b1;
			end
			case (recovery_state)
				2'd0: if (recovery_vss) begin
					if (recovery_pending || recovery_error || packet_active) begin
						recovery_pending <= 1'b0;
						recovery_fault <= 1'b1;
						recovery_reset <= 1'b1;
						recovery_state <= 2'd1;
					end else begin
						recovery_fault <= 1'b0;
					end
				end
				2'd1: if (recovery_seen_byte[1]) begin
					recovery_reset <= 1'b0;
					recovery_state <= 2'd2;
				end
				default: if (!recovery_seen_byte[1])
					recovery_state <= 2'd0;
			endcase
		end
	end
	wire stream_rst_n_byte_async = rst_n_byte && !i_stream_reset && !recovery_reset;
	wire stream_rst_n_pixel_async = rst_n_pixel && !i_stream_reset && !recovery_reset;
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [2:0] stream_byte_reset_sync;
	(* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg [2:0] stream_pixel_reset_sync;
	always @(posedge clk_byte or negedge stream_rst_n_byte_async) begin
		if (!stream_rst_n_byte_async)
			stream_byte_reset_sync <= 3'b000;
		else
			stream_byte_reset_sync <= {stream_byte_reset_sync[1:0], 1'b1};
	end
	always @(posedge clk_pixel or negedge stream_rst_n_pixel_async) begin
		if (!stream_rst_n_pixel_async)
			stream_pixel_reset_sync <= 3'b000;
		else
			stream_pixel_reset_sync <= {stream_pixel_reset_sync[1:0], 1'b1};
	end
	wire stream_rst_n_byte = stream_byte_reset_sync[2];
	wire stream_rst_n_pixel = stream_pixel_reset_sync[2];

	// =========================================================================
	// byte clock domain --- Sync FSM
	// =========================================================================
	// Burst mode: DT=0x01 is both V Sync Start and the first H Sync.
	// vsync stays high for VSYNC_LINES hsync pulses, then drops.
	reg        vs_level;         // vsync level (set/clear, CDC to pixel clock)
	reg        hs_toggle;        // hsync toggle (flip per line, edge→pulse in px)
	reg [ 7:0] vs_line_cnt;      // count hsync pulses within vsync
	reg        frame_ready_byte; // accept payload only after a clean VSS

	always @(posedge clk_byte or negedge stream_rst_n_byte) begin
		if (!stream_rst_n_byte) begin
			vs_level    <= 1'b0;
			hs_toggle   <= 1'b0;
			vs_line_cnt <= 8'd0;
			frame_ready_byte <= 1'b0;
		end else if (i_sp_en) begin
			if (i_sp_dt == 6'h01) begin           // V Sync Start
				vs_level    <= 1'b1;
				hs_toggle   <= ~hs_toggle;        // first hsync of the frame
				vs_line_cnt <= 8'd1;
				frame_ready_byte <= 1'b1;
			end else if (i_sp_dt == 6'h21) begin   // H Sync Start
				hs_toggle <= ~hs_toggle;
				if (vs_level) begin
					vs_line_cnt <= vs_line_cnt + 8'd1;
					if (vs_line_cnt == VSYNC_LINES - 1)
						vs_level <= 1'b0;
				end
			end
		end
	end

	// =========================================================================
	// byte clock domain --- fixed two-lane 1:16 RGB888 assembler
	// =========================================================================
	// Two lanes pack short input beats into a 32-bit FIFO word.
	wire [31:0] fifo_byte_word;
	wire        fifo_block_wr;
	reg        payload_seen;
	reg [15:0] received_bytes;
	reg [1:0] received_bytes_mod3;
	reg        packet_error_pulse;

	// RGB888 payload length must be divisible by three. Track the remainder
	// while accepting bytes instead of synthesizing a 16-bit modulo divider.
	function [1:0] modulo3_small;
		input [3:0] value;
		begin
			case (value)
				4'd0, 4'd3, 4'd6: modulo3_small = 2'd0;
				4'd1, 4'd4: modulo3_small = 2'd1;
				default: modulo3_small = 2'd2;
			endcase
		end
	endfunction

	// A line descriptor crosses independently of the pixel data.  It prevents
	// padding in the final FIFO word from becoming visible pixels, so image
	// width is not required to be a multiple of four.
	reg [15:0] line_bytes_byte;
	reg        line_desc_wr;
	reg [15:0] line_desc_data;
	reg [1:0]  prefill_blocks;
	reg        line_desc_sent;

	wire payload_valid = |i_payload_dv;
	wire start_packet = frame_ready_byte && i_lp_av_en && (i_dt == 6'h3e);
	wire packet_end = packet_active && payload_seen && !payload_valid;

	// The protocol parser emits a contiguous LSB-first four-bit byte-valid
	// mask. Decode its prefix length directly instead of building a popcount.
	reg [3:0] input_valid_count;
	wire [3:0] received_mod3_sum =
		{2'b00, received_bytes_mod3} + input_valid_count;
	always @* begin
		case (i_payload_dv)
			4'h1:input_valid_count=1;4'h3:input_valid_count=2;
			4'h7:input_valid_count=3;4'hf:input_valid_count=4;
			default:input_valid_count=0;
		endcase
	end
	// Packet bookkeeping is independent of the lane width. fifo_block_wr
	// counts the write accepted by the FIFO on this byte-clock edge.
	always @(posedge clk_byte or negedge stream_rst_n_byte) begin
		if (!stream_rst_n_byte) begin
			packet_active  <= 1'b0;
			payload_seen   <= 1'b0;
			received_bytes <= 16'd0;
			received_bytes_mod3 <= 2'd0;
			line_bytes_byte <= 16'd0;
			line_desc_wr <= 1'b0;line_desc_data<=0;
			prefill_blocks <= 2'd0;
			line_desc_sent <= 1'b0;
			packet_error_pulse <= 1'b0;
		end else begin
			packet_error_pulse <= payload_valid && input_valid_count==0;
			line_desc_wr<=0;

			if (start_packet) begin
				// A split next header may arrive with its first payload byte,
				// without an empty payload beat to finish the previous line.
				if(packet_active)begin
					if(!line_desc_sent)begin line_desc_wr<=1;line_desc_data<=line_bytes_byte;end
					if(received_bytes!=line_bytes_byte || received_bytes_mod3!=0)packet_error_pulse<=1;
				end
				packet_active <= (i_wc != 16'd0);
				payload_seen  <= payload_valid;
				received_bytes <= input_valid_count;
				received_bytes_mod3 <= modulo3_small(input_valid_count);
				line_bytes_byte <= i_wc;
				prefill_blocks <= 2'd0;
				line_desc_sent <= 1'b0;
			end else if (packet_active && payload_valid) begin
				payload_seen <= 1'b1;
				received_bytes <= received_bytes + input_valid_count;
				received_bytes_mod3 <= modulo3_small(received_mod3_sum);
			end else if (packet_end) begin
				if (!line_desc_sent) begin
					line_desc_wr<=1'b1;line_desc_data<=line_bytes_byte;
					line_desc_sent <= 1'b1;
				end
				packet_active <= 1'b0;
				payload_seen  <= 1'b0;
				if ((received_bytes != line_bytes_byte) ||
				    (received_bytes_mod3 != 2'd0))
					packet_error_pulse <= 1'b1;
			end

			if (!start_packet && fifo_block_wr && !line_desc_sent) begin
				if (prefill_blocks == 2'd3) begin
					line_desc_wr<=1'b1;line_desc_data<=line_bytes_byte;
					line_desc_sent <= 1'b1;
				end else begin
					prefill_blocks <= prefill_blocks + 2'd1;
				end
			end
		end
	end

	reg [31:0] word_r;
	reg [31:0] buffer_r;
	reg [2:0] byte_count_r;
	reg wr_r;
	reg [63:0] appended;
	wire [3:0] appended_count = {1'b0,byte_count_r} + input_valid_count;
	// Up to three residual bytes; a complete pending word is retained when a
	// new line starts while the previous tail flushes.
	always @* begin
		appended={32'd0,buffer_r};
		case(byte_count_r)
			0:appended[31:0]=i_payload;
			1:appended[39:8]=i_payload;
			2:appended[47:16]=i_payload;
			3:appended[55:24]=i_payload;
			4:appended[63:32]=i_payload;
		endcase
	end
	assign fifo_byte_word=word_r;
	assign fifo_block_wr=wr_r;
	always @(posedge clk_byte or negedge stream_rst_n_byte) begin
		if(!stream_rst_n_byte) begin word_r<=0;buffer_r<=0;byte_count_r<=0;wr_r<=0;end
		else begin
			wr_r<=0;
			if(start_packet) begin
				if(packet_active && byte_count_r!=0)begin word_r<=buffer_r;wr_r<=1;end
				// The protocol parser leaves at most three payload bytes after
				// the header; direct test inputs may supply four.
				buffer_r<=i_payload;byte_count_r<=input_valid_count[2:0];
				if(payload_valid && input_valid_count==4 && !(packet_active && byte_count_r!=0))begin
					word_r<=i_payload;wr_r<=1;byte_count_r<=0;
				end
			end else if(packet_active && payload_valid)begin
				if(appended_count>=4)begin
					word_r<=appended[31:0];wr_r<=1;buffer_r<=appended[63:32];byte_count_r<=appended_count[2:0]-3'd4;
				end else begin buffer_r<=appended[31:0];byte_count_r<=appended_count[2:0];end
			end else if(packet_end)begin
				if(byte_count_r!=0)begin word_r<=buffer_r;wr_r<=1;end
				buffer_r<=0;byte_count_r<=0;
			end else if(!packet_active)begin buffer_r<=0;byte_count_r<=0;end
		end
	end

	// =========================================================================
	// Asynchronous FIFO (32-bit write, 32-bit read)
	// =========================================================================

	wire        fifo_empty;
	wire        fifo_full;
	wire [31:0] fifo_q;

	// Preserve each line descriptor until its corresponding line is consumed.
	// The original toggle and single pending slot could overwrite short lines.
	wire [15:0] desc_data;
	wire desc_full,desc_empty,desc_pop;
	// Two lanes can deliver short packets faster than one descriptor round trip
	// while the preceding longer line is draining; include that CDC backlog.
	mipi_b2p_line_queue #(.ADDR_BITS(3), .DATA_WIDTH(16), .USE_BSRAM(1)) u_lines(
	 .wr_clk(clk_byte),.rd_clk(clk_pixel),.wr_rst_n(stream_rst_n_byte),.rd_rst_n(stream_rst_n_pixel),
	 .wr_en(line_desc_wr&&!desc_full),.wr_data(line_desc_data),.full(desc_full),
	 .rd_en(desc_pop),.rd_data(desc_data),.empty(desc_empty));
	reg [15:0] bytes_remaining;
	reg [14:0] fifo_words_remaining;
	reg        fifo_words_active;
	reg        line_start_pending;
	reg [15:0] next_line_desc;
	reg        fifo_q_valid;
	reg [1:0]  pixel_phase;
	reg [23:0] carry_bytes;
	reg [23:0] pixel_out_r;
	reg        pixel_de_r;

	function [14:0] fifo_words_for_line;
		input [15:0] byte_total;
		reg [16:0] word_total;
		begin
			word_total = ({1'b0,byte_total} + 17'd3) >> 2;
			fifo_words_for_line = word_total[14:0];
		end
	endfunction

	// The Gowin FIFO synchronizes its common reset internally in both clock
	// domains.  Keep all accesses disabled for four local clocks after the
	// corresponding domain reset has been released, allowing its reset state
	// and Gray pointers to settle before normal traffic starts.
	reg [3:0] fifo_wr_startup;
	reg [3:0] fifo_rd_startup;
	always @(posedge clk_byte or negedge stream_rst_n_byte) begin
		if (!stream_rst_n_byte)
			fifo_wr_startup <= 4'b0000;
		else
			fifo_wr_startup <= {fifo_wr_startup[2:0], 1'b1};
	end
	always @(posedge clk_pixel or negedge stream_rst_n_pixel) begin
		if (!stream_rst_n_pixel)
			fifo_rd_startup <= 4'b0000;
		else
			fifo_rd_startup <= {fifo_rd_startup[2:0], 1'b1};
	end
	wire fifo_wr_ready = fifo_wr_startup[3];
	wire fifo_rd_ready = fifo_rd_startup[3];
	wire fifo_overflow = fifo_wr_ready && fifo_block_wr && fifo_full;
	assign recovery_error = packet_error_pulse || fifo_overflow || (line_desc_wr && desc_full);
	assign recovery_vss = i_sp_en && (i_sp_dt == 6'h01);
	wire fifo_rd_en = fifo_rd_ready && !fifo_empty &&
		fifo_words_active && !(fifo_q_valid && (pixel_phase == 2'd2));
	wire line_idle = (bytes_remaining == 16'd0) &&
		!fifo_words_active;
	wire hsync_blocks_line_start;
	// A burst sender may deliver its first RGB bytes while the synthesized
	// HSYNC pulse is still active. Keep the descriptor/data queued until that
	// pulse ends; the raster consumer needs sync and active video separated.
	assign desc_pop=fifo_rd_ready&&line_idle&&!line_start_pending&&!desc_empty&&!hsync_blocks_line_start;

	// Register the descriptor to keep line completion and FIFO word-count
	// arithmetic off the same pixel-clock path.
	always @(posedge clk_pixel)
		if (desc_pop) next_line_desc <= desc_data;

	always @(posedge clk_pixel or negedge stream_rst_n_pixel) begin
		if (!stream_rst_n_pixel) begin
			bytes_remaining <= 16'd0;
			fifo_words_remaining <= 15'd0;
			fifo_words_active <= 1'b0;
			line_start_pending <= 1'b0;
			fifo_q_valid <= 1'b0;
			pixel_phase <= 2'd0;
			carry_bytes <= 24'd0;
			pixel_out_r <= 24'd0;
			pixel_de_r <= 1'b0;
		end else begin
			fifo_q_valid <= fifo_rd_en;
			pixel_de_r <= 1'b0;

			if (bytes_remaining < 16'd3) begin
				bytes_remaining<=0;
				pixel_phase <= 2'd0;
				carry_bytes <= 24'd0;
			end else if (pixel_phase == 2'd3) begin
				pixel_out_r <= carry_bytes;
				pixel_de_r <= 1'b1;
				pixel_phase <= 2'd0;
				carry_bytes <= 24'd0;
				bytes_remaining <= bytes_remaining - 16'd3;
			end else if (fifo_q_valid) begin
				pixel_de_r <= 1'b1;
				bytes_remaining <= bytes_remaining - 16'd3;
				case (pixel_phase)
					2'd0: begin
						pixel_out_r <= fifo_q[23:0];
						carry_bytes <= {16'd0, fifo_q[31:24]};
						pixel_phase <= 2'd1;
					end
					2'd1: begin
						pixel_out_r <= {fifo_q[15:0], carry_bytes[7:0]};
						carry_bytes <= {8'd0, fifo_q[31:16]};
						pixel_phase <= 2'd2;
					end
					default: begin
						pixel_out_r <= {fifo_q[7:0], carry_bytes[15:0]};
						carry_bytes <= fifo_q[31:8];
						pixel_phase <= 2'd3;
					end
				endcase
			end
			if (fifo_rd_en) begin
				fifo_words_remaining <= fifo_words_remaining - 15'd1;
				if (fifo_words_remaining == 15'd1)
					fifo_words_active <= 1'b0;
			end

			line_start_pending <= desc_pop || (line_start_pending && hsync_blocks_line_start);
			if (line_start_pending && !hsync_blocks_line_start) begin
				bytes_remaining<=next_line_desc;
				fifo_words_remaining<=fifo_words_for_line(next_line_desc);
				fifo_words_active<=(next_line_desc!=0);
				pixel_phase<=0;carry_bytes<=0;
			end
		end
	end

	// One 2048-byte BSRAM matches the two-lane 32-bit packed stream and leaves
	// the other FIFO block available for the descriptor queue.
	mipi_b2p_line_queue #(.ADDR_BITS(9), .DATA_WIDTH(32),
	 .USE_BSRAM(1), .SYNC_READ(1)) u_fifo (
	 .wr_clk(clk_byte), .rd_clk(clk_pixel),
	 .wr_rst_n(stream_rst_n_byte), .rd_rst_n(stream_rst_n_pixel),
	 .wr_en(fifo_wr_ready && fifo_block_wr && !fifo_full),
	 .wr_data(fifo_byte_word[31:0]), .full(fifo_full),
	 .rd_en(fifo_rd_en), .rd_data(fifo_q), .empty(fifo_empty));

	reg frame_fault_byte;
	always @(posedge clk_byte or negedge stream_rst_n_byte) begin
		if (!stream_rst_n_byte) begin
			frame_fault_byte <= 1'b0;
		end else begin
			if (i_sp_en && (i_sp_dt == 6'h01))
				frame_fault_byte <= 1'b0;
			if (fifo_overflow || packet_error_pulse)
				frame_fault_byte <= 1'b1;
		end
	end

	// =========================================================================
	// pixel clock domain --- CDC → hs pulse, vs level
	// =========================================================================
	// vs_level and hs_toggle change simultaneously on V Sync Start in the
	// byte clock domain. Pack them into a single 2-bit bus with a valid
	// toggle so they stay co-timed through the CDC.

	// --- byte clock: detect changes, pack data, toggle valid ---
	reg        vs_level_d;
	reg        hs_toggle_d;
	reg        cdc_valid;
	// The delayed sync pair already holds the last published data.
	wire [1:0] cdc_data = {vs_level_d, hs_toggle_d};

	always @(posedge clk_byte or negedge stream_rst_n_byte) begin
		if (!stream_rst_n_byte) begin
			vs_level_d  <= 1'b0;
			hs_toggle_d <= 1'b0;
		end else begin
			vs_level_d  <= vs_level;
			hs_toggle_d <= hs_toggle;
		end
	end

	wire vs_chg = vs_level  ^ vs_level_d;
	wire hs_chg = hs_toggle ^ hs_toggle_d;

	always @(posedge clk_byte or negedge stream_rst_n_byte) begin
		if (!stream_rst_n_byte) begin
			cdc_valid <= 1'b0;
		end else if (vs_chg || hs_chg) begin
			cdc_valid <= ~cdc_valid;
		end
	end

	// --- pixel clock: sync valid (3-stage), sample data on edge ---
	reg [2:0]  cdc_valid_sync;
	reg        px_vs_level;
	reg        px_hs_toggle;
	reg        px_hs_toggle_d;
	reg [1:0]  frame_fault_sync;

	always @(posedge clk_pixel or negedge stream_rst_n_pixel) begin
		if (!stream_rst_n_pixel) begin
			cdc_valid_sync <= 3'd0;
			px_vs_level    <= 1'b0;
			px_hs_toggle   <= 1'b0;
			px_hs_toggle_d <= 1'b0;
			frame_fault_sync <= 2'b00;
		end else begin
			cdc_valid_sync <= {cdc_valid_sync[1:0], cdc_valid};
			px_hs_toggle_d <= px_hs_toggle;
			frame_fault_sync <= {frame_fault_sync[0], frame_fault_byte};
			if (cdc_valid_sync[2] ^ cdc_valid_sync[1])
				{px_vs_level, px_hs_toggle} <= cdc_data;
		end
	end

	wire hs_edge = px_hs_toggle ^ px_hs_toggle_d;

	// One countdown encodes both the pulse length and its active state.
	localparam integer HS_REMAINING_WIDTH = (HSYNC_WIDTH < 2) ? 1 : $clog2(HSYNC_WIDTH + 1);
	reg [HS_REMAINING_WIDTH-1:0] hs_remaining;
	wire hs_active = |hs_remaining;
	assign hsync_blocks_line_start = hs_active || hs_edge;
	always @(posedge clk_pixel or negedge stream_rst_n_pixel) begin
		if (!stream_rst_n_pixel)
			hs_remaining <= 0;
		else if (hs_edge)
			hs_remaining <= HSYNC_WIDTH;
		else if (hs_active)
			hs_remaining <= hs_remaining - 1'b1;
	end

	assign o_vsync = px_vs_level;
	assign o_hsync = hs_active;
	assign o_pixel = pixel_out_r;
	assign o_de = pixel_de_r;
	assign o_stream_fault = frame_fault_sync[1] || recovery_fault_pixel[1];

endmodule

// Queue metadata until its corresponding pixel line is consumed. Registered
// Gray pointers cross clocks; payload entries remain stable until popped.
module mipi_b2p_line_queue #(parameter ADDR_BITS=3, DATA_WIDTH=16,
 USE_BSRAM=0, SYNC_READ=0)(
 input wr_clk,rd_clk,wr_rst_n,rd_rst_n,wr_en,rd_en,
 input[DATA_WIDTH-1:0] wr_data,output[DATA_WIDTH-1:0] rd_data,output full,empty);
 reg[ADDR_BITS:0] wp,rp,wg,rg;
 (* ASYNC_REG="TRUE" *) reg[ADDR_BITS:0] rm,rs,wm,ws;
 wire[ADDR_BITS:0] wn=wp+1'b1,rn=rp+1'b1;
 assign full=wg=={~rs[ADDR_BITS:ADDR_BITS-1],rs[ADDR_BITS-2:0]};
 assign empty=rg==ws;
 generate if (USE_BSRAM) begin : g_bram
  wire[ADDR_BITS-1:0] read_address = (!SYNC_READ && rd_en && !empty) ?
   rn[ADDR_BITS-1:0] : rp[ADDR_BITS-1:0];
  wire[31:0] q;
  localparam integer ADDRESS_LOW = DATA_WIDTH==32 ? 5 : 4;
  wire[13:0] write_address = {{(14-ADDRESS_LOW-ADDR_BITS){1'b0}},
   wp[ADDR_BITS-1:0], {ADDRESS_LOW{1'b0}}};
  wire[13:0] read_physical = {{(14-ADDRESS_LOW-ADDR_BITS){1'b0}},
   read_address, {ADDRESS_LOW{1'b0}}};
  SDPB #(.READ_MODE(1'b0), .BIT_WIDTH_0(DATA_WIDTH),
   .BIT_WIDTH_1(DATA_WIDTH), .RESET_MODE("ASYNC")) u_memory (
   .DO(q), .CLKA(wr_clk), .CEA(wr_en && !full && wr_rst_n), .RESETA(1'b0),
   .CLKB(rd_clk), .CEB(!SYNC_READ || (rd_en && !empty)),
   .RESETB(!rd_rst_n), .OCE(1'b1), .BLKSELA(3'b000), .BLKSELB(3'b000),
   .ADA(write_address | (DATA_WIDTH==32 ? 14'd15 : 14'd3)),
   .ADB(read_physical), .DI({{(32-DATA_WIDTH){1'b0}},wr_data}));
  assign rd_data = q[DATA_WIDTH-1:0];
 end else begin : g_registers
  reg[DATA_WIDTH-1:0] memory[0:(1<<ADDR_BITS)-1];
  always @(posedge wr_clk)
   if (wr_rst_n && wr_en && !full)
    memory[wp[ADDR_BITS-1:0]] <= wr_data;
  assign rd_data = memory[rp[ADDR_BITS-1:0]];
 end endgenerate
 always @(posedge wr_clk or negedge wr_rst_n)
  if(!wr_rst_n)begin wp<=0;wg<=0;rm<=0;rs<=0;end
  else begin rm<=rg;rs<=rm;if(wr_en&&!full)begin wp<=wn;wg<=wn^(wn>>1);end end
 always @(posedge rd_clk or negedge rd_rst_n)
  if(!rd_rst_n)begin rp<=0;rg<=0;wm<=0;ws<=0;end
  else begin wm<=wg;ws<=wm;if(rd_en&&!empty)begin rp<=rn;rg<=rn^(rn>>1);end end
endmodule
