// =============================================================================
// VGA/HDMI Timing Generator
// =============================================================================
// Generates horizontal/vertical sync, data enable, and pixel coordinates
// for 800x600 @ 60Hz (SVGA standard, positive sync polarity).
//
// IMPORTANT: All outputs (hcnt, vcnt, de, hsync, vsync) are registered
// and aligned to the SAME clock edge. When de=1, hcnt/vcnt give the
// EXACT pixel coordinate being requested on that cycle.
//
// Implementation: uses an internal "next" counter one step ahead,
// then registers everything together so outputs are perfectly coherent.
// =============================================================================

module vga_timing #(
    parameter H_ACTIVE  = 800,
    parameter H_FP      = 40,
    parameter H_SYNC    = 128,
    parameter H_BP      = 88,
    parameter V_ACTIVE  = 600,
    parameter V_FP      = 1,
    parameter V_SYNC    = 4,
    parameter V_BP      = 23
)(
    input  wire        pix_clk,
    input  wire        rst_n,

    output reg         hsync,
    output reg         vsync,
    output reg         de,
    output reg  [10:0] hcnt,      // Pixel X during active (0..799)
    output reg  [10:0] vcnt       // Pixel Y during active (0..599)
);

localparam H_TOTAL = H_ACTIVE + H_FP + H_SYNC + H_BP;  // 1056
localparam V_TOTAL = V_ACTIVE + V_FP + V_SYNC + V_BP;    // 628

// ---------------------------------------------------------------
// Internal counters (always one step ahead of the registered output)
// ---------------------------------------------------------------
reg [10:0] x;   // 0 .. H_TOTAL-1
reg [10:0] y;   // 0 .. V_TOTAL-1

wire x_last = (x == H_TOTAL - 1);
wire y_last = (y == V_TOTAL - 1);

wire [10:0] x_next = x_last ? 11'd0 : (x + 11'd1);
wire [10:0] y_next = x_last ? (y_last ? 11'd0 : (y + 11'd1)) : y;

always @(posedge pix_clk or negedge rst_n) begin
    if (!rst_n) begin
        x <= 11'd0;
        y <= 11'd0;
    end else begin
        x <= x_next;
        y <= y_next;
    end
end

// ---------------------------------------------------------------
// Registered outputs: computed from CURRENT x,y (not next)
// All outputs update on the same clock edge -> perfectly aligned
// ---------------------------------------------------------------
always @(posedge pix_clk or negedge rst_n) begin
    if (!rst_n) begin
        hcnt  <= 11'd0;
        vcnt  <= 11'd0;
        de    <= 1'b0;
        hsync <= 1'b0;
        vsync <= 1'b0;
    end else begin
        hcnt  <= x;
        vcnt  <= y;
        de    <= (x < H_ACTIVE) && (y < V_ACTIVE);
        hsync <= (x >= H_ACTIVE + H_FP) && (x < H_ACTIVE + H_FP + H_SYNC);
        vsync <= (y >= V_ACTIVE + V_FP) && (y < V_ACTIVE + V_FP + V_SYNC);
    end
end

endmodule
