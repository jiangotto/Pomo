`timescale 1ns/1ps
module BUFG(input I,output O); assign O=I; endmodule
module rxcheck;
reg clk=0, rst=1; always #18.518 clk=~clk;
reg [1:0] lp=3; wire sp; wire [5:0] dt;wire [15:0] wc;wire [1:0] vc;
mipi_lpdt_rx rx(.clk(clk),.rst_n(rst),.lp_data0(lp),.sp_en(sp),.dt(dt),.wc(wc),.vc(vc),
    .event_valid(),.event_type(),.event_data(),.long_length());
integer n=0;
always @(posedge clk) if(sp && dt==6 && wc==83 && vc==0)n=n+1;
task sym(input [1:0] v);begin lp=v;#56;end endtask
task pkt(input [31:0] h);reg [39:0] b;integer i;begin
b={h,8'h87};sym(3);sym(2);sym(0);sym(1);sym(0);
for(i=0;i<40;i=i+1)begin sym(b[i]?2:1);sym(0);end
sym(2);sym(3);#500;end endtask
task paired(input [31:0] first,input [31:0] second);reg [71:0] b;integer i;begin
b={second,first,8'h87};sym(3);sym(2);sym(0);sym(1);sym(0);
for(i=0;i<72;i=i+1)begin sym(b[i]?2:1);sym(0);end
sym(2);sym(3);#500;end endtask
initial begin #3 rst=0;#110 rst=1;pkt(32'h1b000237);pkt(32'h0d005306);pkt(32'h12005324);
if(n!=0)$fatal(1,"false request");pkt(32'h0c005306);if(n!=1)$fatal(1,"missing DCS");
paired(32'h1a000237,32'h0c005306);paired(32'h1b000237,32'h0d005306);
if(n!=1)$fatal(1,"bad ECC accepted");
paired(32'h1b000237,32'h0c005306);if(n!=2)$fatal(1,"merged DCS lost");
$display("DCS_RX_PASS");$finish;end
endmodule
