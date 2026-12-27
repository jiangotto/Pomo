`timescale 1ns/1ps

// Read-only waveform ROM regression.  The tests observe the real
// Gowin_SDPB_LUT16 instance through wvfmlut.dout and its initialized BSRAM
// arrays; no DUT signal is overridden.
module test_wvfmlut_rom;
    reg clk = 0;
    always #5 clk = ~clk;

    reg rst = 1;
    reg en = 0;
    reg [13:0] addr = 0;
    wire [1:0] dout;

    wvfmlut dut (
        .clk (clk),
        .rst (rst),
        .en  (en),
        .addr(addr),
        .dout(dout)
    );

    function automatic [13:0] lut_address(
        input integer word_address,
        input [1:0] source_lane
    );
        lut_address = (word_address << 2) | source_lane;
    endfunction

    // Check the byte that the two nibble BSRAMs hold for one ROM word.
    // Gowin_SDPB_LUT16 uses 4-bit ports, so sdpb_inst_0 supplies bits 3:0
    // and sdpb_inst_1 supplies bits 7:4 for each of the 4096 ROM words.
    task automatic check_init_word(
        input integer word_address,
        input [7:0] expected
    );
        reg [3:0] low_nibble;
        reg [3:0] high_nibble;
        begin
            low_nibble = dut.bram_rom0.sdpb_inst_0.ram_MEM[(word_address * 4) +: 4];
            high_nibble = dut.bram_rom0.sdpb_inst_1.ram_MEM[(word_address * 4) +: 4];
            if ({high_nibble, low_nibble} !== expected)
                $fatal(1,
                    "INIT RAM mismatch at word 0x%03x: got 0x%02x expected 0x%02x",
                    word_address, {high_nibble, low_nibble}, expected);
        end
    endtask

    // The selected addresses cover zero, nonzero entries in both nibble RAMs,
    // all four source lanes, and transitions through codes 00, 01 and 10.
    task automatic check_init_image;
        begin
            check_init_word(12'h000, 8'h00);
            check_init_word(12'h038, 8'h02);
            check_init_word(12'h078, 8'h0A);
            check_init_word(12'h0F9, 8'h2A);
            check_init_word(12'h4B7, 8'h1A);
            check_init_word(12'h60B, 8'h16);
            check_init_word(12'h800, 8'h55);
            check_init_word(12'hFFF, 8'h00);
            $display("WVFMLUT_INIT_PASS words=8");
        end
    endtask

    task automatic check_write_port_grounded;
        begin
            if (dut.bram_rom0.clka !== 1'b0 ||
                dut.bram_rom0.cea !== 1'b0 ||
                dut.bram_rom0.reseta !== 1'b0 ||
                dut.bram_rom0.ada !== 12'd0 ||
                dut.bram_rom0.din !== 8'd0)
                $fatal(1, "Gowin_SDPB_LUT16 write port is not tied low");
            $display("WVFMLUT_WRITE_PORT_LOW_PASS");
        end
    endtask

    task automatic check_byte(
        input integer word_address,
        input [7:0] expected
    );
        integer lane;
        reg [1:0] expected_lane;
        begin
            for (lane = 0; lane < 4; lane = lane + 1) begin
                @(negedge clk);
                rst = 1'b0;
                en = 1'b1;
                addr = lut_address(word_address, lane[1:0]);
                @(posedge clk);
                #1;
                expected_lane = (expected >> (2 * lane)) & 2'b11;
                if (dout !== expected_lane)
                    $fatal(1,
                        "B-port read mismatch at word 0x%03x lane %0d: got %b expected %b",
                        word_address, lane, dout, expected_lane);
            end
        end
    endtask

    initial begin
        reg [1:0] held_value;
        reg [13:0] next_address;

        #1;
        check_init_image();
        check_write_port_grounded();

        // Reset clears only the synchronous B-port output registers.
        addr = lut_address('h4B7, 2'd2); // expected value 01
        en = 1'b1;
        rst = 1'b1;
        @(posedge clk);
        #1;
        if (dout !== 2'b00)
            $fatal(1, "Synchronous reset did not clear dout: got %b", dout);

        // Present the first real address at a falling edge.  The old output
        // must remain visible until the following rising edge, which loads
        // the ROM byte and selects source lane 0 in the same pipeline stage.
        @(negedge clk);
        rst = 1'b0;
        en = 1'b1;
        next_address = lut_address('h60B, 2'd0); // expected value 10
        addr = next_address;
        #1;
        if (dout !== 2'b00)
            $fatal(1, "Read changed before the clock edge: got %b", dout);
        @(posedge clk);
        #1;
        if (dout !== 2'b10)
            $fatal(1, "First synchronous read returned %b, expected 10", dout);
        held_value = dout;

        // Change the address between clocks.  dout must not have a
        // combinational path from addr and must retain the previous result
        // until the next rising edge.
        @(negedge clk);
        next_address = lut_address('h4B7, 2'd2); // expected value 01
        addr = next_address;
        #1;
        if (dout !== held_value)
            $fatal(1, "Address change affected dout before the clock edge");
        @(posedge clk);
        #1;
        if (dout !== 2'b01)
            $fatal(1, "One-cycle read returned %b, expected 01", dout);

        @(negedge clk);
        addr = lut_address('h038, 2'd0); // expected value 10
        #1;
        if (dout !== 2'b01)
            $fatal(1, "Sequential read changed before the clock edge");
        @(posedge clk);
        #1;
        if (dout !== 2'b10)
            $fatal(1, "Sequential read returned %b, expected 10", dout);
        $display("WVFMLUT_LATENCY_PASS");

        // CEB low holds both the ROM output register and the byte selector.
        @(negedge clk);
        en = 1'b0;
        addr = lut_address('h60B, 2'd0); // expected value 10
        @(posedge clk);
        #1;
        if (dout !== 2'b10)
            $fatal(1, "Disabled read changed dout: got %b", dout);
        @(negedge clk);
        addr = lut_address('h800, 2'd2); // expected value 01
        @(posedge clk);
        #1;
        if (dout !== 2'b10)
            $fatal(1, "Disabled read followed addr: got %b", dout);
        @(negedge clk);
        en = 1'b1;
        @(posedge clk);
        #1;
        if (dout !== 2'b01)
            $fatal(1, "Re-enabled read returned %b, expected 01", dout);
        $display("WVFMLUT_ENABLE_HOLD_PASS");

        // Reassert reset, then verify the built-in waveform is still present.
        @(negedge clk);
        rst = 1'b1;
        addr = lut_address('h4B7, 2'd2);
        @(posedge clk);
        #1;
        if (dout !== 2'b00)
            $fatal(1, "Second reset did not clear dout: got %b", dout);
        @(negedge clk);
        rst = 1'b0;
        @(posedge clk);
        #1;
        if (dout !== 2'b01)
            $fatal(1, "Built-in waveform lost after reset: got %b", dout);

        // Sweep all four 2-bit lanes of representative initialized bytes
        // through the actual B read port.
        check_byte('h000, 8'h00);
        check_byte('h038, 8'h02);
        check_byte('h078, 8'h0A);
        check_byte('h0F9, 8'h2A);
        check_byte('h4B7, 8'h1A);
        check_byte('h60B, 8'h16);
        check_byte('h800, 8'h55);
        check_byte('hFFF, 8'h00);
        $display("WVFMLUT_B_PORT_PASS");

        // Reading through B never writes the grounded A port.
        check_init_image();
        $display("WVFMLUT_ROM_PASS");
        $finish;
    end
endmodule
