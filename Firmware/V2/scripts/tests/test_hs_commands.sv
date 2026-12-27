`timescale 1ns/1ps
module test_hs_commands;
    reg sys_clk=0, byte_clk=0, pixel_clk=0, rst_n=0, pixel_rst_n=0;
    always #18.518 sys_clk=~sys_clk;
    always #8.320 byte_clk=~byte_clk;
    always #5.952 pixel_clk=~pixel_clk;

    reg sp_en=0, ecc_ok=1;
    reg [5:0] dt=6'h23;
    reg [15:0] wc=0;
    wire mode_write, panel_power, reinit_request, hs_control_accepted;
    wire retrain_pulse;
    wire [3:0] mode_value;
    integer accepted_count=0, retrain_count=0, mode_writes=0, reinit_count=0, legacy_pulses=0;
    reg [3:0] mode=4'h8;

`ifdef TEST_TCON_LEGACY_PORTS
    // Compile this same regression against the pre-removal tcon_regs to prove
    // that it detects the retired lut_command_valid side effect.
    wire legacy_command_valid;
    wire [1:0] legacy_command;
    wire [7:0] legacy_value;
    tcon_regs dut(
        .rst_n(rst_n),.sys_clk(sys_clk),.byte_clk(byte_clk),
        .pixel_clk(pixel_clk),.pixel_rst_n(pixel_rst_n),.mode_pixel_ready(pixel_rst_n),
        .sp_en(sp_en),.ecc_ok(ecc_ok),.dt(dt),.wc(wc),
        .lut_select_autolut(1'b0),.lp_sp_en(1'b0),.lp_dt(6'd0),.lp_wc(16'd0),
        .mode_write(mode_write),.mode_value(mode_value),.panel_power(panel_power),
        .reinit_request(reinit_request),.hs_control_accepted(hs_control_accepted),
        .lut_command_valid(legacy_command_valid),.lut_command(legacy_command),.lut_value(legacy_value)
    );
    always @(posedge byte_clk or negedge rst_n)
        if(!rst_n) legacy_pulses<=0;
        else if(legacy_command_valid) legacy_pulses<=legacy_pulses+1;
    assign retrain_pulse=hs_control_accepted;
`else
    wire hs_retrain_request;
    tcon_regs dut(
        .rst_n(rst_n),.sys_clk(sys_clk),.byte_clk(byte_clk),
        .pixel_clk(pixel_clk),.pixel_rst_n(pixel_rst_n),.mode_pixel_ready(pixel_rst_n),
        .sp_en(sp_en),.ecc_ok(ecc_ok),.dt(dt),.wc(wc),
        .lp_sp_en(1'b0),.lp_dt(6'd0),.lp_wc(16'd0),
        .mode_write(mode_write),.mode_value(mode_value),.panel_power(panel_power),
        .reinit_request(reinit_request),.hs_control_accepted(hs_control_accepted),
        .hs_retrain_request(hs_retrain_request)
    );
    assign retrain_pulse=hs_retrain_request;
`endif

    always @(posedge byte_clk or negedge rst_n)
        if(!rst_n) begin accepted_count<=0; retrain_count<=0; end
        else begin
            if(hs_control_accepted) accepted_count<=accepted_count+1;
            if(retrain_pulse) retrain_count<=retrain_count+1;
        end

    always @(posedge pixel_clk or negedge rst_n)
        if(!rst_n) begin mode<=4'h8; mode_writes<=0; reinit_count<=0; end
        else if(!pixel_rst_n) begin mode<=4'h8; mode_writes<=0; end
        else begin
            if(mode_write) begin mode<=mode_value; mode_writes<=mode_writes+1; end
            if(reinit_request) reinit_count<=reinit_count+1;
        end

    task automatic send_hs(input [15:0] command_word, input integer expected_accept,
                           input integer expected_retrain);
        integer accepted_before, retrain_before;
        begin
            accepted_before=accepted_count;
            retrain_before=retrain_count;
            @(negedge byte_clk);
            dt=6'h23;ecc_ok=1;wc=command_word;sp_en=1;
            #1;
            if(hs_control_accepted!==expected_accept[0])
                $fatal(1,"Unexpected hs_control_accepted for wc=%04x",command_word);
            if(retrain_pulse!==expected_retrain[0])
                $fatal(1,"Unexpected hs_retrain_request for wc=%04x",command_word);
            if(!expected_accept && wc[7:2]!=6'h18)
                $fatal(1,"Retired vector does not match the old upload decoder: wc=%04x",command_word);
            @(negedge byte_clk);
            sp_en=0;
            repeat(24) @(posedge sys_clk);
            if(accepted_count!==accepted_before+expected_accept)
                $fatal(1,"Accepted-control pulse count mismatch for wc=%04x",command_word);
            if(retrain_count!==retrain_before+expected_retrain)
                $fatal(1,"Retrain pulse count mismatch for wc=%04x",command_word);
        end
    endtask

    integer old_mode_writes, old_reinit_count, old_accepted_count;
    integer expected_mode_writes;
    reg old_panel_power;
    initial begin
        repeat(8) @(negedge sys_clk);
        rst_n=1;pixel_rst_n=1;
        repeat(16) @(negedge pixel_clk);
        if(panel_power!==1'b1 || mode_writes!=0 || reinit_count!=0 || accepted_count!=0)
            $fatal(1,"Unexpected reset state");

        send_hs(16'h0b50,1,1);
        if(mode!==4'hb || mode_writes!=1)
            $fatal(1,"HS 50 0B did not update FASTGREY mode");
        send_hs(16'h0e50,1,1);
        if(mode!==4'he || mode_writes!=2)
            $fatal(1,"HS 50 0E did not update Pure LUT mode");
        expected_mode_writes=2;

        // Repeating the retained mode is accepted by the register bank but
        // must not request another PHY IODELAY scan.
`ifndef TEST_TCON_LEGACY_PORTS
        send_hs(16'h0e50,1,0);
        if(mode!==4'he || mode_writes!=3)
            $fatal(1,"Idempotent HS 50 0E replay did not remain in Pure LUT");
        expected_mode_writes=3;
`endif

        send_hs(16'h0051,1,1);
        if(panel_power!==1'b0 || mode_writes!=expected_mode_writes || reinit_count!=0)
            $fatal(1,"HS 51 00 did not enter standby cleanly");
        send_hs(16'h0151,1,1);
        if(panel_power!==1'b1 || mode_writes!=expected_mode_writes || reinit_count!=0)
            $fatal(1,"HS 51 01 did not restore power cleanly");

        send_hs(16'ha552,1,1);
        if(reinit_count!=1 || panel_power!==1'b1 || mode_writes!=expected_mode_writes || mode!==4'he)
            $fatal(1,"HS 52 A5 did not request reinitialization cleanly");

        old_mode_writes=mode_writes;old_reinit_count=reinit_count;
        old_accepted_count=accepted_count;old_panel_power=panel_power;
        send_hs(16'ha660,0,0);
        send_hs(16'h1e61,0,0);
        send_hs(16'h0c63,0,0);
        send_hs(16'h0063,0,0);
        repeat(16) @(posedge sys_clk);

        if(legacy_pulses!=0)
            $fatal(1,"Retired upload command produced legacy output");
        if(mode_writes!=old_mode_writes || mode!==4'he)
            $fatal(1,"Retired HS command changed display mode");
        if(reinit_count!=old_reinit_count)
            $fatal(1,"Retired HS command requested reinitialization");
        if(panel_power!==old_panel_power)
            $fatal(1,"Retired HS command changed panel power");
        if(accepted_count!=old_accepted_count)
            $fatal(1,"Retired HS command was accepted as a control packet");
        if(retrain_count!=5)
            $fatal(1,"Retired HS command requested PHY retraining");

        $display("HS_COMMANDS_PASS");
        $finish;
    end
    initial begin #1000000;$fatal(1,"timeout");end
endmodule
