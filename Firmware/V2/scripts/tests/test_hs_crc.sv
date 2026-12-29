`timescale 1ns/1ps
module test_hs_crc;
 parameter CRC_CHECK=1;
 parameter WIDTH=0;
 parameter EVEN_HEADERS=0;
 reg clk=0, rst=0, ready=0;
 reg [31:0] data=0;
 reg [5:0] refdt=6'h3e;
 wire os,ol,oa,ok,os2,ol2,oa2,ok2;
 wire [7:0] oe,oe2;
 wire [15:0] ow,ow2;
 wire [1:0] ov,ov2;
 wire [5:0] od,od2;
 wire [31:0] op,cp;
 wire [3:0] om,cm;
 wire cs,cl,ca,ck,done,crcok;
 wire [7:0] ce;
 wire [15:0] cw,sw;
 wire [1:0] cv;
 wire [5:0] cd,sd;
 wire rs,rl,ra,rk,rdone,rcrc;
 wire [7:0] recc; wire [15:0] rw,rsw; wire [1:0] rv; wire [5:0] rd,rsd;
 wire [31:0] rp; wire [3:0] rm;
 parser_reference #(.CHECK_CRC(CRC_CHECK)) r(
 .reset_n(rst),.clk_word(clk),.ready(ready),.ref_dt(refdt),.data_in(data),
 .sp_en(rs),.lp_en(rl),.lp_av_en(ra),.ecc_ok(rk),.ecc(recc),.wc(rw),.vc(rv),.dt(rd),
 .sp_wc(rsw),.sp_dt(rsd),.payload(rp),.payload_dv(rm),.long_packet_done(rdone),.payload_crc_ok(rcrc));
 mipi_dsi_rx_custom #(.CHECK_CRC(CRC_CHECK),.RGB_LINE_BYTES(3*WIDTH),.EVEN_HEADERS(EVEN_HEADERS)) c(.reset_n(rst),.clk_word(clk),.ready(ready),.ref_dt(refdt),.data_in(data),.sp_en(cs),.lp_av_en(ca),.ecc_ok(ck),.ecc(ce),.wc(cw),.vc(cv),.dt(cd),.sp_wc(sw),.sp_dt(sd),.payload(cp),.payload_dv(cm),.long_packet_done(done),.payload_crc_ok(crcok));
 always #5 clk=~clk;
 integer caseid=-1,cycle=0,k;
 integer results=0;
 reg expect_ok=0;
 // WIDTH=0 retains the original reference contract, including CRC timing.
 // Configured video paths report a registered verdict for each RGB line.
 always @(posedge clk) begin
 cycle=cycle+1; #1;
 if(rst && ready)begin
 if({cs,ca,ck,ce,cw,cv,cd,sw,sd,cp,cm} !== {rs,ra,rk,recc,rw,rv,rd,rsw,rsd,rp,rm})
 $fatal(1,"CRC sharing mismatch case=%0d cycle=%0d",caseid,cycle);
 if(WIDTH==0 && {done,crcok} !== {rdone,rcrc})
    $fatal(1,"Generic CRC mismatch case=%0d cycle=%0d",caseid,cycle);
 if(caseid>=200 && done)begin
    results=results+1;
    if(crcok !== expect_ok)
        $fatal(1,"RGB line verdict case=%0d expected=%b actual=%b",caseid,expect_ok,crcok);
 end
 end
 end
 reg [7:0] stream[0:131071];
 integer len=0,i,j,t,l;
 function [7:0] ecc(input [23:0] d);
 begin
 ecc[0]=^(d & 24'hf12cb7); ecc[1]=^(d & 24'hf2555b);
 ecc[2]=^(d & 24'h749a6d); ecc[3]=^(d & 24'hb8e38e);
 ecc[4]=^(d & 24'hdf03f0); ecc[5]=^(d & 24'heffc00); ecc[7:6]=0;
 end endfunction
 function [15:0] crcbyte(input [15:0] c,input [7:0] b);
 integer q; reg [15:0] v; begin v=c; for(q=0;q<8;q=q+1) v=(v>>1)^((v[0]^b[q])?16'h8408:0); crcbyte=v; end endfunction
 task put(input [7:0] b); begin stream[len]=b;len=len+1;end endtask
 task header(input [5:0] dt,input [15:0] wc,input [1:0] vc,input bad);
 reg [23:0] h; begin h={wc,vc,dt};put(h[7:0]);put(h[15:8]);put(h[23:16]);put(ecc(h)^(bad?8'h01:0));end endtask
 task lp(input integer count,input [5:0] dt,input [1:0] vc,input bad);
 reg [15:0] c; reg [7:0] b; integer p;
 begin header(dt,count,vc,bad);c=16'hffff;for(p=0;p<count;p=p+1) begin b=(p*37+count+11)&255;put(b);c=crcbyte(c,b);end put(c[7:0]);put(c[15:8]);end endtask
 task startcase(input integer id,input integer shift);
 begin @(negedge clk);ready=0;rst=0;data=0;caseid=-1;repeat(8) @(negedge clk);rst=1;repeat(8) @(negedge clk);len=0;caseid=id;for(j=0;j<shift;j=j+1) put(0);put(8'hb8);put(8'hb8);end endtask
 task send;
 begin
 while(len%4!=0) put(0);
 ready=1;
 for(i=0;i<len;i=i+4) begin
 @(negedge clk);data[15:0]={stream[i+2],stream[i]};data[31:16]={stream[i+3],stream[i+1]};
 end
 @(negedge clk);data=0;repeat(18) @(negedge clk);
 $display("END %0d",caseid);
 end endtask
 initial begin
 if(WIDTH==0)begin
 for(t=0;t<150;t=t+1)begin
 startcase(t,0);
 // Odd/even ignored packet lengths rotate every subsequent header position.
 for(l=0;l<4;l=l+1)begin
 header(6'h23,16'h0c50,0,0);
 lp(t%73,6'h19,0,0);
 lp(t%67,6'h29,t%4,t%13==0);
 lp(t%73,6'h3e,0,0);
 lp((t*3)%190,6'h3e,0,t%17==0);
 end
 if(t%7==0)stream[len-1]=stream[len-1]^1;
 send();
 end
 // Exercise byte-budget boundaries, including the largest DSI word count.
 for(t=0;t<6;t=t+1)begin
 startcase(150+t,0);
 case(t)
 0:l=255;1:l=256;2:l=1023;3:l=4096;4:l=65534;default:l=65535;
 endcase
 lp(l,6'h29,0,0);header(6'h23,16'h0b50,0,0);send();
 end
 end else begin
 // Vary the preceding blank packet length to rotate all four header offsets.
 // A valid CRC cannot rescue a bad header or incorrect line length.
 for(t=0;t<4;t=t+1)begin
    for(l=0;l<4;l=l+1)begin
        startcase(200+t*4+l,0);
        results=0;
        expect_ok=(l==0 || (l==1 && CRC_CHECK==0)) && !(EVEN_HEADERS && t[0]);
        lp(4+t,6'h19,0,0);
        lp(3*WIDTH-(l==3 ? 3 : 0),6'h3e,0,l==2);
        if(l==1) stream[len-1]=stream[len-1]^1;
        // Nonzero bytes of the following header must stay outside the CRC.
        header(6'h23,16'h0b50,0,0);
        send();
        if(results!=1) $fatal(1,"expected one RGB verdict in case %0d",caseid);
    end
 end
 end
 $display("RGB_LINE_CRC_PASS");
 $display("HS_CRC_EQ_PASS lanes=2 CRC_CHECK=%0d",CRC_CHECK);$finish;
 end

endmodule
