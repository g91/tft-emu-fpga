// =============================================================================
// Framebuffer Scaler
// =============================================================================
// Maps 800x600 VGA pixel coordinates to 320x280 framebuffer coordinates
// using 2x integer scaling, centered on screen.
//
// 320*2 = 640, 280*2 = 560 -> centered in 800x600:
//   H_OFFSET = (800 - 640) / 2 = 80 pixels left/right border
//   V_OFFSET = (600 - 560) / 2 = 20 pixels top/bottom border
//
// =============================================================================
// PIPELINE DIAGRAM  (all signals advance one row per clock edge)
// =============================================================================
//
//  Clock  |  Data path                  |  Control path
//  -------+-----------------------------+---------------------------
//  T      |  VGA outputs: hcnt,vcnt,de,hsync,vsync (all aligned)
//         |                             |
//  T+1    |  S0: fb_x_r, fb_y_r regs   |  S0: de_s0, hs_s0, vs_s0,
//         |      (address to FB)        |      in_content_s0
//         |                             |
//  T+2    |  S1: FB rd_data_332 ready   |  S1: de_s1, hs_s1, vs_s1,
//         |      (BSRAM read cycle 1)   |      in_content_s1
//         |                             |
//  T+3    |  S2: FB rd_r/g/b ready      |  S2: de_s2, hs_s2, vs_s2,
//         |      (RGB332->888 expand)   |      in_content_s2
//         |                             |
//  T+4    |  S3: pix_r = fb_r           |  S3: pix_de = de_s2
//         |      (output register)      |      pix_hs = hs_s2
//         |                             |      pix_vs = vs_s2
//  -------+-----------------------------+---------------------------
//
//  Data latency from fb_x_r(T+1) to pix_r(T+4) = 3 clocks
//  Control latency from de_s0(T+1) to pix_de(T+4) = 3 clocks
//  >> Perfectly aligned. <<
//
//  Total pipeline depth from VGA input to scaler output = 4 clocks.
//
// =============================================================================

module fb_scaler #(
    parameter H_ACTIVE = 800,
    parameter V_ACTIVE = 600,
    parameter FB_H     = 320,
    parameter FB_V     = 280
)(
    input  wire        pix_clk,
    input  wire        rst_n,

    // VGA timing inputs (all aligned from vga_timing)
    input  wire [10:0] hcnt,
    input  wire [10:0] vcnt,
    input  wire        de,
    input  wire        hsync,
    input  wire        vsync,

    // Framebuffer read interface
    output wire [8:0]  fb_x,      // 0..319
    output wire [8:0]  fb_y,      // 0..279
    input  wire [7:0]  fb_r,      // From framebuffer (2 clock read latency)
    input  wire [7:0]  fb_g,
    input  wire [7:0]  fb_b,

    // Pixel output (active video + sync)
    output reg  [7:0]  pix_r,
    output reg  [7:0]  pix_g,
    output reg  [7:0]  pix_b,
    output reg         pix_de,
    output reg         pix_hs,
    output reg         pix_vs
);

// ---------------------------------------------------------------
// Centering offsets
// ---------------------------------------------------------------
localparam H_OFFSET = (H_ACTIVE - FB_H * 2) / 2;  // 80
localparam V_OFFSET = (V_ACTIVE - FB_V * 2) / 2;   // 20

// ---------------------------------------------------------------
// Stage S0: Compute framebuffer address + register control signals
// ---------------------------------------------------------------
reg [8:0]  fb_x_r;
reg [8:0]  fb_y_r;
reg        in_content_s0;
reg        de_s0, hs_s0, vs_s0;

always @(posedge pix_clk or negedge rst_n) begin
    if (!rst_n) begin
        fb_x_r       <= 9'd0;
        fb_y_r       <= 9'd0;
        in_content_s0 <= 1'b0;
        de_s0        <= 1'b0;
        hs_s0        <= 1'b0;
        vs_s0        <= 1'b0;
    end else begin
        de_s0 <= de;
        hs_s0 <= hsync;
        vs_s0 <= vsync;

        if (hcnt >= H_OFFSET && hcnt < (H_OFFSET + FB_H * 2) &&
            vcnt >= V_OFFSET && vcnt < (V_OFFSET + FB_V * 2)) begin
            fb_x_r        <= (hcnt - H_OFFSET) >> 1;
            fb_y_r        <= (vcnt - V_OFFSET) >> 1;
            in_content_s0 <= 1'b1;
        end else begin
            fb_x_r        <= 9'd0;
            fb_y_r        <= 9'd0;
            in_content_s0 <= 1'b0;
        end
    end
end

// fb_x/fb_y drive the framebuffer read address
assign fb_x = fb_x_r;
assign fb_y = fb_y_r;

// ---------------------------------------------------------------
// Stage S1: Wait for BSRAM read cycle 1 (rd_data_332 latched inside FB)
// ---------------------------------------------------------------
reg de_s1, hs_s1, vs_s1;
reg in_content_s1;

always @(posedge pix_clk or negedge rst_n) begin
    if (!rst_n) begin
        de_s1         <= 1'b0;
        hs_s1         <= 1'b0;
        vs_s1         <= 1'b0;
        in_content_s1 <= 1'b0;
    end else begin
        de_s1         <= de_s0;
        hs_s1         <= hs_s0;
        vs_s1         <= vs_s0;
        in_content_s1 <= in_content_s0;
    end
end

// ---------------------------------------------------------------
// Stage S2: Wait for BSRAM read cycle 2 (rd_r/g/b available from FB)
// ---------------------------------------------------------------
reg de_s2, hs_s2, vs_s2;
reg in_content_s2;

always @(posedge pix_clk or negedge rst_n) begin
    if (!rst_n) begin
        de_s2         <= 1'b0;
        hs_s2         <= 1'b0;
        vs_s2         <= 1'b0;
        in_content_s2 <= 1'b0;
    end else begin
        de_s2         <= de_s1;
        hs_s2         <= hs_s1;
        vs_s2         <= vs_s1;
        in_content_s2 <= in_content_s1;
    end
end

// ---------------------------------------------------------------
// Stage S3: Output register - mux FB data or black border
// ---------------------------------------------------------------
// At this point fb_r/g/b contain the pixel data from S0's address.
// de_s2/in_content_s2 are the matching control signals.
// We register one more time for clean output to TMDS encoder.
always @(posedge pix_clk or negedge rst_n) begin
    if (!rst_n) begin
        pix_r  <= 8'd0;
        pix_g  <= 8'd0;
        pix_b  <= 8'd0;
        pix_de <= 1'b0;
        pix_hs <= 1'b0;
        pix_vs <= 1'b0;
    end else begin
        pix_de <= de_s2;
        pix_hs <= hs_s2;
        pix_vs <= vs_s2;

        if (in_content_s2) begin
            pix_r <= fb_r;
            pix_g <= fb_g;
            pix_b <= fb_b;
        end else begin
            pix_r <= 8'd0;
            pix_g <= 8'd0;
            pix_b <= 8'd0;
        end
    end
end

endmodule
