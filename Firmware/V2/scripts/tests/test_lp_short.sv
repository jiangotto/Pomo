`timescale 1ns/1ps
module test_lp_short;
    GSR GSR(.GSRI(1'b1));
    reg clk=0, rst_n=0, pixel_clk=0, run_pixel=0, pixel_rst_n=0;
    reg [1:0] lines=3;
    always #18.518 clk=~clk;
    always #5.952381 if(run_pixel) pixel_clk=~pixel_clk;
    wire sp, mode_write;
    wire [5:0] dt;
    wire [15:0] wc;
    wire [3:0] mode_value;
    reg [3:0] mode=8;
    integer commands=0, symbol_index=0, mode_writes=0, previous_mode_writes;
    mipi_lpdt_rx rx(.clk(clk),.rst_n(rst_n),.lp_data0(lines),
        .sp_en(sp),.dt(dt),.wc(wc),.event_valid(),.event_type(),.event_data(),.long_length());
    // No forwarded byte clock during initialization.
    tcon_regs controls(.rst_n(rst_n),.sys_clk(clk),.byte_clk(1'b0),
        .pixel_clk(pixel_clk),.pixel_rst_n(pixel_rst_n),.mode_pixel_ready(pixel_rst_n),
        .sp_en(1'b0),.ecc_ok(1'b0),.dt(6'd0),.wc(16'd0),
        .lp_sp_en(sp),.lp_dt(dt),.lp_wc(wc),
        .mode_write(mode_write),.mode_value(mode_value),
        .panel_power(),.reinit_request(),
        .hs_control_accepted(),.hs_retrain_request());
    always @(posedge clk) if(sp) commands=commands+1;
    always @(posedge pixel_clk or negedge pixel_rst_n)
        if(!pixel_rst_n) begin mode<=8; mode_writes<=0; end
        else if(mode_write) begin mode<=mode_value; mode_writes<=mode_writes+1; end
    function automatic [7:0] ecc(input [23:0] d);
        ecc={2'd0, ^(d&24'heffc00), ^(d&24'hdf03f0), ^(d&24'hb8e38e),
             ^(d&24'h749a6d), ^(d&24'hf2555b), ^(d&24'hf12cb7)};
    endfunction
    task automatic symbol(input [1:0] v);
        begin
            lines=v; symbol_index=symbol_index+1;
            #(25+(symbol_index%3)*7);
            if(v==0 && symbol_index%37==0) #500;
        end
    endtask
    task automatic octet(input [7:0] b);
        integer i;
        for(i=0;i<8;i=i+1)begin symbol(b[i]?2:1);symbol(0);end
    endtask
    task automatic enter(input [7:0] command=8'h87);
        begin symbol(3);#300;symbol(2);symbol(0);symbol(1);symbol(0);octet(command);end
    endtask
    task automatic leave;
        begin symbol(2);symbol(3);#1200;end
    endtask
    task automatic header(input [23:0] h, input bit bad=0);
        begin octet(h[7:0]);octet(h[15:8]);octet(h[23:16]);octet(ecc(h)^bad);end
    endtask
    initial begin
        #200;rst_n=1;#300;
        enter();header(24'h0b5023);leave();
        if(commands!=1 || wc!=16'h0b50)$fatal(1,"FASTGREY short command lost");
        run_pixel=1;pixel_rst_n=1;repeat(16)@(negedge pixel_clk);
        if(mode!=11)$fatal(1,"startup mode not replayed");
        pixel_rst_n=0;repeat(4)@(negedge pixel_clk);pixel_rst_n=1;
        repeat(16)@(negedge pixel_clk);
        if(mode!=11)$fatal(1,"video reset lost mode");
        // Multiple short headers in one burst remain supported.
        enter();header(24'h085023);header(24'h0a5023);leave();
        repeat(16)@(negedge pixel_clk);
        if(commands!=3 || mode!=10)$fatal(1,"consecutive short headers failed");
        enter();header(24'h0c5023,1);leave();
        enter(8'h78);header(24'h0c5023);leave();
        // A long packet and its payload must never become short commands.
        enter();header(24'h000429);header(24'h0c5023);leave();
        if(commands!=3)$fatal(1,"invalid packet accepted");
        enter();header(24'h0e5023);leave();
        if(commands!=4)$fatal(1,"receiver did not recover after ignored packet");
        repeat(16)@(negedge pixel_clk);
        if(mode!=14)$fatal(1,"Pure LUT mode command lost");
        // Truncated byte + exit Mark is not a complete packet.
        enter();octet(8'h23);symbol(1);symbol(0);leave();
        if(commands!=4)$fatal(1,"truncated packet accepted");
        // LP upload was never supported. Keep a decoder guard that retired
        // register numbers cannot alias the retained mode command on this path;
        // real legacy HS upload controls are covered by test_hs_commands.
        previous_mode_writes=mode_writes;
        enter();header(24'ha66023);header(24'h1e6123);header(24'h0c6323);leave();
        repeat(16)@(negedge pixel_clk);
        if(commands!=7)$fatal(1,"Retired LP short headers were not delivered");
        if(mode!=14 || mode_writes!=previous_mode_writes)
            $fatal(1,"LP decoder aliased a retired register number to mode write");
        $display("LP_SHORT_PASS: self-clock, stopped HS clock, mode replay, ECC, long rejection");
        $finish;
    end
    initial begin #1000000;$fatal(1,"timeout");end
endmodule
