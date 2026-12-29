`timescale 1ns/1ps
`include "defines.vh"

module test_pure_lut;
    reg clk = 0;
    always #5 clk = ~clk;
    reg rst = 1, vsync = 0, mode_valid = 0, reinit = 0;
    reg [3:0] mode = `MODE_PURE_LUT;
    reg [5:0] last_phase;
    reg [15:0] pixel_state;
    reg [3:0] input_gray;
    reg [1:0] lut_drive;
    wire [3:0] active_mode;
    wire epd_gdclk,epd_gdsp,epd_sdclk,epd_sdle,epd_sdce;
    wire [15:0] epd_data;

    pomo dut(
        .lut_last_phase(last_phase),
        .clk(clk), .sys_ready(1'b1), .rst(rst),
        .vin_vsync(vsync), .vin_hsync(1'b0), .vin_de(1'b0), .vin_pixel(4'd0),
        .mode_cmd_valid(mode_valid), .mode_cmd_value(mode), .reinit_cmd_valid(reinit),
        .status_fault_input(1'b0), .status_word(), .status_toggle(),
        .bi_den(1'b0), .bi_data(16'd0), .active_mode(active_mode),
        .bi_clk(), .bi_vsync(), .bi_de(), .bo_clk(), .bo_vsync(), .bo_de(), .bo_data(),
        .epd_gdclk(epd_gdclk), .epd_gdsp(epd_gdsp), .epd_sdclk(epd_sdclk),
        .epd_sdle(epd_sdle), .epd_data(epd_data), .epd_sdce(epd_sdce)
    );

    task next_frame;
        vsync = 1;
        @(negedge clk);
        vsync = 0;
        @(negedge clk);
    endtask

    // The on-demand protocol leaves the pixel clock and DSI clock lane running
    // while the data lane sends no VSS. State and panel outputs must hold.
    task pause_without_vsync(input [5:0] expected_phase);
        reg [15:0] held_state;
        begin
            repeat (2) @(negedge clk);
            #1;
            if (dut.init_state != 2 || dut.al_framecnt !== expected_phase)
                $fatal(1, "Pause disturbed state before idle: init=%0d phase=%0d",
                       dut.init_state, dut.al_framecnt);
            held_state = dut.proc_bo;
            repeat (1000) @(negedge clk);
            if (dut.init_state != 2 || active_mode != `MODE_PURE_LUT ||
                dut.al_framecnt !== expected_phase || dut.proc_bo !== held_state)
                $fatal(1, "Idle gap disturbed POMO or restarted initialization");
            if (epd_gdclk !== 1'b0 || epd_gdsp !== 1'b1 || epd_sdclk !== 1'b0 ||
                epd_sdle !== 1'b0 || epd_sdce !== 1'b1)
                $fatal(1, "EPD outputs were not held at the idle safe levels");
        end
    endtask

    task sample_pixel(input reg [3:0] gray);
        input_gray = gray;
        force dut.s4_active = 1'b1;
        #1;
        @(negedge clk);
        release dut.s4_active;
    endtask

    task check_auto_lut;
        integer phase;
        reg [15:0] next_pixel_state;
        last_phase = 2;
        mode = 4'hC;
        rst = 1;
        repeat (3) @(negedge clk);
        rst = 0;
        mode_valid = 1;
        @(negedge clk);
        mode_valid = 0;
        repeat (3) @(negedge clk);
        next_frame();
        repeat (`CLEAR_FRAMES + 1) next_frame();
        if (active_mode != 4'hC || dut.init_state != 2)
            $fatal(1, "Auto LUT mode did not enter normal operation");

        force dut.frame_valid = 1'b1;
        pixel_state = 16'hC00F;
        sample_pixel(4'hC);
        if (dut.proc_output != 0 || dut.proc_bo != 16'hC30C)
            $fatal(1, "White-to-light-gray should queue without mono drive");
        pixel_state = dut.proc_bo;
        next_frame();

        // Coalescing a same-half target must preserve the white source.
        sample_pixel(4'hD);
        if (dut.proc_output != 0 || dut.proc_bo != 16'hC30D)
            $fatal(1, "Same-half target update did not coalesce");
        pixel_state = dut.proc_bo;
        next_frame();

        repeat (59) begin
            sample_pixel(4'hD);
            next_frame();
            if (dut.autolut_start) $fatal(1, "Released before the 60-frame quiet window");
        end

        // A different pixel still changing restarts the whole screen's wait.
        pixel_state = 16'hC00F;
        sample_pixel(4'h0);
        if (dut.proc_output != 2'b01)
            $fatal(1, "Black/white transition lost its fast response");
        pixel_state = 16'hC30D;
        sample_pixel(4'hD);
        next_frame();
        if (dut.autolut_start) $fatal(1, "Activity on another pixel did not block release");

        repeat (59) begin
            sample_pixel(4'hD);
            next_frame();
            if (dut.autolut_start) $fatal(1, "Quiet window did not restart");
        end
        sample_pixel(4'hD);
        next_frame();
        if (!dut.autolut_start || dut.proc_output != 0 || dut.proc_bo != 16'hCCFD)
            $fatal(1, "Quiet release failed to freeze the expected source and target");
        next_pixel_state = dut.proc_bo;
        pixel_state = next_pixel_state;
        for (phase = 0; phase < 3; phase = phase + 1) begin
            next_frame();
            lut_drive = phase + 1;
            sample_pixel(4'h0);
            if (dut.ram_addr_rd !== {phase[5:0], 4'hD, 4'hF} ||
                dut.proc_output != lut_drive)
                $fatal(1, "Wrong Auto LUT phase or mid-waveform retarget");
            if (phase < 2 && dut.proc_bo != next_pixel_state)
                $fatal(1, "Auto LUT did not hold the active transition");
        end
        if (dut.proc_bo != 16'hC00D) $fatal(1, "Final phase did not settle target");
        release dut.frame_valid;
    endtask

    task play(input integer frames, input bit request_reinit);
        integer phase;
        reg [15:0] captured;
        last_phase = frames - 1;
        rst = 1;
        repeat (3) @(negedge clk);
        rst = 0;
        mode_valid = 1;
        @(negedge clk);
        mode_valid = 0;
        repeat (3) @(negedge clk);
        next_frame();
        repeat (`CLEAR_FRAMES + 1) next_frame();
        if (active_mode != `MODE_PURE_LUT || dut.al_framecnt != 0 || dut.init_state != 2)
            $fatal(1, "First normal frame did not open target capture");

        pixel_state = {`MODE_PURE_LUT, 8'd0, 4'hf};
        input_gray = 4'd7;
        lut_drive = 2'b10;
        #1;
        if (dut.proc_output != 0) $fatal(1, "Capture drove the panel");
        captured = dut.proc_bo;
        pixel_state = captured;
        pause_without_vsync(0);

        for (phase = 0; phase < frames; phase = phase + 1) begin
            next_frame();
            input_gray = (phase % 2) ? 4'd0 : 4'd2;
            lut_drive = phase % 4;
            if (request_reinit && phase == 0) begin
                reinit = 1;
                @(negedge clk);
                reinit = 0;
            end
            #1;
            if (dut.init_state != 2 || dut.ram_addr_rd !== {phase[5:0], 4'd7, 4'hf})
                $fatal(1, "Wrong phase/address for %0d-frame LUT at phase %0d", frames, phase);
            if (dut.proc_output !== lut_drive)
                $fatal(1, "Panel output did not follow the LUT at phase %0d", phase);
            if (phase != frames - 1 && dut.proc_bo !== captured)
                $fatal(1, "Input changed the locked transition mid-waveform");
        end
        pixel_state = dut.proc_bo;
        pause_without_vsync(0);
        next_frame();
        if (request_reinit) begin
            if (dut.init_state != 1) $fatal(1, "Reinit did not start at the boundary");
        end else if (dut.ram_addr_rd !== {6'd0, 4'd2, 4'd7})
            $fatal(1, "The next transition did not start from the completed target");
    endtask

    // Exercise the real frame accumulator near the selected raster boundary.
    // Only pixel production and the previous count are stubbed. Feed the
    // final pixel through the counter and leave room for the registered check.
    task check_snapshot(input integer count, input bit busy, input bit fault,
                        input [3:0] expected);
        reg [7:0] old_seq;
        reg old_toggle;
        begin
            old_seq = dut.status_word[7:0];
            old_toggle = dut.status_toggle;
            force dut.frame_valid = 1'b1;
            force dut.s4_active = 1'b1;
            force dut.pixel_busy = busy;
            force dut.status_fault_input = fault;
            dut.active_count = count - 1;
            @(negedge clk);
            force dut.s4_active = 1'b0;
            force dut.pixel_busy = 1'b0;
            force dut.status_fault_input = 1'b0;
            repeat (3) @(negedge clk);
            next_frame();
            if (dut.status_word !== {expected, old_seq + 8'd1} ||
                dut.status_toggle !== ~old_toggle || dut.active_count !== 0)
                $fatal(1, "Frame count=%0d busy=%b fault=%b expected=%h got=%h",
                       count, busy, fault, expected, dut.status_word);
        end
    endtask

    task check_geometry;
        integer total;
        begin
            total = `DEFAULT_HACT * `DEFAULT_VACT;
            rst = 1;
            mode_valid = 0;
            reinit = 0;
            repeat (3) @(negedge clk);
            rst = 0;
            repeat (3) @(negedge clk);
            next_frame();
            repeat (`CLEAR_FRAMES + 1) next_frame();
            if (dut.init_state !== 2 || dut.ACTIVE_PIXELS != total)
                $fatal(1, "Invalid initialization or raster");
            check_snapshot(total - 1, 0, 0, 4'h6);
            check_snapshot(total,     0, 0, 4'hA);
            check_snapshot(total + 1, 0, 0, 4'h6);
            check_snapshot(total,     1, 0, 4'h2);
            check_snapshot(total,     0, 1, 4'h6);
            check_snapshot(total,     0, 0, 4'hA);
            $display("FRAME_STATUS_PASS %0d x %0d", `DEFAULT_HACT, `DEFAULT_VACT);
        end
    endtask

    initial begin
        force dut.s3_bi_pixel = pixel_state;
        force dut.s4_bi_pixel = pixel_state;
        force dut.s4_proc_vin = input_gray;
        force dut.s4_lut_rd = lut_drive;
        play(1, 0);
        play(64, 1);
        check_auto_lut();
        check_geometry();
        $display("AUTO_LUT_PASS");
        $display("PURE_LUT_PASS");
        $finish;
    end
endmodule
