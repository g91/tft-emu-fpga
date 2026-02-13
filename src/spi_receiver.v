// =============================================================================
// SPI TFT Display Signal Receiver (Robust Cross-Clock Domain)
// =============================================================================
// Captures SPI signals (CLK, MOSI, CS, DC) from an ESP32-P4 driving a
// TFT display (e.g. ILI9341/ST7789 320x240 RGB565).
//
// ARCHITECTURE:
// The entire byte assembly AND TFT command decoder run in the SPI clock
// domain. This eliminates any possibility of dropped bytes regardless of
// SPI clock speed (40-80 MHz).
//
// Only the final pixel writes (x, y, RGB565 data) are crossed to the
// system clock domain using a toggle-handshake CDC. Since each pixel
// requires 2 SPI bytes, the CDC only needs to transfer data at half
// the byte rate, giving plenty of margin:
//   - At 80 MHz SPI: one pixel every 200 ns, CDC latency ~111 ns -> OK
//   - At 40 MHz SPI: one pixel every 400 ns, CDC latency ~111 ns -> easy
//
// =============================================================================

module spi_receiver #(
    parameter H_RES    = 320,  // TFT horizontal resolution
    parameter V_RES    = 280, // TFT vertical resolution (280 to capture full content area)
    parameter Y_OFFSET = 40   // Skip this many top rows to shift capture window down
)(
    input  wire        clk,         // FPGA system clock (27 MHz)
    input  wire        rst_n,       // Active-low reset (system domain)

    // SPI interface (directly from ESP32-P4 GPIO)
    input  wire        spi_clk,     // SPI clock from ESP32 (up to 80 MHz)
    input  wire        spi_mosi,    // SPI MOSI data
    input  wire        spi_cs_n,    // SPI chip select (active low)
    input  wire        spi_dc,      // Data/Command select (0=command, 1=data)

    // Pixel output to framebuffer (system clock domain)
    output reg         pixel_wr,    // Write enable for one clock cycle
    output reg  [15:0] pixel_data,  // RGB565 pixel data
    output reg  [8:0]  pixel_x,     // Pixel X coordinate (0..319)
    output reg  [8:0]  pixel_y      // Pixel Y coordinate (0..279)
);

// =================================================================
// SPI Clock Domain: Shift register + byte assembly
// =================================================================
reg [7:0]  spi_shift;
reg [2:0]  spi_bit_cnt;

always @(posedge spi_clk or posedge spi_cs_n) begin
    if (spi_cs_n) begin
        spi_shift   <= 8'd0;
        spi_bit_cnt <= 3'd0;
    end else begin
        spi_shift   <= {spi_shift[6:0], spi_mosi};
        spi_bit_cnt <= spi_bit_cnt + 3'd1;
    end
end

// Byte completed signal (valid for 1 SPI clock cycle)
wire byte_done = (!spi_cs_n) && (spi_bit_cnt == 3'd7);
wire [7:0] assembled_byte = {spi_shift[6:0], spi_mosi};

// =================================================================
// SPI Clock Domain: TFT Command Decoder
// =================================================================
// Runs entirely in SPI clock domain - no bytes can be dropped.

localparam CMD_CASET   = 8'h2A;
localparam CMD_RASET   = 8'h2B;
localparam CMD_RAMWR   = 8'h2C;
localparam CMD_RAMWRC  = 8'h3C;

localparam ST_IDLE     = 3'd0;
localparam ST_CASET    = 3'd1;
localparam ST_RASET    = 3'd2;
localparam ST_PIXEL_HI = 3'd3;
localparam ST_PIXEL_LO = 3'd4;

reg [2:0] state;
reg [2:0] param_cnt;

// Address window registers (persistent across CS toggles)
// These use a power-on reset derived from system rst_n, not spi_cs_n.
reg [8:0] col_start, col_end;
reg [8:0] row_start, row_end;
reg [8:0] cur_col;
reg [8:0] cur_row;

// Temp for high byte of multi-byte params
reg [7:0] param_hi;

// Pixel output latch (SPI domain)
reg [15:0] spi_pixel_data;
reg [8:0]  spi_pixel_x;
reg [8:0]  spi_pixel_y;  // 9 bits to match cur_row
reg        spi_pixel_toggle;  // Toggles each time a pixel is ready

// =================================================================
// SPI Domain: State machine + command decoder
// =================================================================
// Uses posedge spi_cs_n as async reset so that the state machine
// immediately resets the moment CS goes high, even when the SPI
// clock has stopped. This is critical because the ESP32 idles the
// SPI clock while CS is high.

// State machine registers - these get async-reset by CS
// (separate block since they're the only ones that need CS reset)
always @(posedge spi_clk or posedge spi_cs_n) begin
    if (spi_cs_n) begin
        state     <= ST_IDLE;
        param_cnt <= 3'd0;
    end else if (byte_done) begin
        if (!spi_dc) begin
            // ---- COMMAND BYTE (DC=0) ----
            param_cnt <= 3'd0;
            case (assembled_byte)
                CMD_CASET: state <= ST_CASET;
                CMD_RASET: state <= ST_RASET;
                CMD_RAMWR: state <= ST_PIXEL_HI;
                CMD_RAMWRC: state <= ST_PIXEL_HI;
                default:    state <= ST_IDLE;
            endcase
        end else begin
            // ---- DATA BYTE (DC=1) ----
            case (state)
                ST_CASET: begin
                    if (param_cnt == 3'd3)
                        state <= ST_IDLE;
                    param_cnt <= param_cnt + 3'd1;
                end
                ST_RASET: begin
                    if (param_cnt == 3'd3)
                        state <= ST_IDLE;
                    param_cnt <= param_cnt + 3'd1;
                end
                ST_PIXEL_HI: state <= ST_PIXEL_LO;
                ST_PIXEL_LO: state <= ST_PIXEL_HI;
                default: ;
            endcase
        end
    end
end

// Data registers - NO async reset (persist across CS toggles)
// Only clocked by spi_clk. Power-on values set via initial block.
always @(posedge spi_clk) begin
    if (!spi_cs_n && byte_done) begin
        if (!spi_dc) begin
            // Command: RAMWR resets cursor
            if (assembled_byte == CMD_RAMWR) begin
                cur_col <= col_start;
                cur_row <= row_start;
            end
        end else begin
            // Data processing
            case (state)
                ST_CASET: begin
                    case (param_cnt)
                        3'd0: param_hi <= assembled_byte;
                        3'd1: col_start <= {param_hi[0], assembled_byte};
                        3'd2: param_hi <= assembled_byte;
                        3'd3: col_end  <= {param_hi[0], assembled_byte};
                    endcase
                end

                ST_RASET: begin
                    case (param_cnt)
                        3'd0: param_hi <= assembled_byte;
                        3'd1: row_start <= {param_hi[0], assembled_byte};
                        3'd2: param_hi <= assembled_byte;
                        3'd3: row_end  <= {param_hi[0], assembled_byte};
                    endcase
                end

                ST_PIXEL_HI: begin
                    param_hi <= assembled_byte;
                end

                ST_PIXEL_LO: begin
                    // Complete pixel - latch data and toggle handshake
                    spi_pixel_data   <= {param_hi, assembled_byte};
                    spi_pixel_x      <= cur_col;
                    spi_pixel_y      <= cur_row - Y_OFFSET; // shift capture window down
                    spi_pixel_toggle <= ~spi_pixel_toggle;

                    // Advance pixel position within window
                    if (cur_col >= col_end) begin
                        cur_col <= col_start;
                        if (cur_row >= row_end)
                            cur_row <= row_start;
                        else
                            cur_row <= cur_row + 9'd1;
                    end else begin
                        cur_col <= cur_col + 9'd1;
                    end
                end
            endcase
        end
    end
end

// =================================================================
// SPI Domain: Power-on initialization for persistent registers
// =================================================================
// Address window, pixel toggle, and pixel latch must NOT be reset
// by spi_cs_n (they persist across transactions). Use initial block
// for power-on defaults. Gowin FPGAs support initial blocks for
// register initialization during bitstream configuration.

initial begin
    col_start        = 9'd0;
    col_end          = H_RES - 1;
    row_start        = 9'd0;
    row_end          = V_RES - 1;
    cur_col          = 9'd0;
    cur_row          = 9'd0;
    spi_pixel_toggle = 1'b0;
    spi_pixel_data   = 16'd0;
    spi_pixel_x      = 9'd0;
    spi_pixel_y      = 9'd0;
    param_hi         = 8'd0;
end

// =================================================================
// System Clock Domain: CDC for pixel writes
// =================================================================
// Toggle handshake: detect when spi_pixel_toggle changes to know
// a new pixel is ready. Since pixels arrive at half the SPI byte
// rate, the system clock has plenty of time to detect each toggle.

// 3-stage synchronizer for toggle (extra stage for metastability margin)
reg [2:0] toggle_sync;
reg       toggle_prev;

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        toggle_sync <= 3'b0;
        toggle_prev <= 1'b0;
    end else begin
        toggle_sync <= {toggle_sync[1:0], spi_pixel_toggle};
        toggle_prev <= toggle_sync[2];
    end
end

wire toggle_changed = toggle_sync[2] ^ toggle_prev;

// Capture pixel data on toggle change
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        pixel_wr   <= 1'b0;
        pixel_data <= 16'd0;
        pixel_x    <= 9'd0;
        pixel_y    <= 9'd0;
    end else begin
        pixel_wr <= 1'b0;
        if (toggle_changed) begin
            pixel_data <= spi_pixel_data;
            pixel_x    <= spi_pixel_x;
            pixel_y    <= spi_pixel_y;
            // Only write if coordinates are within framebuffer bounds
            if (spi_pixel_x < H_RES && spi_pixel_y < V_RES)
                pixel_wr <= 1'b1;
        end
    end
end

endmodule
