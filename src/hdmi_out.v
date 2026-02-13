// =============================================================================
// HDMI Output Module (DVI-compatible)
// =============================================================================
// Combines TMDS encoding + serialization for 3 data channels + clock.
// Uses Gowin OSER10 primitives for 10:1 serialization and ELVDS_OBUF
// for differential output on the Tang Nano 20K.
//
// Clock architecture:
//   - pix_clk   = pixel clock (25.175 MHz for 640x480)
//   - serial_clk = 5x pixel clock (125.875 MHz) for OSER10
// =============================================================================

module hdmi_out (
    input  wire       pix_clk,      // Pixel clock
    input  wire       serial_clk,   // 5x pixel clock
    input  wire       rst_n,        // Active-low reset

    // Video input
    input  wire [7:0] red,
    input  wire [7:0] green,
    input  wire [7:0] blue,
    input  wire       de,           // Data enable
    input  wire       hsync,
    input  wire       vsync,

    // HDMI TMDS differential outputs
    output wire       tmds_clk_p,
    output wire       tmds_clk_n,
    output wire [2:0] tmds_d_p,
    output wire [2:0] tmds_d_n
);

// ---------------------------------------------------------------
// TMDS Encoding (one encoder per channel)
// ---------------------------------------------------------------
wire [9:0] tmds_red, tmds_green, tmds_blue;

tmds_encoder enc_b (
    .clk      (pix_clk),
    .rst_n    (rst_n),
    .data_in  (blue),
    .de       (de),
    .ctrl0    (hsync),
    .ctrl1    (vsync),
    .tmds_out (tmds_blue)
);

tmds_encoder enc_g (
    .clk      (pix_clk),
    .rst_n    (rst_n),
    .data_in  (green),
    .de       (de),
    .ctrl0    (1'b0),
    .ctrl1    (1'b0),
    .tmds_out (tmds_green)
);

tmds_encoder enc_r (
    .clk      (pix_clk),
    .rst_n    (rst_n),
    .data_in  (red),
    .de       (de),
    .ctrl0    (1'b0),
    .ctrl1    (1'b0),
    .tmds_out (tmds_red)
);

// ---------------------------------------------------------------
// 10:1 Serialization using Gowin OSER10
// ---------------------------------------------------------------
wire ser_blue, ser_green, ser_red, ser_clk;

OSER10 ser_b (
    .Q    (ser_blue),
    .D0   (tmds_blue[0]),
    .D1   (tmds_blue[1]),
    .D2   (tmds_blue[2]),
    .D3   (tmds_blue[3]),
    .D4   (tmds_blue[4]),
    .D5   (tmds_blue[5]),
    .D6   (tmds_blue[6]),
    .D7   (tmds_blue[7]),
    .D8   (tmds_blue[8]),
    .D9   (tmds_blue[9]),
    .PCLK (pix_clk),
    .FCLK (serial_clk),
    .RESET(~rst_n)
);

OSER10 ser_g (
    .Q    (ser_green),
    .D0   (tmds_green[0]),
    .D1   (tmds_green[1]),
    .D2   (tmds_green[2]),
    .D3   (tmds_green[3]),
    .D4   (tmds_green[4]),
    .D5   (tmds_green[5]),
    .D6   (tmds_green[6]),
    .D7   (tmds_green[7]),
    .D8   (tmds_green[8]),
    .D9   (tmds_green[9]),
    .PCLK (pix_clk),
    .FCLK (serial_clk),
    .RESET(~rst_n)
);

OSER10 ser_r (
    .Q    (ser_red),
    .D0   (tmds_red[0]),
    .D1   (tmds_red[1]),
    .D2   (tmds_red[2]),
    .D3   (tmds_red[3]),
    .D4   (tmds_red[4]),
    .D5   (tmds_red[5]),
    .D6   (tmds_red[6]),
    .D7   (tmds_red[7]),
    .D8   (tmds_red[8]),
    .D9   (tmds_red[9]),
    .PCLK (pix_clk),
    .FCLK (serial_clk),
    .RESET(~rst_n)
);

// TMDS clock channel: alternating 1111100000 pattern
OSER10 ser_c (
    .Q    (ser_clk),
    .D0   (1'b1),
    .D1   (1'b1),
    .D2   (1'b1),
    .D3   (1'b1),
    .D4   (1'b1),
    .D5   (1'b0),
    .D6   (1'b0),
    .D7   (1'b0),
    .D8   (1'b0),
    .D9   (1'b0),
    .PCLK (pix_clk),
    .FCLK (serial_clk),
    .RESET(~rst_n)
);

// ---------------------------------------------------------------
// LVDS Differential Output Buffers (Gowin ELVDS_OBUF)
// ---------------------------------------------------------------
ELVDS_OBUF obuf_clk (
    .I  (ser_clk),
    .O  (tmds_clk_p),
    .OB (tmds_clk_n)
);

ELVDS_OBUF obuf_d0 (
    .I  (ser_blue),
    .O  (tmds_d_p[0]),
    .OB (tmds_d_n[0])
);

ELVDS_OBUF obuf_d1 (
    .I  (ser_green),
    .O  (tmds_d_p[1]),
    .OB (tmds_d_n[1])
);

ELVDS_OBUF obuf_d2 (
    .I  (ser_red),
    .O  (tmds_d_p[2]),
    .OB (tmds_d_n[2])
);

endmodule
