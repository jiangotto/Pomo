`timescale 1ns/1ps
module test_lp_lut;
    parameter realtime LP_SYMBOL_NS=25.0;
    parameter integer LP_TIMING_STRESS=0;
    reg clk=0, byte_clk=0, run_byte=0, rst_n=0;
    always #18.518 clk=~clk;
    always #8.320 if(run_byte) byte_clk=~byte_clk;
    reg [1:0] lines=3;
    wire lp_valid; wire [2:0] lp_type; wire [7:0] lp_data; wire [15:0] lp_length;
    wire sp; wire [5:0] dt; wire [15:0] wc;
    mipi_lpdt_rx rx(.clk(clk),.rst_n(rst_n),.lp_data0(lines),
        .sp_en(sp),.dt(dt),.wc(wc),.event_valid(lp_valid),.event_type(lp_type),.event_data(lp_data),.long_length(lp_length));
    // Exercise retained startup commands through the real TCON bank. The
    // forwarded HS clocks are absent when the LP command is received.
    reg mode_pixel_clk=0, run_mode_pixel=0, mode_pixel_rst_n=0, mode_pixel_ready=0;
    reg hs_mode_valid=0;
    reg [15:0] hs_control_wc=16'h0a50;
    wire reinit_request;
    integer reinit_count=0;
    always @(posedge mode_pixel_clk) if(reinit_request) reinit_count=reinit_count+1;
    wire select_autolut;
    always #5.952381 if(run_mode_pixel) mode_pixel_clk=~mode_pixel_clk;
    wire mode_write;
    wire [3:0] mode_value;
    reg [3:0] received_mode=4'h8;
    tcon_regs startup_controls(.rst_n(rst_n),.sys_clk(clk),.byte_clk(byte_clk),
        .pixel_clk(mode_pixel_clk),.pixel_rst_n(mode_pixel_rst_n),.mode_pixel_ready(mode_pixel_ready),
        .sp_en(hs_mode_valid),.ecc_ok(1'b1),.dt(6'h23),.wc(hs_control_wc),
        .lut_select_autolut(select_autolut), .lp_sp_en(sp),.lp_dt(dt),.lp_wc(wc),
        .mode_write(mode_write),.mode_value(mode_value),.reinit_request(reinit_request));
    always @(posedge mode_pixel_clk or negedge mode_pixel_ready)
        if(!mode_pixel_ready) received_mode<=4'h8;
        else if(mode_write) received_mode<=mode_value;
    reg hs_cmd_valid=0, hs_start=0, hs_done=0, hs_crc=1;
    reg [1:0] hs_cmd=0;
    reg [7:0] hs_value=0;
    reg [15:0] hs_length=0;
    reg [31:0] hs_payload=0;
    reg [3:0] hs_dv=0;
    wire lut_clk; wire cmd_valid, start_packet, done_packet, crc_ok;
    wire [1:0] cmd; wire [7:0] value;
    wire [15:0] length; wire [31:0] payload; wire [3:0] dv;
    // This test-only wrapper is extracted verbatim from the inline vin_mipi
    // transport merge by the runner, rather than a second implementation.
    lp_transport_under_test transport(
        .clk(clk),.clk_byte_out(byte_clk),.rst_n(rst_n),
        .lp_lut_valid(lp_valid),.lp_lut_type(lp_type),.lp_lut_rx_data(lp_data),
        .hs_lut_command_valid(hs_cmd_valid),.hs_lut_command(hs_cmd),.hs_lut_value(hs_value),
        .o_long_start(hs_start),.o_dt(6'h29),.long_packet_done(hs_done),.payload_crc_ok(hs_crc),
        .o_wc(hs_length),.o_payload(hs_payload),.o_payload_dv(hs_dv),
        .v_lut_clk(lut_clk),.v_lut_cmd_valid(cmd_valid),.v_lut_cmd(cmd),.v_lut_value(value),
        .v_lut_start(start_packet),.v_lut_done(done_packet),.v_lut_crc_ok(crc_ok),
        .v_lut_length(length),.v_lut_payload(payload),.v_lut_payload_dv(dv));
    wire we, valid; wire [11:0] address; wire [7:0] data; wire [5:0] last_phase;
    wire commit_accepted;
    integer commits=0, auto_selections=0;
    always @(posedge lut_clk) begin
        if (commit_accepted) commits=commits+1;
        if (select_autolut) auto_selections=auto_selections+1;
    end
    lut_loader loader(.commit_accepted(commit_accepted), .select_autolut(select_autolut),.clk(lut_clk),.rst_n(rst_n),.command_valid(cmd_valid),.command(cmd),.value(value),
        .packet_start(start_packet),.packet_length(length),.payload(payload),.payload_dv(dv),
        .packet_done(done_packet),.packet_crc_ok(crc_ok),.write_enable(we),.write_address(address),
        .write_data(data),.valid(valid),.last_phase(last_phase));
    reg [7:0] ram[0:4095];
    // Verify the actual generated SDPB write port and waveform read selector,
    // not only the behavioral write scoreboard. Pixel read clock is stopped
    // during uploads and the read port is reset before each complete scan.
    reg lut_read_clk=0, run_lut_read=0, lut_read_rst=1, lut_read_en=0;
    reg [13:0] lut_read_address=0;
    wire [1:0] lut_read_drive;
    always #5.952381 if(run_lut_read) lut_read_clk=~lut_read_clk;
    GSR GSR(.GSRI(1'b1));
    wvfmlut real_lut(.wr_clk(lut_clk),.wr_en(we),.wr_addr(address),.wr_data(data),
        .clk(lut_read_clk),.rst(lut_read_rst),.en(lut_read_en),
        .addr(lut_read_address),.dout(lut_read_drive));
    integer writes=0, shorts=0;
    always @(posedge lut_clk) if(we) begin ram[address]<=data; writes<=writes+1; end
    always @(posedge clk) if(sp) shorts<=shorts+1;
    function automatic [7:0] pattern(input integer index, seed);
        pattern=(index*73+index/9+seed)&255;
    endfunction
    function automatic [15:0] crc_byte(input [15:0] previous, input [7:0] b);
        reg [15:0] c; integer i;
        begin c=previous; for(i=0;i<8;i=i+1) c=(c>>1)^((c[0]^b[i])?16'h8408:0); crc_byte=c; end
    endfunction
    function automatic [7:0] ecc(input [23:0] d);
        // Independent parity masks, including the VC bits in the Data ID.
        begin
            ecc={2'd0, ^(d&24'heffc00), ^(d&24'hdf03f0), ^(d&24'hb8e38e),
                ^(d&24'h749a6d), ^(d&24'hf2555b), ^(d&24'hf12cb7)};
        end
    endfunction
    integer symbol_index=0;
    task automatic symbol(input [1:0] v);
        begin
            lines=v; symbol_index=symbol_index+1;
            #(LP_SYMBOL_NS + (LP_TIMING_STRESS ? (symbol_index%3)*7.0 : 0.0));
            // LPDT may pause in Space, including in the middle of a byte.
            if(LP_TIMING_STRESS && v==0 && symbol_index%37==0) #(7*LP_SYMBOL_NS);
        end
    endtask
    task automatic send_byte(input [7:0] b);
        integer i; begin for(i=0;i<8;i=i+1) begin symbol(b[i]?2'b10:2'b01);symbol(0);end end
    endtask
    task automatic escape(input [7:0] opcode=8'h87);
        begin symbol(3);symbol(2);symbol(0);symbol(1);symbol(0);send_byte(opcode);end
    endtask
    task automatic finish;
        begin symbol(2);symbol(3);repeat(12) @(posedge clk);end
    endtask
    task automatic header(input [7:0] t, input [15:0] w, input bit bad);
        begin send_byte(t);send_byte(w[7:0]);send_byte(w[15:8]);send_byte(ecc({w,t})^{7'd0,bad});end
    endtask
    task automatic short_packet(input [7:0] regno, val, input bit bad=0);
        begin escape();header(8'h23,{val,regno},bad);finish();end
    endtask
    task automatic check_ram(input integer seed);
        integer i; reg[7:0] expected_byte;
        begin
            for(i=0;i<4096;i=i+1)if(ram[i]!==pattern(i,seed))$fatal(1,"RAM mismatch %0d got %02x",i,ram[i]);
            run_lut_read=1;lut_read_rst=1;
            repeat(2)@(posedge lut_read_clk);
            @(negedge lut_read_clk);lut_read_rst=0;lut_read_en=1;
            for(i=0;i<16384;i=i+1)begin
                @(negedge lut_read_clk);lut_read_address=i;
                @(posedge lut_read_clk);#1;
                expected_byte=pattern(i>>2,seed);
                if(lut_read_drive!==((expected_byte>>(2*(i&3)))&3))
                    $fatal(1,"SDPB lookup mismatch address=%0d got=%b expected-byte=%h",i,lut_read_drive,expected_byte);
            end
            @(negedge lut_read_clk);lut_read_en=0;lut_read_rst=1;run_lut_read=0;
        end
    endtask
    task automatic hs_command(input [1:0] c, input [7:0] v);
        begin @(negedge byte_clk);hs_cmd_valid=1;hs_cmd=c;hs_value=v;@(negedge byte_clk);hs_cmd_valid=0;repeat(12)@(posedge clk);end
    endtask
    task automatic full_hs(input integer seed, frames=64, input bit select_mode=0);
        integer i,k,n,offset,previous_commits,previous_selections; reg[31:0] word_data;begin
            previous_commits=commits;previous_selections=auto_selections;
            hs_command(0,8'ha6);if(frames>0)hs_command(1,frames);
            for(i=0;i<4096;i=i+16)begin
                // All four header alignments, including start+first data.
                offset=(i/16)%4;n=4-offset;
                @(negedge byte_clk);hs_start=1;hs_length=64;
                hs_dv=(1<<n)-1;hs_payload={4{pattern(i,seed)}};
                @(negedge byte_clk);hs_start=0;
                for(k=n;k<64;k=k+4)begin
                    word_data=0;
                    for(offset=0;offset<4 && k+offset<64;offset=offset+1)
                        word_data[offset*8+:8]=pattern(i+(k+offset)/4,seed);
                    hs_dv=(1<<offset)-1;hs_payload=word_data;@(negedge byte_clk);
                end
                hs_dv=0;hs_done=1;@(negedge byte_clk);hs_done=0;repeat(40)@(posedge clk);
            end
            hs_command(3,select_mode?8'h0c:8'h00);repeat(4)@(posedge byte_clk);
            if(commits!=previous_commits+(frames!=0) ||
               auto_selections!=previous_selections+(select_mode && frames!=0))
                $fatal(1,"Incorrect commit/select event count");
            if(frames==0)begin if(valid)$fatal(1,"missing frames accepted");end
            else if(!valid || last_phase!=frames-1)$fatal(1,"HS retry failed");check_ram(seed);
            $display("HS full image after LP PASS");
        end
    endtask
    integer lp_bytes=0, lp_starts=0, lp_dones=0, lp_errors=0;
    integer expected_index=0, expected_length=0;
    bit expected_bad_crc=0;
    integer previous_errors;
    always @(posedge clk) if(rst_n && lp_valid) case(lp_type)
        4: begin
            lp_starts=lp_starts+1;expected_index=0;
            if(lp_length!=expected_length)$fatal(1,"LP length mismatch");
        end
        5: begin
            if(lp_data!==((expected_index*37+11)&255))$fatal(1,"LP byte mismatch at %0d",expected_index);
            expected_index=expected_index+1;lp_bytes=lp_bytes+1;
        end
        6: begin
            if(expected_index!=expected_length || lp_data[0]!==!expected_bad_crc)
                $fatal(1,"LP done/CRC mismatch len=%0d got=%0d status=%0d",expected_length,expected_index,lp_data[0]);
            lp_dones=lp_dones+1;
        end
        2: lp_errors=lp_errors+1;
        default: $fatal(1,"LP emitted a LUT control event");
    endcase
    task automatic generic_packet(input integer count, bad_crc);
        reg [15:0] c;reg [7:0] b;integer i,old_dones;
        begin
            expected_length=count;expected_bad_crc=bad_crc;old_dones=lp_dones;
            escape();header(8'h29,count,0);c=16'hffff;
            for(i=0;i<count;i=i+1)begin
                b=(i*37+11)&255;send_byte(b);c=crc_byte(c,b);
            end
            send_byte(c[7:0]);send_byte(c[15:8]^bad_crc);finish();
            if(lp_dones!=old_dones+1)$fatal(1,"LP packet missing");
        end
    endtask
    integer err, previous_shorts, previous_writes, truncated_bit;
    reg [7:0] truncated_byte;
    initial begin
        repeat(8)@(posedge clk);rst_n=1;repeat(8)@(posedge clk);
        // HS entry and a non-LPDT escape must not emit DSI commands.
        symbol(1);symbol(0);#1000;symbol(3);
        escape(8'h78);header(8'h23,16'h0c50,0);finish();
        if(shorts!=0)$fatal(1,"non-LPDT traffic accepted");
        short_packet(8'h50,8'h0c);if(shorts!=1)$fatal(1,"LP mode command lost");
        previous_shorts=shorts;
        escape();header(8'h23,16'h0b50,0);header(8'h23,16'h0c50,0);finish();
        if(shorts!=previous_shorts+2)$fatal(1,"multiple packets in one LPDT burst lost");
        short_packet(8'h50,8'h0b);
        run_mode_pixel=1;mode_pixel_rst_n=1;
        repeat(16)@(negedge mode_pixel_clk);
        mode_pixel_ready=1;
        repeat(16)@(negedge mode_pixel_clk);
        if(received_mode!=4'hb)$fatal(1,"LP startup FASTGREY lost when video clock starts");
        mode_pixel_ready=0;mode_pixel_rst_n=0;
        repeat(4)@(negedge mode_pixel_clk);
        mode_pixel_rst_n=1;
        repeat(16)@(negedge mode_pixel_clk);
        mode_pixel_ready=1;
        repeat(16)@(negedge mode_pixel_clk);
        if(received_mode!=4'hb)$fatal(1,"LP startup FASTGREY lost after video reset");
        $display("LP_MODE_REPLAY_PASS");
        // Even valid LP LUT control bytes must not invalidate/write the LUT.
        previous_writes=writes;
        short_packet(8'h60,8'ha6);short_packet(8'h61,30);
        generic_packet(1,0);generic_packet(3,0);generic_packet(64,0);
        generic_packet(65,0);generic_packet(257,0);generic_packet(4096,0);generic_packet(65535,0);
        generic_packet(64,1);
        // Replicas are no longer required: unequal bytes with valid CRC pass.
        generic_packet(19,0);
        short_packet(8'h63,0);
        if(!valid || writes!=previous_writes)$fatal(1,"LP changed LUT backend");
        // Truncation followed by a new escape must report receive failure.
        previous_errors=lp_errors;
        expected_length=3;escape();header(8'h29,3,0);send_byte(8'h0b);finish();
        short_packet(8'h50,8'hb);
        if(lp_errors!=previous_errors+1)$fatal(1,"truncated LP packet not rejected");
        if(!valid || writes!=previous_writes)$fatal(1,"LP error changed LUT");
        run_byte=1;repeat(12)@(posedge clk);full_hs(23);
        // Simulate the gap between converter reset release and first VSYNC
        // after a retrain triggered by the HS mode command.
        @(negedge mode_pixel_clk);mode_pixel_ready=0;mode_pixel_rst_n=0;
        @(negedge byte_clk);hs_mode_valid=1;
        @(negedge byte_clk);hs_mode_valid=0;
        repeat(8)@(negedge clk);
        @(negedge mode_pixel_clk);mode_pixel_rst_n=1;
        repeat(24)@(negedge mode_pixel_clk);
        if (mode_write || received_mode!=4'h8) $fatal(1,"Mode replayed during display reset");
        mode_pixel_ready=1;
        repeat(16)@(negedge mode_pixel_clk);
        if(received_mode!=4'ha)$fatal(1,"HS mode lost before first VSYNC");
        full_hs(91,0,1);
        if(received_mode!=4'ha)$fatal(1,"Failed commit changed display mode");
        full_hs(37,30,1);
        if(received_mode!=4'hc)$fatal(1,"Successful 63 0C did not select AUTO LUT");
        // Two write toggles can fit between system clock samples; the
        // mailbox must deliver the latest retained mode after acknowledgement.
        @(posedge clk); #1; hs_control_wc=16'h0a50;hs_mode_valid=1;
        @(posedge byte_clk); #1; hs_control_wc=16'h0b50;
        @(posedge byte_clk); #1; hs_mode_valid=0;
        repeat(20)@(negedge clk);
        if(received_mode!=4'hb)$fatal(1,"Back-to-back HS mode writes lost the final value");

        @(negedge mode_pixel_clk);mode_pixel_ready=0;mode_pixel_rst_n=0;
        @(negedge byte_clk);hs_control_wc=16'ha552;hs_mode_valid=1;
        @(negedge byte_clk);hs_mode_valid=0;
        repeat(20)@(negedge clk);
        if(reinit_count!=0)$fatal(1,"Reinit consumed while display held in reset");
        @(negedge mode_pixel_clk);mode_pixel_rst_n=1;mode_pixel_ready=1;
        repeat(20)@(negedge clk);
        if(reinit_count!=1)$fatal(1,"Pending reinit lost");
        @(negedge mode_pixel_clk);mode_pixel_ready=0;mode_pixel_rst_n=0;
        repeat(8)@(negedge mode_pixel_clk);
        mode_pixel_rst_n=1;mode_pixel_ready=1;
        repeat(20)@(negedge clk);
        if(reinit_count!=1)$fatal(1,"Consumed reinit replayed after video reset");
        $display("TCON_MAILBOX_PASS");
        // A wire packet longer than the old queue can now run at word rate.
        hs_command(0,8'ha6);hs_command(1,30);
        @(negedge byte_clk);hs_start=1;hs_length=16384;hs_payload=0;hs_dv=15;
        @(negedge byte_clk);hs_start=0;
        repeat(4095)@(negedge byte_clk);
        hs_dv=0;hs_done=1;@(negedge byte_clk);hs_done=0;
        hs_command(3,0);
        if(!valid || last_phase!=29)$fatal(1,"word-rate upload failed");
        $display("LP_GENERIC_HS_LUT_PASS");$finish;
    end
    initial begin #1000000000;$fatal(1,"simulation timeout");end
endmodule

// Pixel FIFO regression at the constrained two-lane 63/84 MHz clock ratio.
module test_lut_pixel_fifo;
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
