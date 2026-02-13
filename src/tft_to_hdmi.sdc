//Copyright (C)2014-2024 Gowin Semiconductor Corporation.
//All rights reserved.
//File Title: Timing Constraints file
//Part Number: GW2AR-LV18QN88C8/I7
//Device: GW2AR-18C
// =============================================================================
// Tang Nano 20K - TFT SPI to HDMI Bridge
// Timing Constraints (SDC)
// =============================================================================

// 27 MHz input clock from crystal oscillator
create_clock -name clk_27m -period 37.037 -waveform {0 18.518} [get_ports {clk_27m}]

// PLL-generated pixel clock (40.5 MHz for 800x600), period = 24.691 ns
// Gowin PLL output auto-derives from rPLL; define explicitly on the CLKDIV output
create_clock -name pix_clk -period 24.691 -waveform {0 12.346} [get_nets {pix_clk}] -add

// SPI clock from ESP32-P4 -- now used as an actual clock for the shift register.
// ESP32-P4 SPI LCD clock is typically 10-80 MHz. Constrain for worst case (80 MHz).
create_clock -name spi_clk -period 12.5 -waveform {0 6.25} [get_ports {spi_clk_in}] -add

// False paths between asynchronous clock domains
set_false_path -from [get_clocks {clk_27m}] -to [get_clocks {pix_clk}]
set_false_path -from [get_clocks {pix_clk}] -to [get_clocks {clk_27m}]
set_false_path -from [get_clocks {spi_clk}] -to [get_clocks {clk_27m}]
set_false_path -from [get_clocks {clk_27m}] -to [get_clocks {spi_clk}]
set_false_path -from [get_clocks {spi_clk}] -to [get_clocks {pix_clk}]
set_false_path -from [get_clocks {pix_clk}] -to [get_clocks {spi_clk}]

// Reset paths - asynchronous reset is synchronized in top module
set_false_path -from [get_ports {btn_rst}]
