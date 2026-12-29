`timescale 1ns/1ps
// Check actual Lane 0 symbols, including a publication during transmission.
module test_dcs_response;
    reg clk = 0, rst_n = 0, request = 0, publish = 0, hs = 0;
    reg [11:0] status = 12'h400;
    reg [1:0] host = 3;
    wire [11:0] snapshot;
    wire [1:0] tx;
    wire oe, rx, busy;
    always #4 clk = ~clk;

    mipi_status_cdc cdc(.clk_dst(clk), .rst_n(rst_n), .status_word(status),
        .status_toggle(publish), .status_snapshot(snapshot));
    mipi_lp_readback dut(.clk(clk), .rst_n(rst_n), .snapshot(snapshot),
        .req_toggle(request), .hs_en(hs), .lp_rx(host),
        .lp_tx(tx), .lp_tx_oe(oe), .rx_enable(rx), .busy(busy));

    function automatic [7:0] ecc(input [23:0] d);
        ecc = {2'b00, ^(d & 24'heffc00), ^(d & 24'hdf03f0), ^(d & 24'hb8e38e),
               ^(d & 24'h749a6d), ^(d & 24'hf2555b), ^(d & 24'hf12cb7)};
    endfunction

    task automatic drive(input [1:0] symbol, input integer cycles);
        host = symbol;
        repeat(cycles) begin
            @(posedge clk);
            if (oe !== 0 || rx !== 1) $fatal(1, "FPGA drove during host phase");
        end
    endtask

    task automatic check(input [1:0] symbol, input integer cycles);
        repeat(cycles) begin
            @(posedge clk);
            if (oe !== 1 || rx !== 0 || tx !== symbol)
                $fatal(1, "Expected LP%b while transmitting, got %b OE=%b", symbol, tx, oe);
        end
    endtask

    task automatic response(input [11:0] value, input [7:0] flags);
        reg [39:0] packet;
        integer i;
        packet[31:0] = {value[7:0], flags, 8'h22, 8'h87};
        packet[39:32] = ecc(packet[31:8]);
        @(negedge clk);
        status = value;
        publish = ~publish;
        drive(3, 6);
        if (snapshot !== value) $fatal(1, "lost publication");
        @(negedge clk);
        request = ~request;
        drive(3, 12);
        drive(2, 7); drive(0, 7); drive(2, 7);
        host = 0;
        @(posedge oe);
        check(0, 35); check(2, 7); check(3, 16);
        check(2, 7); check(0, 7); check(1, 7); check(0, 7);
        for (i=0; i<40; i=i+1) begin
            if (i == 10) begin
                status = ~value;
                publish = ~publish;
            end
            check(packet[i] ? 2 : 1, 3);
            check(0, 4);
        end
        check(2, 7); check(3, 7);
        check(2, 7); check(0, 7); check(2, 7); check(0, 28);
        drive(0, 35); drive(2, 7); drive(3, 12);
        if (busy !== 0) $fatal(1, "turnaround did not finish");
    endtask

    initial begin
        repeat(4) @(negedge clk);
        if (snapshot !== 12'h400) $fatal(1, "reset must report fault");
        rst_n = 1;
        response(12'haff, 8'ha9);
        response(12'h200, 8'h21);
        response(12'h601, 8'h61);
        response(12'h302, 8'h31);
        $display("DCS_RESPONSE_PASS");
        $finish;
    end
    initial begin #50000; $fatal(1, "timeout"); end
endmodule
