// =============================================================================
// PLL Configuration for HDMI Pixel Clock
// =============================================================================
// Uses the Gowin rPLL to generate:
//   - serial_clk = 202.5 MHz (5x pixel clock for OSER10 serialization)
//
// Then CLKDIV divides serial_clk by 5 to get:
//   - pix_clk    = 40.5 MHz (pixel clock for 800x600 @ 60Hz)
//
// Input: 27 MHz crystal oscillator on Tang Nano 20K
//
// PLL calculation (CLKFB_SEL = "internal" means feedback after ODIV):
//   FCLKOUT = Fin * FBDIV / IDIV = 27 * 15 / 2 = 202.5 MHz
//   FVCO    = FCLKOUT * ODIV      = 202.5 * 4   = 810 MHz (in 400-1200 range)
//   pix_clk = FCLKOUT / 5 (CLKDIV) = 202.5 / 5  = 40.5 MHz (close to 40.0)
// =============================================================================

module hdmi_pll (
    input  wire clkin,       // 27 MHz input clock
    output wire serial_clk,  // 202.5 MHz (5x pixel clock)
    output wire pix_clk,     // 40.5 MHz (pixel clock)
    output wire pll_lock     // PLL locked indicator
);

wire clkout_ser;
wire lock;
wire gw_gnd;
assign gw_gnd = 1'b0;

// ---------------------------------------------------------------
// Gowin rPLL: 27 MHz -> 202.5 MHz
// ---------------------------------------------------------------
rPLL u_rpll (
    .CLKOUT       (clkout_ser),
    .LOCK         (lock),
    .CLKOUTP      (),
    .CLKOUTD      (),
    .CLKOUTD3     (),
    .RESET        (gw_gnd),
    .RESET_P      (gw_gnd),
    .CLKIN        (clkin),
    .CLKFB        (gw_gnd),
    .FBDSEL       ({gw_gnd,gw_gnd,gw_gnd,gw_gnd,gw_gnd,gw_gnd}),
    .IDSEL        ({gw_gnd,gw_gnd,gw_gnd,gw_gnd,gw_gnd,gw_gnd}),
    .ODSEL        ({gw_gnd,gw_gnd,gw_gnd,gw_gnd,gw_gnd,gw_gnd}),
    .PSDA         ({gw_gnd,gw_gnd,gw_gnd,gw_gnd}),
    .DUTYDA       ({gw_gnd,gw_gnd,gw_gnd,gw_gnd}),
    .FDLY         ({gw_gnd,gw_gnd,gw_gnd,gw_gnd})
);

defparam u_rpll.FCLKIN = "27";
defparam u_rpll.DYN_IDIV_SEL = "false";
defparam u_rpll.IDIV_SEL = 1;
defparam u_rpll.DYN_FBDIV_SEL = "false";
defparam u_rpll.FBDIV_SEL = 14;
defparam u_rpll.DYN_ODIV_SEL = "false";
defparam u_rpll.ODIV_SEL = 4;
defparam u_rpll.PSDA_SEL = "0000";
defparam u_rpll.DYN_DA_EN = "true";
defparam u_rpll.DUTYDA_SEL = "1000";
defparam u_rpll.CLKOUT_FT_DIR = 1'b1;
defparam u_rpll.CLKOUTP_FT_DIR = 1'b1;
defparam u_rpll.CLKOUT_DLY_STEP = 0;
defparam u_rpll.CLKOUTP_DLY_STEP = 0;
defparam u_rpll.CLKFB_SEL = "internal";
defparam u_rpll.CLKOUT_BYPASS = "false";
defparam u_rpll.CLKOUTP_BYPASS = "false";
defparam u_rpll.CLKOUTD_BYPASS = "false";
defparam u_rpll.DYN_SDIV_SEL = 2;
defparam u_rpll.CLKOUTD_SRC = "CLKOUT";
defparam u_rpll.CLKOUTD3_SRC = "CLKOUT";
defparam u_rpll.DEVICE = "GW2AR-18C";

assign serial_clk = clkout_ser;
assign pll_lock = lock;

// ---------------------------------------------------------------
// CLKDIV: 202.5 MHz / 5 = 40.5 MHz
// ---------------------------------------------------------------
CLKDIV u_clkdiv (
    .CLKOUT   (pix_clk),
    .HCLKIN   (clkout_ser),
    .RESETN   (lock),
    .CALIB    (1'b1)
);

defparam u_clkdiv.DIV_MODE = "5";
defparam u_clkdiv.GSREN = "false";

endmodule
