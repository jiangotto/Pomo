//Copyright (C)2014-2025 Gowin Semiconductor Corporation.
//All rights reserved.
//File Title: Template file for instantiation
//Tool Version: V1.9.12 (64-bit)
//Part Number: GW1NSR-LV4CQN48PC7/I6
//Device: GW1NSR-4C
//Created Time: Sat Oct 24 21:25:19 2026

//Change the instance name and port connections to the signal names
//--------Copy here to design--------

    Gowin_SDPB_LUT16 your_instance_name(
        .dout(dout), //output [7:0] dout
        .clka(clka), //input clka
        .cea(cea), //input cea
        .reseta(reseta), //input reseta
        .clkb(clkb), //input clkb
        .ceb(ceb), //input ceb
        .resetb(resetb), //input resetb
        .oce(oce), //input oce
        .ada(ada), //input [11:0] ada
        .din(din), //input [7:0] din
        .adb(adb) //input [11:0] adb
    );

//--------Copy end-------------------
