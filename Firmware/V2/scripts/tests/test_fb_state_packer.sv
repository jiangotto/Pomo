`timescale 1ns/1ps
module test_packer_opt;
    reg rst_n=0,wclk=0,rclk=0,wde=0,rde=0,rden=0;
    reg [15:0] wd=0,rd=0;reg [3:0] mode=8;
    always #3 wclk=~wclk;
    always #5 rclk=~rclk;
    wire cwde,rwde,crde,rrde,cden,refden;
    wire [15:0] cwd,rwd,cd,refd;
    fb_state_packer c(.rst_n(rst_n),.state_mode(mode),.pixel_wr_clk(wclk),.pixel_wr_de(wde),
        .pixel_wr_data(wd),.packed_wr_de(cwde),.packed_wr_data(cwd),.pixel_rd_clk(rclk),
        .pixel_rd_de(rde),.packed_rd_de(crde),.packed_rd_den(rden),.packed_rd_data(rd),
        .pixel_rd_den(cden),.pixel_rd_data(cd));
    fb_packer_reference r(.rst_n(rst_n),.state_mode(mode),.pixel_wr_clk(wclk),.pixel_wr_de(wde),
        .pixel_wr_data(wd),.packed_wr_de(rwde),.packed_wr_data(rwd),.pixel_rd_clk(rclk),
        .pixel_rd_de(rde),.packed_rd_de(rrde),.packed_rd_den(rden),.packed_rd_data(rd),
        .pixel_rd_den(refden),.pixel_rd_data(refd));
    integer written=0,read=0;
    // Consumers sample before NBA. Invalid-cycle data is deliberately ignored.
    always @(posedge wclk)if(rst_n)begin
        if(cwde!==rwde)$fatal(1,"write strobe mismatch");
        if(cwde)begin
            if(cwd!==rwd)$fatal(1,"packed write data mismatch");
            written=written+1;
        end
    end
    always @(posedge rclk)if(rst_n)begin
        if({crde,cden}!=={rrde,refden})$fatal(1,"read strobes mismatch");
        if(cden)begin
            if(cd!==refd)$fatal(1,"unpacked data mismatch");
            read=read+1;
        end
    end
    integer wl,wp,rl,rp;
    initial begin
        #40;rst_n=1;
        fork
            begin
                for(wl=0;wl<150;wl=wl+1)begin
                    @(negedge wclk);wde=0;repeat(7)@(negedge wclk);
                    for(wp=0;wp<(wl%9==0?1216:wl%31+1);wp=wp+1)begin
                        @(negedge wclk);wde=1;wd=$random;
                    end
                    @(negedge wclk);wde=0;
                end
            end
            begin
                for(rl=0;rl<100;rl=rl+1)begin
                    @(negedge rclk);rde=0;rden=0;
                    repeat(8)@(negedge rclk);
                    if(rl%13==0)begin
                        rst_n=0;repeat(3)@(negedge rclk);rst_n=1;
                    end
                    mode=rl%16;rde=1;
                    // Real responses follow the first request, never precede it.
                    repeat(3)@(negedge rclk);
                    for(rp=0;rp<(rl%7==0?1200:rl%47+1);rp=rp+1)begin
                        @(negedge rclk);rden=(rp%4!=3)&&(rp%11!=7);rd=$random;
                    end
                    @(negedge rclk);rden=0;
                    repeat(4)@(negedge rclk);
                    rde=0;
                end
            end
        join
        if(written<1000||read<1000)$fatal(1,"insufficient traffic");
        $display("PACKER_OPT_PASS writes=%0d reads=%0d",written,read);$finish;
    end
    initial begin #10000000;$fatal(1,"packer timeout");end
endmodule
