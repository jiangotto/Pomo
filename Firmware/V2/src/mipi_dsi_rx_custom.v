// Copyright Yuhan Jiang 2025-2026
//
// This source describes Open Hardware and is licensed under the CERN-OHL-S v2.
//
// Fixed two-lane MIPI DSI packet parser. Each lane supplies two chronological
// bytes per word, for four bytes per word-clock cycle.

`timescale 1ns / 1ps

module mipi_dsi_rx_custom #(
	parameter integer CHECK_CRC = 1,
    // Zero retains the original variable-length long-packet checker.
    // For video, the caller supplies the incoming RGB888 line size.
    parameter integer RGB_LINE_BYTES = 0,
    parameter integer EVEN_HEADERS = 0
) (
	input  wire                    reset_n,
	input  wire                    clk_word,
	input  wire                    ready,
	input  wire [5:0]              ref_dt,
	input  wire [31:0]             data_in,
	output reg                     sp_en,
	output reg                     lp_av_en,
	output reg                     ecc_ok,
	output reg  [7:0]              ecc,
	output reg  [15:0]             wc,
	output reg  [1:0]              vc,
	output reg  [5:0]              dt,
	output reg  [15:0]             sp_wc,
	output reg  [5:0]              sp_dt,
	output reg  [31:0]             payload,
	output reg  [3:0]              payload_dv,
	output reg                     long_packet_done,
	output reg                     payload_crc_ok
);
	localparam [2:0] ST_SYNC    = 3'd0;
	localparam [2:0] ST_HEADER  = 3'd1;
	localparam [2:0] ST_PAYLOAD = 3'd2;
	localparam [2:0] ST_HOLD    = 3'd3;
	localparam [2:0] ST_CRC     = 3'd4;

	reg [2:0] state;
	reg [1:0] header_count;
	reg [23:0] header_prefix;
	reg [15:0] payload_remaining;
	reg [15:0] crc_reg;
	reg [16:0] crc_bytes_remaining;
	reg        crc_header_ok;
	reg        crc_check_pending;

	function [15:0] crc16_byte;
		input [15:0] crc_in;
		input [7:0] data_byte;
		integer bit_index;
		reg [15:0] crc_work;
		begin
			crc_work = crc_in;
			for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
				if (crc_work[0] ^ data_byte[bit_index])
					crc_work = (crc_work >> 1) ^ 16'h8408;
				else
					crc_work = crc_work >> 1;
			end
			crc16_byte = crc_work;
		end
	endfunction

	function [15:0] crc16_bytes;
		input [15:0] crc_in;
		input [31:0] bytes;
		input [3:0] byte_count;
		integer byte_index;
        reg [15:0] prefix [0:4];
        begin
            prefix[0] = crc_in;
            for (byte_index = 0; byte_index < 4; byte_index = byte_index + 1)
                prefix[byte_index+1] = crc16_byte(prefix[byte_index],
                    bytes[byte_index*8 +: 8]);
			// A two-lane word contains at most four chronological bytes.
			case (byte_count)
                0: crc16_bytes = prefix[0];
                1: crc16_bytes = prefix[1];
                2: crc16_bytes = prefix[2];
                3: crc16_bytes = prefix[3];
                default: crc16_bytes = prefix[4];
            endcase
        end
	endfunction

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

	function [3:0] valid_mask;
		input [3:0] count;
		begin
			case (count)
				0: valid_mask = 4'h0;
				1: valid_mask = 4'h1;
				2: valid_mask = 4'h3;
				3: valid_mask = 4'h7;
				default: valid_mask = 4'hf;
			endcase
		end
	endfunction

	// DSI long packets carry WC payload bytes followed by a two-byte CRC.  All
	// other packet types have a four-byte short header and no payload/CRC.
	function is_long_packet;
		input [5:0] packet_dt;
		begin
			case (packet_dt)
				6'h09, 6'h19, 6'h29, 6'h39,
				6'h0c, 6'h1c, 6'h2c, 6'h3c,
				6'h0e, 6'h1e, 6'h2e, 6'h3e:
					is_long_packet = 1'b1;
				default: is_long_packet = 1'b0;
			endcase
		end
	endfunction

	task latch_header;
		input [31:0] h;
		input        header_valid;
		begin
			dt <= h[5:0];
			vc <= h[7:6];
			wc <= h[23:8];
			sp_dt <= h[5:0];
			sp_wc <= h[23:8];
			ecc <= h[31:24];
			ecc_ok <= header_valid;
		end
	endtask

	generate
		begin : g_parser_2lane
			localparam integer BYTES=4;
			wire [31:0] ordered_word;
			assign ordered_word={data_in[31:24],data_in[15:8],data_in[23:16],data_in[7:0]};
			// Keep the two byte comparisons separate: Gowin maps this form to a
			// smaller, faster sync detector than a 16-bit concatenated equality.
			wire sync_first=(ordered_word[7:0]==8'hb8) &&
			                (ordered_word[15:8]==8'hb8);
			wire sync_second=(ordered_word[31:16]==16'hb8b8);
			reg [31:0] completed_header,after_header;
			reg [3:0] available,take,crc_take;
			reg [15:0] crc_next;
			reg header_good;
            // Header-tail CRC and subsequent-word CRC are mutually exclusive.
            // Share the polynomial network instead of synthesizing it twice.
            wire [31:0] header_word = {8'd0,header_prefix} | (ordered_word << (header_count*8));
            wire [31:0] header_tail = ordered_word >> ((4-header_count)*8);
            wire [1:0] header_available = BYTES + header_count - 4;
            wire [3:0] header_crc_count = (header_available == 3 && header_word[23:8] == 0)
                ? 4'd2 : {2'd0,header_available};
            // Payload length already tracks the bytes in flight. Only the
            // one/two trailing CRC bytes need a separate retained count.
            reg [1:0] crc_tail_remaining;
            wire crc_finishing = state == ST_CRC ||
                (state == ST_PAYLOAD && payload_remaining <= BYTES-2);
            wire [3:0] word_crc_count = state == ST_CRC ? {2'd0,crc_tail_remaining} :
                (payload_remaining <= BYTES-2 ? {1'b0,payload_remaining[2:0]}+4'd2 : BYTES);
            wire crc_at_header = state == ST_HEADER;
			reg packet_is_ref;
            // Aligned links can use the smaller zero-residue checker.
            // Other packet layouts share the original byte-counted CRC path.
            localparam COMPACT = EVEN_HEADERS && RGB_LINE_BYTES > 0;
            wire [15:0] rgb_seed = crc16_byte(crc16_byte(16'hffff,
                ordered_word[23:16]), ordered_word[31:24]);
            // A zero CRC residue stays zero when padded after the trailer.
            // Even line sizes end on a two- or four-byte boundary. Odd
            // sizes may leave one or three bytes in the last word.
            wire [31:0] rgb_word;
            if ((RGB_LINE_BYTES % 2) == 0) begin : g_even_line
                assign rgb_word = {ordered_word[31:16] & {16{state!=ST_CRC}}, ordered_word[15:0]};
            end else begin : g_odd_line
                assign rgb_word = (state == ST_CRC) ? {24'd0, ordered_word[7:0]} :
                    {ordered_word[31:24] & {8{!crc_finishing}}, ordered_word[23:0]};
            end
            wire [15:0] shared_crc = COMPACT ? crc16_bytes(crc_reg, rgb_word, 4) :
                crc16_bytes(crc_at_header ? 16'hffff : crc_reg,
                    crc_at_header ? header_tail : ordered_word,
                    crc_at_header ? header_crc_count : word_crc_count);
            always @(posedge clk_word or negedge reset_n) begin
				if(!reset_n || !ready)begin
					state<=ST_SYNC;header_count<=0;header_prefix<=0;payload_remaining<=0;
					sp_en<=0;lp_av_en<=0;ecc_ok<=0;ecc<=0;wc<=0;vc<=0;dt<=0;sp_wc<=0;sp_dt<=0;
					payload<=0;payload_dv<=0;packet_is_ref<=0;
					crc_reg<=16'hffff;crc_tail_remaining<=0;crc_header_ok<=0;
					crc_check_pending<=0;
					long_packet_done<=0;payload_crc_ok<=0;
				end else begin
					sp_en<=0;lp_av_en<=0;ecc_ok<=0;payload<=0;payload_dv<=0;
					long_packet_done<=0;payload_crc_ok<=0;
					// Compare the registered terminal CRC on the following word.
					// The trainer sees the same result one word clock later, while
					// the CRC network no longer feeds the same-cycle status path.
					if(crc_check_pending)begin
						long_packet_done<=packet_is_ref;
						payload_crc_ok<=crc_header_ok&&((CHECK_CRC==0)||(crc_reg==0));
						crc_check_pending<=0;
					end
                    if(state==ST_PAYLOAD || state==ST_CRC)begin
                        crc_take=word_crc_count;
                        crc_next=(CHECK_CRC!=0)?shared_crc:crc_reg;
                        crc_reg<=crc_next;
                        if(crc_finishing)begin
                            crc_tail_remaining<=0;
							if (RGB_LINE_BYTES == 0) begin
                                long_packet_done <= 1;
                                payload_crc_ok <= crc_header_ok && ((CHECK_CRC == 0) || (crc_next == 0));
                            end else crc_check_pending<=1;
                        end
                    end
					case(state)
					 ST_SYNC,ST_HOLD:begin
						if(sync_first)begin header_prefix<=ordered_word>>16;header_count<=2'd2;state<=ST_HEADER;end
						else if(sync_second)begin header_prefix<=0;header_count<=0;state<=ST_HEADER;end
					 end
					 ST_HEADER:begin
						if(header_count+BYTES<4)begin
							header_prefix<=header_prefix|(ordered_word<<(header_count*8));header_count<=header_count+BYTES;
						end else begin
							completed_header={8'd0,header_prefix}|(ordered_word<<(header_count*8));
							after_header=ordered_word>>((4-header_count)*8);
							available=BYTES+header_count-4;
							header_good=(completed_header[31:24]==header_ecc(completed_header[23:0]));
							latch_header(completed_header,header_good);
							if(completed_header==32'h010f0f08)begin sp_en<=1;state<=ST_HOLD;header_count<=0;header_prefix<=0;end
							else if(is_long_packet(completed_header[5:0]))begin
								lp_av_en<=(completed_header[5:0]==ref_dt);
								packet_is_ref<=(completed_header[5:0]==ref_dt);crc_header_ok<=header_good &&
                                    (RGB_LINE_BYTES==0 || completed_header[23:8]==RGB_LINE_BYTES) &&
                                    (!COMPACT || !header_count[0]);
								take=(completed_header[23:8]<available)?completed_header[11:8]:available;
								if(completed_header[5:0]==ref_dt)begin payload<=after_header;payload_dv<=valid_mask(take);end
								crc_take=({1'b0,completed_header[23:8]}+17'd2<available)?completed_header[11:8]+2:available;
								crc_next=COMPACT ? (header_count[1] ? rgb_seed : 16'hffff) :
                                    ((CHECK_CRC!=0) ? shared_crc : 16'hffff);
								crc_reg<=crc_next;
								crc_tail_remaining<=completed_header[9:8]+2-crc_take;
								payload_remaining<=completed_header[23:8]-take;
								if(completed_header[23:8]>take)state<=ST_PAYLOAD;
								else if({1'b0,completed_header[23:8]}+17'd2>available)state<=ST_CRC;
								else begin
									header_prefix<=after_header>>(crc_take*8);header_count<=available-crc_take;state<=ST_HEADER;
                                    if (RGB_LINE_BYTES == 0) begin
                                        long_packet_done <= 1;
                                        payload_crc_ok <= header_good && ((CHECK_CRC == 0) || (crc_next == 0));
                                    end else crc_check_pending<=1;
								end
							end else begin sp_en<=1;header_prefix<=after_header;header_count<=available;state<=ST_HEADER;end
						end
					 end
					 ST_PAYLOAD:begin
						take=(payload_remaining<BYTES)?payload_remaining[3:0]:BYTES;
						if(packet_is_ref)begin payload<=ordered_word;payload_dv<=valid_mask(take);end
						payload_remaining<=payload_remaining-take;
						if(payload_remaining<=BYTES)begin
							if(payload_remaining<=BYTES-2)begin
								header_prefix<=ordered_word>>(({1'b0,payload_remaining[1:0]}+3'd2)*8);
								header_count<=BYTES-payload_remaining-2;state<=ST_HEADER;
							end else begin
                                crc_tail_remaining<=payload_remaining[1:0]+2-BYTES;
                                state<=ST_CRC;
                            end
						end
					 end
                     ST_CRC:begin
                        header_prefix<=ordered_word>>(crc_tail_remaining*8);
                        header_count<=BYTES-crc_tail_remaining;state<=ST_HEADER;
                     end
					 default:state<=ST_SYNC;
					endcase
				end
			end
		end
	endgenerate

endmodule
