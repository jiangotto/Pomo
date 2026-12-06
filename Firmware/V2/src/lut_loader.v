// Copyright Yuhan Jiang 2026
// SPDX-License-Identifier: CERN-OHL-S-2.0
`timescale 1ns/1ps
`include "defines.vh"

// Receiver word-clock LUT backend for HS runtime uploads. LP does not write LUT.
// 23/60=A6 BEGIN, 23/61=N, 29 payloads, 23/63=00 COMMIT, 23/63=0C COMMIT and select AUTO LUT.
// The frontend supplies one decoded MI byte on payload[7:0].
module lut_loader (
    input wire clk, rst_n,
    input wire command_valid,
    input wire [1:0] command,
    input wire [7:0] value,
    input wire packet_start,
    input wire [15:0] packet_length,
    input wire [31:0] payload,
    input wire [3:0] payload_dv,
    input wire packet_done, packet_crc_ok,
    output wire write_enable,
    output reg [11:0] write_address,
    output wire [7:0] write_data,
    output wire valid,
    output wire commit_accepted,
    output wire select_autolut,
    output reg [5:0] last_phase
);
    reg loading, full, invalid, frames_set, packet_active;
    assign valid = !invalid;
    assign commit_accepted = command_valid && command == 2'd3 &&
        loading && full && frames_set && !packet_active &&
        (value == 0 || value == 8'h0C);
    assign select_autolut = commit_accepted && value == 8'h0C;
    wire data_write = loading && (packet_active || packet_start) && payload_dv[0];
    assign write_enable = data_write && !full;
    assign write_data = payload[7:0];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            loading <= 0; full <= 0; invalid <= 0; frames_set <= 0;
            packet_active <= 0;
            last_phase <= `LUT_FRAMES - 1'b1;
        end else begin
            if (loading && packet_start) begin
                packet_active <= 1;
                if (packet_active || packet_length == 0 || packet_length[1:0] != 0)
                    loading <= 0;
            end
            if (packet_done && packet_active) begin
                packet_active <= 0;
                if (!packet_crc_ok) loading <= 0;
            end
            if (data_write && full) loading <= 0;
            if (write_enable && &write_address) full <= 1;
            if (command_valid) case (command)
                2'd0: begin
                    if (value == 8'hA6) begin
                        loading <= 1; invalid <= 1; full <= 0;
                        frames_set <= 0; packet_active <= 0;
                    end else if (value == 0) begin
                        loading <= 0; packet_active <= 0;
                    end
                end
                2'd1: if (loading) begin
                    if (value >= 1 && value <= 64) begin
                        last_phase <= value[5:0] - 1'b1; frames_set <= 1;
                    end else loading <= 0;
                end
                2'd2: if (loading) loading <= 0; // Old 62/byte upload is retired.
                2'd3: if (loading) begin
                    if (commit_accepted) invalid <= 0;
                    loading <= 0;
                end
            endcase
        end
    end
    // The address is not observed before BEGIN, which explicitly clears it.
    always @(posedge clk) begin
        if (command_valid && command == 0 && value == 8'hA6) write_address <= 0;
        else if (write_enable) write_address <= write_address + 1'b1;
    end
endmodule
