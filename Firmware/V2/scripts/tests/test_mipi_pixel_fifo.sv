`timescale 1ns/1ps

// Pixel FIFO regression at the constrained two-lane 63/84 MHz clock ratio.
module test_mipi_pixel_fifo;
    reg b=0,p=0,r=0,sp=0,av=0;
    always #7.936508 b=~b;
    always #5.952381 p=~p;
    reg[5:0] sd=0;
    reg[15:0] wc=0;
    reg[31:0] payload=0;
    reg[3:0] dv=0;
    wire de,fault;wire[23:0] pixel;
    GSR GSR(.GSRI(1'b1));
    mipi_b2p_custom #(.LANES(2),.HSYNC_WIDTH(4)) dut(
        .clk_byte(b),.rst_n_byte(r),.clk_pixel(p),.rst_n_pixel(r),
        .i_sp_en(sp),.i_sp_dt(sd),.i_lp_av_en(av),.i_dt(6'h3e),.i_wc(wc),
        .i_payload(payload),.i_payload_dv(dv),.i_stream_reset(1'b0),
        .o_de(de),.o_pixel(pixel),.o_vsync(),.o_hsync(),.o_stream_fault(fault));
    integer sent=0,received=0,line_no,first,n,j,k;
    function automatic[7:0] sample(input integer pos);sample=(pos*37+pos/17+11)&255;endfunction
    always @(posedge p)if(r&&de)begin
        if(pixel!=={sample(received*3+2),sample(received*3+1),sample(received*3)})
            $fatal(1,"pixel FIFO data mismatch at %0d got=%06x",received,pixel);
        received=received+1;
    end
    task automatic line(input integer size, initial_bytes);
        integer pos,take,i;begin
            pos=0;
            @(negedge b);av=1;wc=size;payload=0;dv=0;
            take=initial_bytes>size?size:initial_bytes;
            for(i=0;i<take;i=i+1)payload[i*8+:8]=sample(sent+i);
            dv=(1<<take)-1;pos=take;
            @(negedge b);av=0;
            while(pos<size)begin
                take=(size-pos>4)?4:size-pos;payload=0;
                for(i=0;i<take;i=i+1)payload[i*8+:8]=sample(sent+pos+i);
                dv=(1<<take)-1;pos=pos+take;@(negedge b);
            end
            dv=0;sent=sent+size;
        end
    endtask
    initial begin
        repeat(8)@(negedge b);r=1;repeat(12)@(negedge b);
        sp=1;sd=1;@(negedge b);sp=0;repeat(12)@(negedge b);
        // Every first-beat alignment, including an empty/full first beat.
        for(line_no=0;line_no<100;line_no=line_no+1)begin
            line((line_no<25)?3600:3*((line_no%40)+1),line_no%5);
        end
        // A split next header can arrive with payload in the very next beat,
        // without an empty cycle that closes the previous packet first.
        @(negedge b);
        av=1;wc=9;payload=0;dv=4'hf;
        for(k=0;k<4;k=k+1)payload[k*8+:8]=sample(sent+k);
        sent=sent+9;
        @(negedge b);
        av=0;payload=0;dv=4'hf;
        for(k=0;k<4;k=k+1)payload[k*8+:8]=sample(sent-9+k+4);
        @(negedge b);
        av=0;payload=0;dv=4'h1;
        payload[7:0]=sample(sent-9+8);
        @(negedge b);
        av=1;wc=6;payload=0;dv=4'hf;
        for(k=0;k<4;k=k+1)payload[k*8+:8]=sample(sent+k);
        sent=sent+6;
        @(negedge b);
        av=0;payload=0;dv=4'h3;
        for(k=0;k<2;k=k+1)payload[k*8+:8]=sample(sent-6+k+4);
        @(negedge b);
        dv=0;
        repeat(500)@(negedge b);
        if(fault || received*3!=sent)$fatal(1,"pixel count/fault received=%0d sentbytes=%0d fault=%b",received,sent,fault);
        $display("PIXEL_FIFO_PASS pixels=%0d",received);$finish;
    end
    initial begin #100000000;$fatal(1,"pixel FIFO timeout");end
endmodule
