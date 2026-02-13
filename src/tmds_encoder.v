// =============================================================================
// TMDS Encoder (DVI)
// =============================================================================
// Implements the TMDS 8b/10b encoding as specified in the DVI specification.
// Each color channel is encoded independently.
//
// During blanking periods, control tokens are sent instead of video data.
// =============================================================================

module tmds_encoder (
    input  wire       clk,       // Pixel clock
    input  wire       rst_n,     // Active-low reset
    input  wire [7:0] data_in,   // 8-bit video data
    input  wire       de,        // Data enable
    input  wire       ctrl0,     // Control bit 0
    input  wire       ctrl1,     // Control bit 1
    output reg  [9:0] tmds_out   // 10-bit TMDS encoded output
);

// ---------------------------------------------------------------
// Count number of 1s in the input data
// ---------------------------------------------------------------
wire [3:0] n1_din = data_in[0] + data_in[1] + data_in[2] + data_in[3] +
                    data_in[4] + data_in[5] + data_in[6] + data_in[7];

// ---------------------------------------------------------------
// Stage 1: Choose XOR or XNOR based on number of 1s
// ---------------------------------------------------------------
wire use_xnor = (n1_din > 4'd4) || (n1_din == 4'd4 && data_in[0] == 1'b0);

reg [8:0] q_m;
always @(*) begin
    q_m[0] = data_in[0];
    if (use_xnor) begin
        q_m[1] = ~(q_m[0] ^ data_in[1]);
        q_m[2] = ~(q_m[1] ^ data_in[2]);
        q_m[3] = ~(q_m[2] ^ data_in[3]);
        q_m[4] = ~(q_m[3] ^ data_in[4]);
        q_m[5] = ~(q_m[4] ^ data_in[5]);
        q_m[6] = ~(q_m[5] ^ data_in[6]);
        q_m[7] = ~(q_m[6] ^ data_in[7]);
        q_m[8] = 1'b0;
    end else begin
        q_m[1] = q_m[0] ^ data_in[1];
        q_m[2] = q_m[1] ^ data_in[2];
        q_m[3] = q_m[2] ^ data_in[3];
        q_m[4] = q_m[3] ^ data_in[4];
        q_m[5] = q_m[4] ^ data_in[5];
        q_m[6] = q_m[5] ^ data_in[6];
        q_m[7] = q_m[6] ^ data_in[7];
        q_m[8] = 1'b1;
    end
end

// ---------------------------------------------------------------
// Count 1s and 0s in q_m[7:0]
// ---------------------------------------------------------------
wire [3:0] n1_qm = q_m[0] + q_m[1] + q_m[2] + q_m[3] +
                   q_m[4] + q_m[5] + q_m[6] + q_m[7];
wire [3:0] n0_qm = 4'd8 - n1_qm;

// ---------------------------------------------------------------
// Stage 2: DC balance with disparity counter
// ---------------------------------------------------------------
reg signed [4:0] disparity;  // Running disparity counter

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        tmds_out  <= 10'b1101010100;  // Control token for {0,0}
        disparity <= 5'sd0;
    end else begin
        if (de) begin
            // Video data period
            if (disparity == 5'sd0 || n1_qm == n0_qm) begin
                // No disparity adjustment needed
                tmds_out[9]   <= ~q_m[8];
                tmds_out[8]   <= q_m[8];
                tmds_out[7:0] <= q_m[8] ? q_m[7:0] : ~q_m[7:0];
                
                if (q_m[8] == 1'b0)
                    disparity <= disparity + (n0_qm - n1_qm);
                else
                    disparity <= disparity + (n1_qm - n0_qm);
            end else begin
                if ((disparity > 5'sd0 && n1_qm > n0_qm) ||
                    (disparity < 5'sd0 && n0_qm > n1_qm)) begin
                    // Invert data bits to balance
                    tmds_out[9]   <= 1'b1;
                    tmds_out[8]   <= q_m[8];
                    tmds_out[7:0] <= ~q_m[7:0];
                    disparity <= disparity + {q_m[8], 1'b0} + (n0_qm - n1_qm);
                end else begin
                    // Keep data bits as-is
                    tmds_out[9]   <= 1'b0;
                    tmds_out[8]   <= q_m[8];
                    tmds_out[7:0] <= q_m[7:0];
                    disparity <= disparity - {~q_m[8], 1'b0} + (n1_qm - n0_qm);
                end
            end
        end else begin
            // Control/blanking period
            disparity <= 5'sd0;
            case ({ctrl1, ctrl0})
                2'b00: tmds_out <= 10'b1101010100;
                2'b01: tmds_out <= 10'b0010101011;
                2'b10: tmds_out <= 10'b0101010100;
                2'b11: tmds_out <= 10'b1010101011;
            endcase
        end
    end
end

endmodule
