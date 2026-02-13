// =============================================================================
// Simple dual-port RAM submodule for BSRAM inference
// =============================================================================
// This is an isolated, minimal RAM module in its own file.
// Gowin reliably infers BSRAM when the pattern is this simple and the module
// is in a separate compilation unit from the address arithmetic.
// =============================================================================
module fb_dpram #(
    parameter DEPTH = 76800,
    parameter AW    = 17       // ceil(log2(DEPTH))
)(
    input  wire         wr_clk,
    input  wire         wr_en,
    input  wire [AW-1:0] wr_addr,
    input  wire [7:0]   wr_data,
    input  wire         rd_clk,
    input  wire [AW-1:0] rd_addr,
    output reg  [7:0]   rd_data
);
    reg [7:0] mem [0:DEPTH-1];

    always @(posedge wr_clk) begin
        if (wr_en)
            mem[wr_addr] <= wr_data;
    end

    always @(posedge rd_clk) begin
        rd_data <= mem[rd_addr];
    end
endmodule
