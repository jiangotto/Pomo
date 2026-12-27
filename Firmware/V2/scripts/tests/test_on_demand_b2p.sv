`timescale 1ns/1ps

// Two complete video frames separated by data-lane LP idle. Clocks stay on,
// matching the on-demand protocol where the DSI clock lane remains HS.
module test_on_demand_b2p;
    reg clk_byte=0, clk_pixel=0, rst=0;
    always #7.936508 clk_byte=~clk_byte;
    always #5.952381 clk_pixel=~clk_pixel;

    reg sp_en=0, lp_av=0;
    reg [5:0] sp_dt=0, dt=0;
    reg [15:0] wc=0;
    reg [31:0] payload=0;
    reg [3:0] payload_dv=0;
    wire vsync,hsync,de,fault;
    wire [23:0] pixel;

    mipi_b2p_custom #(.LANES(2),.HSYNC_WIDTH(4),.VSYNC_LINES(2)) dut(
        .clk_byte(clk_byte),.rst_n_byte(rst),
        .i_sp_en(sp_en),.i_sp_dt(sp_dt),.i_lp_av_en(lp_av),.i_dt(dt),
        .i_wc(wc),.i_payload(payload),.i_payload_dv(payload_dv),
        .i_stream_reset(1'b0),.clk_pixel(clk_pixel),.rst_n_pixel(rst),
        .o_vsync(vsync),.o_hsync(hsync),.o_de(de),.o_pixel(pixel),
        .o_stream_fault(fault)
    );

    integer sent=0,received=0,vs_rises=0;
    reg vsync_d=0;
    function automatic [7:0] sample(input integer pos);
        sample=(pos*37+pos/17+11)&255;
    endfunction
    always @(posedge clk_pixel) if(rst) begin
        vsync_d<=vsync;
        if(vsync && !vsync_d) vs_rises<=vs_rises+1;
        if(de) begin
            if(pixel!=={sample(received*3+2),sample(received*3+1),sample(received*3)})
                $fatal(1,"pixel mismatch at %0d got=%06x",received,pixel);
            received=received+1;
        end
    end

    task automatic short_packet(input [5:0] packet_dt);
        begin
            @(negedge clk_byte);sp_en=1;sp_dt=packet_dt;
            @(negedge clk_byte);sp_en=0;
        end
    endtask

    task automatic rgb_line(input integer line_bytes);
        integer pos,n,k;
        begin
            pos=0;
            @(negedge clk_byte);lp_av=1;dt=6'h3e;wc=line_bytes;payload=0;payload_dv=0;
            @(negedge clk_byte);lp_av=0;
            while(pos<line_bytes) begin
                n=(line_bytes-pos>4)?4:line_bytes-pos;
                payload=0;
                for(k=0;k<n;k=k+1)payload[k*8+:8]=sample(sent+pos+k);
                payload_dv=(1<<n)-1;
                pos=pos+n;
                @(negedge clk_byte);
            end
            payload_dv=0;payload=0;
            sent=sent+line_bytes;
        end
    endtask

    task automatic frame;
        begin
            short_packet(6'h01);       // VSS is also the first HSS.
            short_packet(6'h21);       // Complete VSYNC_LINES=2.
            short_packet(6'h21);rgb_line(24);
            short_packet(6'h21);rgb_line(24);
            short_packet(6'h11);       // VSE.
        end
    endtask

    task automatic idle_data_lanes;
        begin
            @(negedge clk_byte);
            sp_en=0;lp_av=0;payload_dv=0;
            repeat(10000)@(posedge clk_pixel);
            if(vsync!==0 || hsync!==0 || de!==0 || fault!==0)
                $fatal(1,"outputs not idle: vs=%b hs=%b de=%b fault=%b",vsync,hsync,de,fault);
        end
    endtask

    initial begin
        repeat(8)@(negedge clk_byte);rst=1;repeat(12)@(negedge clk_byte);
        frame();
        repeat(500)@(posedge clk_pixel);
        if(received!=16)$fatal(1,"first frame returned %0d pixels",received);
        idle_data_lanes();
        frame();
        repeat(500)@(posedge clk_pixel);
        if(fault)$fatal(1,"fault after resumed frame");
        if(vs_rises!=2)$fatal(1,"vsync count %0d",vs_rises);
        if(received!=32)$fatal(1,"two frames returned %0d pixels",received);
        $display("ON_DEMAND_B2P_PASS frames=2 pixels=%0d",received);
        $finish;
    end
    initial begin #10000000;$fatal(1,"timeout");end
endmodule
