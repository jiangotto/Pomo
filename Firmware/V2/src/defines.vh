// Copyright Wenting Zhang 2024
// Copyright Yuhan Jiang 2025-2026
//
// This source describes Open Hardware and is licensed under the CERN-OHL-S v2
//
// You may redistribute and modify this source and make products using
// it under the terms of the CERN-OHL-S v2 (https://cern.ch/cern-ohl).
// This source is distributed WITHOUT ANY EXPRESS OR IMPLIED WARRANTY,
// INCLUDING OF MERCHANTABILITY, SATISFACTORY QUALITY AND FITNESS FOR A
// PARTICULAR PURPOSE. Please see the CERN-OHL-S v2 for applicable conditions.
//
// This file incorporates source code from the Caster project
// (CERN-OHL-P v2, Copyright Wenting Zhang 2024).
// A copy of CERN-OHL-P v2 is provided in LICENSE-CERN-OHL-P.
//

// === EPD PMIC selection ===
// V2 boards are assembled with SY7636A by default. Comment this line out to
// build the pin-compatible TPS65185 control path instead.
`define PMIC_SY7636A

// === MIPI D-PHY receive configuration ===
// Pomo V2 uses a fixed two-lane MIPI D-PHY receiver.  The PHY, protocol
// parser, byte-to-pixel path and pixel PLL all use the two-lane configuration.
`define MIPI_RX_IO_DELAY0   46
`define MIPI_RX_IO_DELAY1   46
// Boot-time CRC eye scan. The static values remain safe fallback points if no
// sufficiently wide error-free interval is found on a lane.
`define MIPI_RX_AUTO_TRAIN  1
// Set to 0 if the host places RGB headers at odd byte offsets.
// RGB888 line length follows DEFAULT_HACT, including odd pixel counts.
`define MIPI_RX_EVEN_HEADERS 1

// === EPD source bus width ===
// The processing pipeline produces one 2-bit pixel per clock. The Source
// adapter derives its half-word cadence from this physical bus width.
`define EPD_OUTPUT_WIDTH    16

// === Internal video test source ===
// Uncomment EPD_INTERNAL_TEST to build a self-contained test bitstream which
// does not require a MIPI clock or data source. The generated raster still
// passes through pixel reorder (when enabled), dithering, waveform processing,
// framebuffer and the normal EPD output path.
//`define EPD_INTERNAL_TEST
`define EPD_TEST_PATTERN_MODE       9
`define EPD_TEST_PATTERN_FPS        85
`define EPD_TEST_CHANGE_FRAMES      85
`define EPD_TEST_SYS_CLK_HZ         27000000

// E0470A01-AF-S, 6.2.2. At most 1008 Mbps/lane, two lanes, RGB888.
// Keep in sync with Pomo_2lane.sdc (84 MHz pixel domain), not VOP dclk.
// Round up to 16-clock boundaries to simplify the small FPGA comparator.
`define EPD_PIXEL_MAX_KHZ    84000
`define EPD_CKV_LOW_NS       1000
`define EPD_CKV_HIGH_NS      1000
`define EPD_CKV_MARGIN_NS    100
`define EPD_CKV_MAX_KHZ      200   // Physical Gate clock limit for build checks

// Number of CKV shifts from sampling STV through the shift immediately before
// G1 is selected. Unlike the MIPI vertical porches, this is a panel property.
`define EPD_STV_TO_G1_CKV	5

`define DEFAULT_VFP         8'd3
`define DEFAULT_VSYNC       8'd5
`define DEFAULT_VBP         8'd20
`define DEFAULT_VACT        12'd684
`define DEFAULT_HFP         8'd48
`define DEFAULT_HSYNC       8'd32
`define DEFAULT_HBP         8'd80
`define DEFAULT_HACT        12'd1216

// ET073TC1-style array mapping:
//   logical 2W x H MIPI image -> physical W x 2H source/gate array
//   physical(x, 2*y)     = logical(2*x,     y)
//   physical(x, 2*y + 1) = logical(2*x + 1, y)
// DEFAULT_* always describes the MIPI input. Comment this line out for a
// conventional panel whose logical and physical raster are identical.
// Reorder mode requires an even DEFAULT_HACT, even input HTOTAL and VFP >= 1.
//`define EPD_PIXEL_REORDER

`ifdef EPD_PIXEL_REORDER
`define EPD_HACT            (`DEFAULT_HACT / 2)
`define EPD_VACT            (`DEFAULT_VACT * 2)
`else
`define EPD_HACT            `DEFAULT_HACT
`define EPD_VACT            `DEFAULT_VACT
`endif

// === System operating modes (pomo.v -> pixel_processing.v) ===
`define SYS_NORMAL          2'b00
`define SYS_CLEAR           2'b01

// 32 startup frames: 14 black, 2 no-drive, 14 white, 2 no-drive.
// CLEAR_FRAMES is the final zero-based frame index.
`define CLEAR_FRAMES        10'd31
// Built-in waveform phase count, 1..64. Change together with the initialized LUT image and regenerate the IP/bitstream.
`define LUT_FRAMES          7'd48

// === Default startup mode ===
// 8: mono, A: mono + blue noise, B: fast grey, C: auto LUT.
// Runtime MIPI commands may change this after startup. Auto LUT + blue noise
// (D) remains implemented but is not currently exposed as a selectable mode.
`define EPD_DEFAULT_MODE      4'h8
`define MODE_PURE_LUT          4'hE

// === Framebuffer pixel-state storage ===
// Enabled: store four 12-bit states in three samples through the 16-bit VFB.
// Disabled: keep the original one 16-bit state per VFB sample path.
`define EPD_STATE_12BIT

`define EPD_FB_VIDEO_WIDTH   16

// === DYFRC ===
`define DEFAULT_MINDRV      2'd2    // Default DYFRC value (Caster CSR_MINDVR)

`define VCOM_VOL            13'd1240 // 1310; 2250;
