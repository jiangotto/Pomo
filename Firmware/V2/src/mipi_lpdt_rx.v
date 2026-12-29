// Copyright Yuhan Jiang 2026
// SPDX-License-Identifier: CERN-OHL-S-2.0
`timescale 1ns/1ps

// LPDT receiver. Keep the board-verified self-clocked bit frontend. Complete
// bytes cross to sys_clk. Short commands reach the register backend. Generic
// long packets expose raw bytes and CRC status while still consuming their payload.
module mipi_lpdt_rx (
    input wire clk, rst_n,
    input wire [1:0] lp_data0,
    output reg sp_en,
    output reg [5:0] dt,
    output reg [15:0] wc,
    output reg [1:0] vc,
    output reg event_valid,
    output reg [2:0] event_type,
    output reg [7:0] event_data,
    output reg [15:0] long_length
);
    // Mark (01/10) raises the recovered clock; Space (00) lowers it.
    // Capture Mark polarity on the rising edge, then consume it on the
    // falling edge, when the polarity register has a full half-cycle to settle.
    // Stop (11) also lowers XOR, but asynchronously resets the bit decoder.
    // Mailbox writes use the opposite edge and registered pending flags.
    wire lp_bit_clk;
    BUFG u_lp_bit_clock (.I(lp_data0[1]^lp_data0[0]), .O(lp_bit_clk));
    wire burst_rst_n = rst_n && (lp_data0 != 2'b11);
    reg mark_bit;
    always @(posedge lp_bit_clk) mark_bit<=lp_data0[1];

    localparam [1:0] ENTRY=0, COMMAND=1, DATA=2, IGNORE_BITS=3;
    reg [1:0] bit_state;
    reg [2:0] bit_count;
    reg [7:0] shift_byte;
    reg pending_entry, pending_data;
    wire [7:0] completed_byte = {mark_bit,shift_byte[7:1]};
    // Ignore the first LP10 entry Mark. The LP01 entry Mark begins command
    // reception, well after the asynchronous Stop reset has been released.
    always @(negedge lp_bit_clk or negedge burst_rst_n) begin
        if(!burst_rst_n) begin
            bit_state<=ENTRY; bit_count<=0;
            pending_entry<=0; pending_data<=0;
        end else begin
            pending_entry<=0; pending_data<=0;
            case(bit_state)
                ENTRY: if(!mark_bit) begin bit_state<=COMMAND; bit_count<=0; end
                COMMAND,DATA: begin
                    shift_byte<=completed_byte;
                    bit_count<=bit_count+1'b1;
                    if(bit_count==7) begin
                        if(bit_state==COMMAND) begin
                            bit_state <= completed_byte==8'h87 ? DATA : IGNORE_BITS;
                            pending_entry <= completed_byte==8'h87;
                        end else pending_data<=1;
                    end
                end
                default: ;
            endcase
        end
    end

    // A complete byte is held across the CDC until the next byte (at least
    // 400 ns at 25 ns Mark/Space). A successful LPDT command emits an entry
    // marker before any DSI header bytes. No physical-exit event can overwrite
    // the last byte; an unfinished packet is rejected at the next entry.
    reg [8:0] rx_mailbox;
    reg rx_toggle;
    // Deliver a completed byte on the NEXT Mark edge. Both the pending
    // flags and byte data were registered at Space, half a cycle earlier.
    // A physical exit Mark delivers the preceding complete byte; an incomplete
    // byte has no pending flag and Stop clears it. No raw LP level gates this
    // clock edge, avoiding a clock-versus-enable race after synthesis.
    always @(posedge lp_bit_clk or negedge rst_n) begin
        if(!rst_n) rx_toggle<=0;
        else if(pending_entry || pending_data) begin
            rx_mailbox<=pending_entry ? 9'h100 : {1'b0,shift_byte};
            rx_toggle<=!rx_toggle;
        end
    end
    (* ASYNC_REG="TRUE" *) reg [1:0] rx_toggle_sync;
    reg rx_seen;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin rx_toggle_sync<=0; rx_seen<=0; end
        else begin rx_toggle_sync<={rx_toggle_sync[0],rx_toggle}; rx_seen<=rx_toggle_sync[1]; end
    end
    wire rx_event = rx_toggle_sync[1] != rx_seen;
    wire rx_entry = rx_event && rx_mailbox[8];
    wire rx_byte_valid = rx_event && !rx_mailbox[8];
    wire [7:0] rx_byte = rx_mailbox[7:0];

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

    localparam [2:0] HEADER=0, BODY=1, CRC_LO=2, CRC_HI=3, IGNORE=4;
    reg [2:0] packet_phase;
    reg [1:0] header_count;
    reg [23:0] header;
    reg [15:0] payload_remaining;
    reg [15:0] crc;
    // One LP byte takes at least 400 ns, over ten 27 MHz cycles. Fold the
    // CRC over eight system cycles instead of a large parallel XOR network.
    reg [6:0] crc_pending;
    reg [2:0] crc_bits_left;
    wire crc_first_bit = rx_byte_valid && packet_phase==BODY;
    wire crc_input_bit = crc_first_bit ? rx_byte[0] : crc_pending[0];
    wire [15:0] crc_shift = (crc>>1)^((crc[0]^crc_input_bit)?16'h8408:16'h0000);
    wire crc_finished = rx_byte_valid && packet_phase==CRC_HI;
    // The CRC is unused while parsing a header. Reset at entry or after the
    // preceding footer, independently of the header/ECC decode muxes.
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin crc<=16'hffff; crc_bits_left<=0; end
        else if(rx_entry || crc_finished) begin crc<=16'hffff; crc_bits_left<=0; end
        else begin
            if(crc_first_bit || crc_bits_left!=0) crc<=crc_shift;
            if(crc_first_bit) crc_bits_left<=7;
            else if(crc_bits_left!=0) crc_bits_left<=crc_bits_left-1'b1;
        end
    end
    // Idle shifts are unobserved; avoid another clock-enable/reset domain.
    always @(posedge clk)
        crc_pending<=crc_first_bit ? rx_byte[7:1] : crc_pending>>1;
    reg packet_bad;
    // Generic long-packet events: 4=start (long_length is valid), 5=raw
    // payload byte, 6=done (event_data[0] is CRC validity), 2=receive error.
    // Payload arrives before CRC validation; consumers must wait for done.
    // Short packets do not emit long-packet events.
    // Data registers are written before their valid pulse; they need no reset.
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            packet_phase<=HEADER; header_count<=0;
            sp_en<=0; event_valid<=0; dt<=0; wc<=0; vc<=0;
        end else begin
            sp_en<=0; event_valid<=0;
            if(rx_entry) begin
                if(packet_phase==BODY || packet_phase==CRC_LO || packet_phase==CRC_HI) begin
                    event_valid<=1; event_type<=2; event_data<=0;
                end
                packet_phase<=HEADER; header_count<=0;
            end else begin
                if(rx_byte_valid) case(packet_phase)
                    HEADER: begin
                        header_count<=header_count+1'b1;
                        if(header_count!=3) header<={rx_byte,header[23:8]};
                        else if(rx_byte!=header_ecc(header)) begin
                            event_valid<=1; event_type<=2; event_data<=0; packet_phase<=IGNORE;
                        end else if(header[5:0]==6'h37) begin
                            // Set Maximum Return Packet Size can share Escape with
                            // the next read. ECC was checked above. Do not write registers.
                            header_count<=0;
                            packet_phase<=HEADER;
                        end else if((header[5:0]==6'h23) ||
                                    (header[5:0]==6'h06)) begin
                            sp_en<=1; dt<=header[5:0]; wc<=header[23:8];
                            vc<=header[7:6];
                        end else if(header[5:0]==6'h29) begin
                            if(header[23:8]==0) begin
                                event_valid<=1; event_type<=2; event_data<=0; packet_phase<=IGNORE;
                            end else begin
                                event_valid<=1; event_type<=4; event_data<=0; long_length<=header[23:8];
                                packet_phase<=BODY; payload_remaining<=header[23:8]; packet_bad<=0;
                            end
                        end else packet_phase<=IGNORE;
                    end
                    BODY: begin
                        if(crc_bits_left!=0) packet_bad<=1;
                        payload_remaining<=payload_remaining-1'b1;
                        event_data<=rx_byte;
                        event_valid<=1; event_type<=5;
                        if(payload_remaining==1) packet_phase<=CRC_LO;
                    end
                    CRC_LO: begin
                        packet_bad<=packet_bad || crc_bits_left!=0 || rx_byte!=crc[7:0]; packet_phase<=CRC_HI;
                    end
                    CRC_HI: begin
                        event_valid<=1; event_type<=6;
                        event_data<={7'd0,!packet_bad && rx_byte==crc[15:8]}; packet_phase<=HEADER;
                    end
                    default: ;
                endcase
            end
        end
    end
endmodule
