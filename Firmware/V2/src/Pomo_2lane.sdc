# Fixed two-lane link. RK3506 reports 996 Mbps per lane.
# Constrain at 1008 Mbps with margin: HS clock504 MHz, word63 MHz, pixel84 MHz.
create_clock -name sys_clk -period 37.037 -waveform {0 18.518} [get_ports {sys_clk}]
create_clock -name mipi_hs_clk -period 1.984 -waveform {0 0.992} [get_ports {mipi_clk_p}]
create_clock -name mipi_byte_clk -period 15.873 -waveform {0 7.936} [get_pins {u_vin_mipi/u_mipi_rx_custom/u_word_clock_divider/CLKOUT}]
create_clock -name mipi_pixel_clk -period 11.905 -waveform {0 5.952} [get_pins {u_vin_mipi/u_pll_v_pclk/pllvr_inst/CLKOUT}]
# HyperRAM PLL is 165 MHz; constrain its fabric side at 166 MHz.
create_clock -name memory_clk -period 6.024 -waveform {0 3.012} [get_nets {u_fb_hpram/memory_clk}]
create_generated_clock -name hpram_clk -source [get_nets {u_fb_hpram/memory_clk}] -master_clock memory_clk -divide_by 2 [get_nets {u_fb_hpram/hpram_clk}]
# LP recovered clock: Mark/Space >=25 ns. Independent of HS clocks.
create_clock -name lp_bit_clk -period 50.000 -waveform {0 25.000} [get_nets {u_vin_mipi/u_lpdt_rx/lp_bit_clk}]
set_clock_groups -asynchronous -group [get_clocks {lp_bit_clk}] -group [get_clocks {sys_clk}] -group [get_clocks {memory_clk hpram_clk}] -group [get_clocks {mipi_hs_clk mipi_byte_clk}] -group [get_clocks {mipi_pixel_clk}]

# DHCEN's CE changes only at HS burst start/stop, not on every HS bit.
set_false_path -to [get_pins {u_vin_mipi/u_mipi_rx_custom/u_hs_clock_enable/CE}]

# Lane 0 is driven only by the LP read responder while the HS receiver is
# idle.  The responder ignores OL/OB whenever its OE is active, so its output
# is not a synchronous HS data input to the deserializer.  The physical
# OE-to-pad path is still timed normally by the I/O constraints.
set_false_path -from [get_pins {u_vin_mipi/u_lp_readback/*/Q}] -to [get_pins {u_vin_mipi/u_mipi_rx_custom/g_lane[0].u_deserializer/u_deserializer/*}]
set_false_path -from [get_pins {u_vin_mipi/lp_data1_d1_*/Q}] -to [get_pins {u_vin_mipi/u_mipi_rx_custom/g_lane[0].u_deserializer/u_deserializer/*}]
