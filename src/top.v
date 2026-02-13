// =============================================================================
// Top-Level Module: TFT SPI to HDMI Bridge
// =============================================================================
// Captures SPI display data from an ESP32-P4 driving a TFT (ILI9341/ST7789),
// stores it in an on-chip framebuffer, and outputs via HDMI at 800x600 @ 60Hz
// with 2x integer scaling centered on screen.
//
// Target: Tang Nano 20K (Gowin GW2AR-LV18QN88C8/I7)
// Crystal: 27 MHz onboard
// HDMI: On-board HDMI connector
// SPI: Connected via GPIO header pins
// =============================================================================

module top (
    // System
    input  wire       clk_27m,      // 27 MHz crystal oscillator (pin 4)
    input  wire       btn_rst,      // Reset button S1 (active high, active low)

    // SPI input from ESP32-P4 (directly on GPIO header)
    input  wire       spi_clk_in,   // SPI Clock
    input  wire       spi_mosi_in,  // SPI MOSI (Master Out Slave In)
    input  wire       spi_cs_n_in,  // SPI Chip Select (active low)
    input  wire       spi_dc_in,    // SPI Data/Command select

    // HDMI output (directly on board HDMI connector)
    output wire       tmds_clk_p,
    output wire       tmds_clk_n,
    output wire [2:0] tmds_d_p,
    output wire [2:0] tmds_d_n,

    // Status LEDs
    output wire [5:0] led
);

// =================================================================
// Clock generation
// =================================================================
wire serial_clk;   // 202.5 MHz (5x pixel clock)
wire pix_clk;      // 40.5 MHz (pixel clock for 800x600)
wire pll_lock;

hdmi_pll u_pll (
    .clkin      (clk_27m),
    .serial_clk (serial_clk),
    .pix_clk    (pix_clk),
    .pll_lock   (pll_lock)
);

// =================================================================
// Reset synchronization
// =================================================================
wire rst_n_raw = ~btn_rst & pll_lock;

reg [3:0] rst_sync;
always @(posedge clk_27m or negedge rst_n_raw) begin
    if (!rst_n_raw)
        rst_sync <= 4'b0;
    else
        rst_sync <= {rst_sync[2:0], 1'b1};
end
wire sys_rst_n = rst_sync[3];

reg [3:0] pix_rst_sync;
always @(posedge pix_clk or negedge rst_n_raw) begin
    if (!rst_n_raw)
        pix_rst_sync <= 4'b0;
    else
        pix_rst_sync <= {pix_rst_sync[2:0], 1'b1};
end
wire pix_rst_n = pix_rst_sync[3];

// =================================================================
// SPI Receiver
// =================================================================
wire        pixel_wr;
wire [15:0] pixel_data;
wire [8:0]  pixel_x;
wire [8:0]  pixel_y;

spi_receiver #(
    .H_RES (320),
    .V_RES (280)
) u_spi (
    .clk       (clk_27m),
    .rst_n     (sys_rst_n),
    .spi_clk   (spi_clk_in),
    .spi_mosi  (spi_mosi_in),
    .spi_cs_n  (spi_cs_n_in),
    .spi_dc    (spi_dc_in),
    .pixel_wr  (pixel_wr),
    .pixel_data(pixel_data),
    .pixel_x   (pixel_x),
    .pixel_y   (pixel_y)
);

// =================================================================
// SPI Signal Detection (no_signal only before first data received)
// =================================================================
// Shows "NO SIGNAL" only until the first pixel write is ever received.
// Once data has been received at least once, the framebuffer image is
// shown permanently, just like a real TFT display holds its contents.

reg        no_signal_sys;  // In 27 MHz clock domain
reg        ever_received;  // Latches high once first pixel arrives

always @(posedge clk_27m or negedge sys_rst_n) begin
    if (!sys_rst_n) begin
        no_signal_sys <= 1'b1;  // Start with no signal
        ever_received <= 1'b0;
    end else begin
        if (pixel_wr) begin
            ever_received <= 1'b1;
            no_signal_sys <= 1'b0;
        end
    end
end

// Cross no_signal into pixel clock domain (3-stage synchronizer)
reg [2:0] no_signal_sync;
always @(posedge pix_clk or negedge pix_rst_n) begin
    if (!pix_rst_n)
        no_signal_sync <= 3'b111; // Default to no signal
    else
        no_signal_sync <= {no_signal_sync[1:0], no_signal_sys};
end
wire no_signal_pix = no_signal_sync[2];

// =================================================================
// Framebuffer (320x280, RGB332 stored, RGB888 output)
// =================================================================
wire [8:0] fb_rd_x;
wire [8:0] fb_rd_y;
wire [7:0] fb_r, fb_g, fb_b;

framebuffer #(
    .H_RES (320),
    .V_RES (280)
) u_fb (
    // Write port (system clock domain)
    .wr_clk  (clk_27m),
    .wr_en   (pixel_wr),
    .wr_data (pixel_data),
    .wr_x    (pixel_x),
    .wr_y    (pixel_y),
    // Read port (pixel clock domain)
    .rd_clk  (pix_clk),
    .rd_x    (fb_rd_x),
    .rd_y    (fb_rd_y),
    .rd_r    (fb_r),
    .rd_g    (fb_g),
    .rd_b    (fb_b)
);

// =================================================================
// VGA Timing Generator (800x600 @ 60Hz)
// =================================================================
wire       vga_hsync, vga_vsync, vga_de;
wire [10:0] vga_hcnt, vga_vcnt;

vga_timing #(
    .H_ACTIVE (800),
    .H_FP     (40),
    .H_SYNC   (128),
    .H_BP     (88),
    .V_ACTIVE (600),
    .V_FP     (1),
    .V_SYNC   (4),
    .V_BP     (23)
) u_vga (
    .pix_clk (pix_clk),
    .rst_n   (pix_rst_n),
    .hsync   (vga_hsync),
    .vsync   (vga_vsync),
    .de      (vga_de),
    .hcnt    (vga_hcnt),
    .vcnt    (vga_vcnt)
);

// =================================================================
// Framebuffer Scaler (320x280 -> 640x560 centered in 800x600)
// =================================================================
// Pipeline depth: 4 clocks from VGA input to scaler output.
wire [7:0] scaler_r, scaler_g, scaler_b;
wire       scaler_de, scaler_hs, scaler_vs;

fb_scaler u_scaler (
    .pix_clk (pix_clk),
    .rst_n   (pix_rst_n),
    .hcnt    (vga_hcnt),
    .vcnt    (vga_vcnt),
    .de      (vga_de),
    .hsync   (vga_hsync),
    .vsync   (vga_vsync),
    .fb_x    (fb_rd_x),
    .fb_y    (fb_rd_y),
    .fb_r    (fb_r),
    .fb_g    (fb_g),
    .fb_b    (fb_b),
    .pix_r   (scaler_r),
    .pix_g   (scaler_g),
    .pix_b   (scaler_b),
    .pix_de  (scaler_de),
    .pix_hs  (scaler_hs),
    .pix_vs  (scaler_vs)
);

// =================================================================
// Pipeline-delayed hcnt/vcnt for OSD (match scaler pipeline depth)
// =================================================================
// Scaler has 4-clock pipeline from VGA inputs to scaler output.
// OSD adds 2 more clocks internally (font ROM + output register).
// So total hcnt delay needed = 4 (scaler) + 0 (OSD uses hcnt
// combinationally before its first register).
// OSD sees hcnt, computes font address (comb), then:
//   +1 clock: font_rom output ready, control signals delayed
//   +1 clock: output mux register
// So OSD adds 2 clocks. We need hcnt delayed by 4 clocks to be
// aligned with the scaler output at the OSD input.
reg [10:0] hcnt_d1, hcnt_d2, hcnt_d3, hcnt_d4;
reg [10:0] vcnt_d1, vcnt_d2, vcnt_d3, vcnt_d4;
always @(posedge pix_clk) begin
    hcnt_d1 <= vga_hcnt; hcnt_d2 <= hcnt_d1; hcnt_d3 <= hcnt_d2; hcnt_d4 <= hcnt_d3;
    vcnt_d1 <= vga_vcnt; vcnt_d2 <= vcnt_d1; vcnt_d3 <= vcnt_d2; vcnt_d4 <= vcnt_d3;
end

// =================================================================
// OSD "No Signal" Overlay
// =================================================================
wire [7:0] hdmi_r, hdmi_g, hdmi_b;
wire       hdmi_de, hdmi_hs, hdmi_vs;

osd_nosignal u_osd (
    .pix_clk   (pix_clk),
    .rst_n     (pix_rst_n),
    .no_signal (no_signal_pix),
    .hcnt      (hcnt_d4),
    .vcnt      (vcnt_d4),
    .in_r      (scaler_r),
    .in_g      (scaler_g),
    .in_b      (scaler_b),
    .in_de     (scaler_de),
    .in_hs     (scaler_hs),
    .in_vs     (scaler_vs),
    .out_r     (hdmi_r),
    .out_g     (hdmi_g),
    .out_b     (hdmi_b),
    .out_de    (hdmi_de),
    .out_hs    (hdmi_hs),
    .out_vs    (hdmi_vs)
);

// =================================================================
// HDMI Output (DVI-compatible TMDS encoding + serialization)
// =================================================================
hdmi_out u_hdmi (
    .pix_clk    (pix_clk),
    .serial_clk (serial_clk),
    .rst_n      (pix_rst_n),
    .red        (hdmi_r),
    .green      (hdmi_g),
    .blue       (hdmi_b),
    .de         (hdmi_de),
    .hsync      (hdmi_hs),
    .vsync      (hdmi_vs),
    .tmds_clk_p (tmds_clk_p),
    .tmds_clk_n (tmds_clk_n),
    .tmds_d_p   (tmds_d_p),
    .tmds_d_n   (tmds_d_n)
);

// =================================================================
// Status LEDs
// =================================================================
// LED active low on Tang Nano 20K
reg [25:0] heartbeat_cnt;
always @(posedge clk_27m or negedge sys_rst_n) begin
    if (!sys_rst_n)
        heartbeat_cnt <= 26'd0;
    else
        heartbeat_cnt <= heartbeat_cnt + 26'd1;
end

assign led[0] = ~pll_lock;                   // LED0: PLL locked (on = locked)
assign led[1] = ~sys_rst_n;                  // LED1: Reset active
assign led[2] = spi_cs_n_in;                 // LED2: SPI active (on = CS low)
assign led[3] = ~heartbeat_cnt[25];          // LED3: Heartbeat (~1Hz)
assign led[4] = ~pixel_wr;                   // LED4: Pixel write activity
assign led[5] = ~no_signal_sys;              // LED5: No signal (on = no signal)

endmodule


// =============================================================================
// Bitmap Font ROM for OSD Text
// =============================================================================
// Contains 8x16 pixel bitmaps for the characters needed to display
// "DOMO" on screen. Uses a compact indexed lookup.
//
// Character index:
//   0 = 'D'
//   1 = 'O'
//   2 = 'M'
//   (unused: 3..7)
//
// Each character is 8 pixels wide, 16 pixels tall.
// Each row is stored as 8 bits (MSB = leftmost pixel).
// =============================================================================

module font_rom (
    input  wire        clk,
    input  wire [2:0]  char_idx,    // Character index (0..7)
    input  wire [3:0]  row,         // Row within character (0..15)
    output reg  [7:0]  bitmap       // 8-bit pixel row (1 = foreground)
);

wire [6:0] addr = {char_idx, row};

always @(posedge clk) begin
    case (addr)
        // ---- 'D' (idx 0) ----
        7'h00: bitmap <= 8'b00000000;
        7'h01: bitmap <= 8'b00000000;
        7'h02: bitmap <= 8'b11111100;
        7'h03: bitmap <= 8'b11000110;
        7'h04: bitmap <= 8'b11000011;
        7'h05: bitmap <= 8'b11000011;
        7'h06: bitmap <= 8'b11000011;
        7'h07: bitmap <= 8'b11000011;
        7'h08: bitmap <= 8'b11000011;
        7'h09: bitmap <= 8'b11000011;
        7'h0A: bitmap <= 8'b11000110;
        7'h0B: bitmap <= 8'b11111100;
        7'h0C: bitmap <= 8'b00000000;
        7'h0D: bitmap <= 8'b00000000;
        7'h0E: bitmap <= 8'b00000000;
        7'h0F: bitmap <= 8'b00000000;

        // ---- 'O' (idx 1) ----
        7'h10: bitmap <= 8'b00000000;
        7'h11: bitmap <= 8'b00000000;
        7'h12: bitmap <= 8'b00111100;
        7'h13: bitmap <= 8'b01100110;
        7'h14: bitmap <= 8'b11000011;
        7'h15: bitmap <= 8'b11000011;
        7'h16: bitmap <= 8'b11000011;
        7'h17: bitmap <= 8'b11000011;
        7'h18: bitmap <= 8'b11000011;
        7'h19: bitmap <= 8'b11000011;
        7'h1A: bitmap <= 8'b01100110;
        7'h1B: bitmap <= 8'b00111100;
        7'h1C: bitmap <= 8'b00000000;
        7'h1D: bitmap <= 8'b00000000;
        7'h1E: bitmap <= 8'b00000000;
        7'h1F: bitmap <= 8'b00000000;

        // ---- 'M' (idx 2) ----
        7'h20: bitmap <= 8'b00000000;
        7'h21: bitmap <= 8'b00000000;
        7'h22: bitmap <= 8'b11000011;
        7'h23: bitmap <= 8'b11100111;
        7'h24: bitmap <= 8'b11111111;
        7'h25: bitmap <= 8'b11011011;
        7'h26: bitmap <= 8'b11011011;
        7'h27: bitmap <= 8'b11000011;
        7'h28: bitmap <= 8'b11000011;
        7'h29: bitmap <= 8'b11000011;
        7'h2A: bitmap <= 8'b11000011;
        7'h2B: bitmap <= 8'b11000011;
        7'h2C: bitmap <= 8'b00000000;
        7'h2D: bitmap <= 8'b00000000;
        7'h2E: bitmap <= 8'b00000000;
        7'h2F: bitmap <= 8'b00000000;

        default: bitmap <= 8'b00000000;
    endcase
end

endmodule


// =============================================================================
// OSD Bouncing "DOMO" Logo (DVD-style screensaver)
// =============================================================================
// When no_signal is asserted, displays "DOMO" text bouncing around the screen
// like the classic DVD logo screensaver. The text moves diagonally and bounces
// off all 4 edges, changing color on each bounce.
//
// Text: "DOMO" = 4 characters at 3x scale = 96 pixels wide, 48 pixels tall.
// Movement: 2 pixels/frame at 60 fps = smooth diagonal motion.
// Colors cycle through 8 bright colors on each wall bounce.
//
// When no_signal is deasserted, passes video through unchanged.
// =============================================================================

module osd_nosignal (
    input  wire        pix_clk,
    input  wire        rst_n,
    input  wire        no_signal,

    input  wire [10:0] hcnt,
    input  wire [10:0] vcnt,

    input  wire [7:0]  in_r,
    input  wire [7:0]  in_g,
    input  wire [7:0]  in_b,
    input  wire        in_de,
    input  wire        in_hs,
    input  wire        in_vs,

    output reg  [7:0]  out_r,
    output reg  [7:0]  out_g,
    output reg  [7:0]  out_b,
    output reg         out_de,
    output reg         out_hs,
    output reg         out_vs
);

// ---------------------------------------------------------------
// Text layout: "DOMO" at 3x scale
// ---------------------------------------------------------------
localparam TEXT_LEN  = 4;        // 4 characters
localparam CHAR_W    = 8;        // Base char width
localparam CHAR_H    = 16;       // Base char height
localparam SCALE     = 3;        // 3x rendering scale
localparam SCALED_W  = CHAR_W * SCALE;    // 24 pixels per char
localparam SCALED_H  = CHAR_H * SCALE;    // 48 pixels tall
localparam TEXT_W    = TEXT_LEN * SCALED_W; // 96 pixels total width
localparam TEXT_H    = SCALED_H;            // 48 pixels total height

// Screen boundaries for bouncing
localparam H_ACTIVE  = 800;
localparam V_ACTIVE  = 600;
localparam X_MAX     = H_ACTIVE - TEXT_W;  // 704
localparam Y_MAX     = V_ACTIVE - TEXT_H;  // 552

// Movement speed (pixels per frame)
localparam SPEED     = 2;

// ---------------------------------------------------------------
// Frame tick: detect vsync rising edge to advance animation
// ---------------------------------------------------------------
reg vs_prev;
always @(posedge pix_clk or negedge rst_n) begin
    if (!rst_n)
        vs_prev <= 1'b0;
    else
        vs_prev <= in_vs;
end
wire frame_tick = in_vs && !vs_prev;  // Rising edge of vsync

// ---------------------------------------------------------------
// Bouncing position + direction
// ---------------------------------------------------------------
reg [10:0] pos_x;     // Current X position (0..X_MAX)
reg [10:0] pos_y;     // Current Y position (0..Y_MAX)
reg        dir_x;     // 0 = moving right, 1 = moving left
reg        dir_y;     // 0 = moving down, 1 = moving up
reg [2:0]  color_idx; // Current color (0..7), changes on bounce

always @(posedge pix_clk or negedge rst_n) begin
    if (!rst_n) begin
        pos_x     <= 11'd100;
        pos_y     <= 11'd80;
        dir_x     <= 1'b0;
        dir_y     <= 1'b0;
        color_idx <= 3'd0;
    end else if (frame_tick && no_signal) begin
        // --- X movement ---
        if (!dir_x) begin
            // Moving right
            if (pos_x + SPEED >= X_MAX) begin
                pos_x     <= X_MAX;
                dir_x     <= 1'b1;
                color_idx <= color_idx + 3'd1;
            end else begin
                pos_x <= pos_x + SPEED;
            end
        end else begin
            // Moving left
            if (pos_x < SPEED) begin
                pos_x     <= 11'd0;
                dir_x     <= 1'b0;
                color_idx <= color_idx + 3'd1;
            end else begin
                pos_x <= pos_x - SPEED;
            end
        end

        // --- Y movement ---
        if (!dir_y) begin
            // Moving down
            if (pos_y + SPEED >= Y_MAX) begin
                pos_y     <= Y_MAX;
                dir_y     <= 1'b1;
                color_idx <= color_idx + 3'd1;
            end else begin
                pos_y <= pos_y + SPEED;
            end
        end else begin
            // Moving up
            if (pos_y < SPEED) begin
                pos_y     <= 11'd0;
                dir_y     <= 1'b0;
                color_idx <= color_idx + 3'd1;
            end else begin
                pos_y <= pos_y - SPEED;
            end
        end
    end
end

// ---------------------------------------------------------------
// Color palette (cycles on each bounce)
// ---------------------------------------------------------------
reg [7:0] text_r, text_g, text_b;
always @(*) begin
    case (color_idx)
        3'd0: begin text_r = 8'hFF; text_g = 8'h40; text_b = 8'h40; end // Red
        3'd1: begin text_r = 8'h40; text_g = 8'hFF; text_b = 8'h40; end // Green
        3'd2: begin text_r = 8'h40; text_g = 8'h80; text_b = 8'hFF; end // Blue
        3'd3: begin text_r = 8'hFF; text_g = 8'hFF; text_b = 8'h40; end // Yellow
        3'd4: begin text_r = 8'hFF; text_g = 8'h40; text_b = 8'hFF; end // Magenta
        3'd5: begin text_r = 8'h40; text_g = 8'hFF; text_b = 8'hFF; end // Cyan
        3'd6: begin text_r = 8'hFF; text_g = 8'hA0; text_b = 8'h20; end // Orange
        3'd7: begin text_r = 8'hFF; text_g = 8'hFF; text_b = 8'hFF; end // White
    endcase
end

// ---------------------------------------------------------------
// Hit test: is current pixel inside the text bounding box?
// ---------------------------------------------------------------
wire [10:0] px_x = hcnt;
wire [10:0] px_y = vcnt;

wire in_text_x = (px_x >= pos_x) && (px_x < pos_x + TEXT_W);
wire in_text_y = (px_y >= pos_y) && (px_y < pos_y + TEXT_H);
wire in_text   = in_text_x && in_text_y;

// Position within text bounding box
wire [10:0] local_x = px_x - pos_x;  // 0..95
wire [10:0] local_y = px_y - pos_y;  // 0..47

// Which character (0..3) and font coordinates (divided by scale=3)
// Division by 3: char column is 24 pixels wide, so char_pos = local_x / 24
// We use local_x[6:0] (0..95) and divide by 24:
//   0..23 -> char 0 (D), 24..47 -> char 1 (O), 48..71 -> char 2 (M), 72..95 -> char 3 (O)
wire [6:0] lx = local_x[6:0];
wire [5:0] ly = local_y[5:0];

// Character position (0..3) = local_x / 24
// Using comparison chain (synthesizes better than divide)
wire [1:0] char_pos = (lx < 7'd24) ? 2'd0 :
                      (lx < 7'd48) ? 2'd1 :
                      (lx < 7'd72) ? 2'd2 : 2'd3;

// Pixel within character cell (0..23) = local_x % 24
wire [4:0] in_char_x = (char_pos == 2'd0) ? lx[4:0] :
                        (char_pos == 2'd1) ? (lx - 7'd24) :
                        (char_pos == 2'd2) ? (lx - 7'd48) :
                                             (lx - 7'd72);

// Font ROM coordinates: divide by scale factor of 3
// For divide-by-3 of a 5-bit value (0..23):
// Use a simple lookup to avoid expensive division
reg [2:0] font_col_comb;
always @(*) begin
    case (in_char_x)
        5'd0, 5'd1, 5'd2:   font_col_comb = 3'd0;
        5'd3, 5'd4, 5'd5:   font_col_comb = 3'd1;
        5'd6, 5'd7, 5'd8:   font_col_comb = 3'd2;
        5'd9, 5'd10, 5'd11: font_col_comb = 3'd3;
        5'd12,5'd13,5'd14:  font_col_comb = 3'd4;
        5'd15,5'd16,5'd17:  font_col_comb = 3'd5;
        5'd18,5'd19,5'd20:  font_col_comb = 3'd6;
        default:             font_col_comb = 3'd7;
    endcase
end

reg [3:0] font_row_comb;
always @(*) begin
    case (ly)
        6'd0, 6'd1, 6'd2:   font_row_comb = 4'd0;
        6'd3, 6'd4, 6'd5:   font_row_comb = 4'd1;
        6'd6, 6'd7, 6'd8:   font_row_comb = 4'd2;
        6'd9, 6'd10,6'd11:  font_row_comb = 4'd3;
        6'd12,6'd13,6'd14:  font_row_comb = 4'd4;
        6'd15,6'd16,6'd17:  font_row_comb = 4'd5;
        6'd18,6'd19,6'd20:  font_row_comb = 4'd6;
        6'd21,6'd22,6'd23:  font_row_comb = 4'd7;
        6'd24,6'd25,6'd26:  font_row_comb = 4'd8;
        6'd27,6'd28,6'd29:  font_row_comb = 4'd9;
        6'd30,6'd31,6'd32:  font_row_comb = 4'd10;
        6'd33,6'd34,6'd35:  font_row_comb = 4'd11;
        6'd36,6'd37,6'd38:  font_row_comb = 4'd12;
        6'd39,6'd40,6'd41:  font_row_comb = 4'd13;
        6'd42,6'd43,6'd44:  font_row_comb = 4'd14;
        default:             font_row_comb = 4'd15;
    endcase
end

// ---------------------------------------------------------------
// Character lookup: "DOMO"
// ---------------------------------------------------------------
// D=0, O=1, M=2, O=1
reg [2:0] char_index;
always @(*) begin
    case (char_pos)
        2'd0: char_index = 3'd0;  // D
        2'd1: char_index = 3'd1;  // O
        2'd2: char_index = 3'd2;  // M
        2'd3: char_index = 3'd1;  // O
    endcase
end

// ---------------------------------------------------------------
// Font ROM instance
// ---------------------------------------------------------------
wire [7:0] font_bitmap;

font_rom u_font (
    .clk      (pix_clk),
    .char_idx (char_index),
    .row      (font_row_comb),
    .bitmap   (font_bitmap)
);

// ---------------------------------------------------------------
// Pipeline stage 1: delay control signals to match font ROM latency
// ---------------------------------------------------------------
reg        in_text_d1;
reg [2:0]  font_col_d1;
reg [7:0]  in_r_d1, in_g_d1, in_b_d1;
reg        in_de_d1, in_hs_d1, in_vs_d1;
reg        no_signal_d1;
reg [7:0]  text_r_d1, text_g_d1, text_b_d1;

always @(posedge pix_clk or negedge rst_n) begin
    if (!rst_n) begin
        in_text_d1   <= 1'b0;
        font_col_d1  <= 3'd0;
        in_r_d1  <= 8'd0;
        in_g_d1  <= 8'd0;
        in_b_d1  <= 8'd0;
        in_de_d1 <= 1'b0;
        in_hs_d1 <= 1'b0;
        in_vs_d1 <= 1'b0;
        no_signal_d1 <= 1'b0;
        text_r_d1 <= 8'd0;
        text_g_d1 <= 8'd0;
        text_b_d1 <= 8'd0;
    end else begin
        in_text_d1   <= in_text;
        font_col_d1  <= font_col_comb;
        in_r_d1  <= in_r;
        in_g_d1  <= in_g;
        in_b_d1  <= in_b;
        in_de_d1 <= in_de;
        in_hs_d1 <= in_hs;
        in_vs_d1 <= in_vs;
        no_signal_d1 <= no_signal;
        text_r_d1 <= text_r;
        text_g_d1 <= text_g;
        text_b_d1 <= text_b;
    end
end

// Font pixel hit (MSB = leftmost column)
wire font_pixel = in_text_d1 & font_bitmap[3'd7 - font_col_d1];

// ---------------------------------------------------------------
// Pipeline stage 2: output register with mux
// ---------------------------------------------------------------
always @(posedge pix_clk or negedge rst_n) begin
    if (!rst_n) begin
        out_r  <= 8'd0;
        out_g  <= 8'd0;
        out_b  <= 8'd0;
        out_de <= 1'b0;
        out_hs <= 1'b0;
        out_vs <= 1'b0;
    end else begin
        out_de <= in_de_d1;
        out_hs <= in_hs_d1;
        out_vs <= in_vs_d1;

        if (no_signal_d1 && in_de_d1) begin
            if (font_pixel) begin
                // Colored text (DVD-style color cycling)
                out_r <= text_r_d1;
                out_g <= text_g_d1;
                out_b <= text_b_d1;
            end else begin
                // Black background
                out_r <= 8'h00;
                out_g <= 8'h00;
                out_b <= 8'h00;
            end
        end else begin
            // Pass through framebuffer video
            out_r <= in_r_d1;
            out_g <= in_g_d1;
            out_b <= in_b_d1;
        end
    end
end

endmodule
