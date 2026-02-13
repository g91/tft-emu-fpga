// =============================================================================
// Dual-Port Framebuffer — Direct SDPB Primitive Instantiation
// =============================================================================
// Stores a 320x280 image in RGB332 (8-bit) using 44 Gowin SDPB (Semi Dual
// Port BSRAM) hard primitives. This bypasses Gowin's BSRAM inference entirely,
// guaranteeing that all memory is placed in block RAM.
//
// Each SDPB at BIT_WIDTH=8 stores 2048 bytes (2K x 8).
// 320x280 = 89,600 bytes -> ceil(89,600/2048) = 44 blocks.
//
// Organization: 6 pages x up to 8 blocks per page
//   Pages 0-4: 8 blocks each (40 blocks, covering addresses 0-81,919)
//   Page 5:    4 blocks      ( 4 blocks, covering addresses 81,920-89,599)
//
// Address mapping for the 17-bit linear address (y*320+x):
//   addr[10:0]  -> SDPB internal address (2048 entries per block)
//   addr[13:11] -> BLKSEL (selects 1 of 8 blocks within a page)
//   addr[16:14] -> Page select (external CE gating)
//
// Port A (write): system clock domain (27 MHz)
// Port B (read):  pixel clock domain (40.5 MHz)
// =============================================================================

module framebuffer #(
    parameter H_RES = 320,
    parameter V_RES = 280
)(
    input  wire        wr_clk,
    input  wire        wr_en,
    input  wire [15:0] wr_data,   // RGB565
    input  wire [8:0]  wr_x,
    input  wire [8:0]  wr_y,

    input  wire        rd_clk,
    input  wire [8:0]  rd_x,
    input  wire [8:0]  rd_y,
    output reg  [7:0]  rd_r,
    output reg  [7:0]  rd_g,
    output reg  [7:0]  rd_b
);

    // Constants
    wire GND = 1'b0;
    wire VCC = 1'b1;

    // ---------------------------------------------------------------
    // RGB565 -> RGB332 conversion
    // ---------------------------------------------------------------
    wire [7:0] wr_data_332 = {
        wr_data[15:13],   // R: 3 bits
        wr_data[10:8],    // G: 3 bits
        wr_data[4:3]      // B: 2 bits
    };

    // ---------------------------------------------------------------
    // Write address computation
    // ---------------------------------------------------------------
    wire wr_valid = wr_en && (wr_x < H_RES) && (wr_y < V_RES);
    wire [16:0] wr_addr = wr_y * H_RES + wr_x;

    // Decompose into page / block / internal address
    wire [2:0]  wr_page  = wr_addr[16:14];  // which page (0-5)
    wire [2:0]  wr_blk   = wr_addr[13:11];  // which block within page (0-7)
    wire [10:0] wr_iaddr = wr_addr[10:0];   // address within block (0-2047)

    // ---------------------------------------------------------------
    // Read address computation
    // ---------------------------------------------------------------
    wire [16:0] rd_addr = rd_y * H_RES + rd_x;

    wire [2:0]  rd_page  = rd_addr[16:14];
    wire [2:0]  rd_blk   = rd_addr[13:11];
    wire [10:0] rd_iaddr = rd_addr[10:0];

    // ---------------------------------------------------------------
    // SDPB block read data outputs (48 slots, 44 used)
    // ---------------------------------------------------------------
    wire [31:0] block_do [0:47];

    // Tie off unused block slots (blocks 44-47 don't exist)
    assign block_do[44] = 32'd0;
    assign block_do[45] = 32'd0;
    assign block_do[46] = 32'd0;
    assign block_do[47] = 32'd0;

    // ---------------------------------------------------------------
    // Page write-enable signals (active when wr_valid and page matches)
    // ---------------------------------------------------------------
    wire cea_page [0:5];
    assign cea_page[0] = wr_valid && (wr_page == 3'd0);
    assign cea_page[1] = wr_valid && (wr_page == 3'd1);
    assign cea_page[2] = wr_valid && (wr_page == 3'd2);
    assign cea_page[3] = wr_valid && (wr_page == 3'd3);
    assign cea_page[4] = wr_valid && (wr_page == 3'd4);
    assign cea_page[5] = wr_valid && (wr_page == 3'd5);

    // ---------------------------------------------------------------
    // Page read-enable signals (active when page matches)
    // ---------------------------------------------------------------
    wire ceb_page [0:5];
    assign ceb_page[0] = (rd_page == 3'd0);
    assign ceb_page[1] = (rd_page == 3'd1);
    assign ceb_page[2] = (rd_page == 3'd2);
    assign ceb_page[3] = (rd_page == 3'd3);
    assign ceb_page[4] = (rd_page == 3'd4);
    assign ceb_page[5] = (rd_page == 3'd5);

    // ---------------------------------------------------------------
    // Generate 44 SDPB primitives: 6 pages x up to 8 blocks
    // ---------------------------------------------------------------
    // Page 0: blocks 0-7   (addr 0 - 16383)
    // Page 1: blocks 8-15  (addr 16384 - 32767)
    // Page 2: blocks 16-23 (addr 32768 - 49151)
    // Page 3: blocks 24-31 (addr 49152 - 65535)
    // Page 4: blocks 32-39 (addr 65536 - 81919)
    // Page 5: blocks 40-43 (addr 81920 - 89599)
    // ---------------------------------------------------------------

    // ----- Page 0, blocks 0-7 -----
    SDPB p0b0 (.DO(block_do[ 0]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[0]),.CEB(ceb_page[0]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p0b0.READ_MODE=1'b0; defparam p0b0.BIT_WIDTH_0=8; defparam p0b0.BIT_WIDTH_1=8; defparam p0b0.BLK_SEL_0=3'b000; defparam p0b0.BLK_SEL_1=3'b000; defparam p0b0.RESET_MODE="SYNC";

    SDPB p0b1 (.DO(block_do[ 1]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[0]),.CEB(ceb_page[0]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p0b1.READ_MODE=1'b0; defparam p0b1.BIT_WIDTH_0=8; defparam p0b1.BIT_WIDTH_1=8; defparam p0b1.BLK_SEL_0=3'b001; defparam p0b1.BLK_SEL_1=3'b001; defparam p0b1.RESET_MODE="SYNC";

    SDPB p0b2 (.DO(block_do[ 2]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[0]),.CEB(ceb_page[0]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p0b2.READ_MODE=1'b0; defparam p0b2.BIT_WIDTH_0=8; defparam p0b2.BIT_WIDTH_1=8; defparam p0b2.BLK_SEL_0=3'b010; defparam p0b2.BLK_SEL_1=3'b010; defparam p0b2.RESET_MODE="SYNC";

    SDPB p0b3 (.DO(block_do[ 3]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[0]),.CEB(ceb_page[0]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p0b3.READ_MODE=1'b0; defparam p0b3.BIT_WIDTH_0=8; defparam p0b3.BIT_WIDTH_1=8; defparam p0b3.BLK_SEL_0=3'b011; defparam p0b3.BLK_SEL_1=3'b011; defparam p0b3.RESET_MODE="SYNC";

    SDPB p0b4 (.DO(block_do[ 4]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[0]),.CEB(ceb_page[0]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p0b4.READ_MODE=1'b0; defparam p0b4.BIT_WIDTH_0=8; defparam p0b4.BIT_WIDTH_1=8; defparam p0b4.BLK_SEL_0=3'b100; defparam p0b4.BLK_SEL_1=3'b100; defparam p0b4.RESET_MODE="SYNC";

    SDPB p0b5 (.DO(block_do[ 5]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[0]),.CEB(ceb_page[0]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p0b5.READ_MODE=1'b0; defparam p0b5.BIT_WIDTH_0=8; defparam p0b5.BIT_WIDTH_1=8; defparam p0b5.BLK_SEL_0=3'b101; defparam p0b5.BLK_SEL_1=3'b101; defparam p0b5.RESET_MODE="SYNC";

    SDPB p0b6 (.DO(block_do[ 6]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[0]),.CEB(ceb_page[0]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p0b6.READ_MODE=1'b0; defparam p0b6.BIT_WIDTH_0=8; defparam p0b6.BIT_WIDTH_1=8; defparam p0b6.BLK_SEL_0=3'b110; defparam p0b6.BLK_SEL_1=3'b110; defparam p0b6.RESET_MODE="SYNC";

    SDPB p0b7 (.DO(block_do[ 7]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[0]),.CEB(ceb_page[0]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p0b7.READ_MODE=1'b0; defparam p0b7.BIT_WIDTH_0=8; defparam p0b7.BIT_WIDTH_1=8; defparam p0b7.BLK_SEL_0=3'b111; defparam p0b7.BLK_SEL_1=3'b111; defparam p0b7.RESET_MODE="SYNC";

    // ----- Page 1, blocks 8-15 -----
    SDPB p1b0 (.DO(block_do[ 8]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[1]),.CEB(ceb_page[1]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p1b0.READ_MODE=1'b0; defparam p1b0.BIT_WIDTH_0=8; defparam p1b0.BIT_WIDTH_1=8; defparam p1b0.BLK_SEL_0=3'b000; defparam p1b0.BLK_SEL_1=3'b000; defparam p1b0.RESET_MODE="SYNC";

    SDPB p1b1 (.DO(block_do[ 9]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[1]),.CEB(ceb_page[1]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p1b1.READ_MODE=1'b0; defparam p1b1.BIT_WIDTH_0=8; defparam p1b1.BIT_WIDTH_1=8; defparam p1b1.BLK_SEL_0=3'b001; defparam p1b1.BLK_SEL_1=3'b001; defparam p1b1.RESET_MODE="SYNC";

    SDPB p1b2 (.DO(block_do[10]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[1]),.CEB(ceb_page[1]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p1b2.READ_MODE=1'b0; defparam p1b2.BIT_WIDTH_0=8; defparam p1b2.BIT_WIDTH_1=8; defparam p1b2.BLK_SEL_0=3'b010; defparam p1b2.BLK_SEL_1=3'b010; defparam p1b2.RESET_MODE="SYNC";

    SDPB p1b3 (.DO(block_do[11]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[1]),.CEB(ceb_page[1]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p1b3.READ_MODE=1'b0; defparam p1b3.BIT_WIDTH_0=8; defparam p1b3.BIT_WIDTH_1=8; defparam p1b3.BLK_SEL_0=3'b011; defparam p1b3.BLK_SEL_1=3'b011; defparam p1b3.RESET_MODE="SYNC";

    SDPB p1b4 (.DO(block_do[12]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[1]),.CEB(ceb_page[1]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p1b4.READ_MODE=1'b0; defparam p1b4.BIT_WIDTH_0=8; defparam p1b4.BIT_WIDTH_1=8; defparam p1b4.BLK_SEL_0=3'b100; defparam p1b4.BLK_SEL_1=3'b100; defparam p1b4.RESET_MODE="SYNC";

    SDPB p1b5 (.DO(block_do[13]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[1]),.CEB(ceb_page[1]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p1b5.READ_MODE=1'b0; defparam p1b5.BIT_WIDTH_0=8; defparam p1b5.BIT_WIDTH_1=8; defparam p1b5.BLK_SEL_0=3'b101; defparam p1b5.BLK_SEL_1=3'b101; defparam p1b5.RESET_MODE="SYNC";

    SDPB p1b6 (.DO(block_do[14]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[1]),.CEB(ceb_page[1]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p1b6.READ_MODE=1'b0; defparam p1b6.BIT_WIDTH_0=8; defparam p1b6.BIT_WIDTH_1=8; defparam p1b6.BLK_SEL_0=3'b110; defparam p1b6.BLK_SEL_1=3'b110; defparam p1b6.RESET_MODE="SYNC";

    SDPB p1b7 (.DO(block_do[15]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[1]),.CEB(ceb_page[1]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p1b7.READ_MODE=1'b0; defparam p1b7.BIT_WIDTH_0=8; defparam p1b7.BIT_WIDTH_1=8; defparam p1b7.BLK_SEL_0=3'b111; defparam p1b7.BLK_SEL_1=3'b111; defparam p1b7.RESET_MODE="SYNC";

    // ----- Page 2, blocks 16-23 -----
    SDPB p2b0 (.DO(block_do[16]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[2]),.CEB(ceb_page[2]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p2b0.READ_MODE=1'b0; defparam p2b0.BIT_WIDTH_0=8; defparam p2b0.BIT_WIDTH_1=8; defparam p2b0.BLK_SEL_0=3'b000; defparam p2b0.BLK_SEL_1=3'b000; defparam p2b0.RESET_MODE="SYNC";

    SDPB p2b1 (.DO(block_do[17]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[2]),.CEB(ceb_page[2]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p2b1.READ_MODE=1'b0; defparam p2b1.BIT_WIDTH_0=8; defparam p2b1.BIT_WIDTH_1=8; defparam p2b1.BLK_SEL_0=3'b001; defparam p2b1.BLK_SEL_1=3'b001; defparam p2b1.RESET_MODE="SYNC";

    SDPB p2b2 (.DO(block_do[18]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[2]),.CEB(ceb_page[2]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p2b2.READ_MODE=1'b0; defparam p2b2.BIT_WIDTH_0=8; defparam p2b2.BIT_WIDTH_1=8; defparam p2b2.BLK_SEL_0=3'b010; defparam p2b2.BLK_SEL_1=3'b010; defparam p2b2.RESET_MODE="SYNC";

    SDPB p2b3 (.DO(block_do[19]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[2]),.CEB(ceb_page[2]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p2b3.READ_MODE=1'b0; defparam p2b3.BIT_WIDTH_0=8; defparam p2b3.BIT_WIDTH_1=8; defparam p2b3.BLK_SEL_0=3'b011; defparam p2b3.BLK_SEL_1=3'b011; defparam p2b3.RESET_MODE="SYNC";

    SDPB p2b4 (.DO(block_do[20]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[2]),.CEB(ceb_page[2]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p2b4.READ_MODE=1'b0; defparam p2b4.BIT_WIDTH_0=8; defparam p2b4.BIT_WIDTH_1=8; defparam p2b4.BLK_SEL_0=3'b100; defparam p2b4.BLK_SEL_1=3'b100; defparam p2b4.RESET_MODE="SYNC";

    SDPB p2b5 (.DO(block_do[21]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[2]),.CEB(ceb_page[2]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p2b5.READ_MODE=1'b0; defparam p2b5.BIT_WIDTH_0=8; defparam p2b5.BIT_WIDTH_1=8; defparam p2b5.BLK_SEL_0=3'b101; defparam p2b5.BLK_SEL_1=3'b101; defparam p2b5.RESET_MODE="SYNC";

    SDPB p2b6 (.DO(block_do[22]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[2]),.CEB(ceb_page[2]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p2b6.READ_MODE=1'b0; defparam p2b6.BIT_WIDTH_0=8; defparam p2b6.BIT_WIDTH_1=8; defparam p2b6.BLK_SEL_0=3'b110; defparam p2b6.BLK_SEL_1=3'b110; defparam p2b6.RESET_MODE="SYNC";

    SDPB p2b7 (.DO(block_do[23]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[2]),.CEB(ceb_page[2]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p2b7.READ_MODE=1'b0; defparam p2b7.BIT_WIDTH_0=8; defparam p2b7.BIT_WIDTH_1=8; defparam p2b7.BLK_SEL_0=3'b111; defparam p2b7.BLK_SEL_1=3'b111; defparam p2b7.RESET_MODE="SYNC";

    // ----- Page 3, blocks 24-31 -----
    SDPB p3b0 (.DO(block_do[24]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[3]),.CEB(ceb_page[3]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p3b0.READ_MODE=1'b0; defparam p3b0.BIT_WIDTH_0=8; defparam p3b0.BIT_WIDTH_1=8; defparam p3b0.BLK_SEL_0=3'b000; defparam p3b0.BLK_SEL_1=3'b000; defparam p3b0.RESET_MODE="SYNC";

    SDPB p3b1 (.DO(block_do[25]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[3]),.CEB(ceb_page[3]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p3b1.READ_MODE=1'b0; defparam p3b1.BIT_WIDTH_0=8; defparam p3b1.BIT_WIDTH_1=8; defparam p3b1.BLK_SEL_0=3'b001; defparam p3b1.BLK_SEL_1=3'b001; defparam p3b1.RESET_MODE="SYNC";

    SDPB p3b2 (.DO(block_do[26]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[3]),.CEB(ceb_page[3]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p3b2.READ_MODE=1'b0; defparam p3b2.BIT_WIDTH_0=8; defparam p3b2.BIT_WIDTH_1=8; defparam p3b2.BLK_SEL_0=3'b010; defparam p3b2.BLK_SEL_1=3'b010; defparam p3b2.RESET_MODE="SYNC";

    SDPB p3b3 (.DO(block_do[27]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[3]),.CEB(ceb_page[3]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p3b3.READ_MODE=1'b0; defparam p3b3.BIT_WIDTH_0=8; defparam p3b3.BIT_WIDTH_1=8; defparam p3b3.BLK_SEL_0=3'b011; defparam p3b3.BLK_SEL_1=3'b011; defparam p3b3.RESET_MODE="SYNC";

    SDPB p3b4 (.DO(block_do[28]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[3]),.CEB(ceb_page[3]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p3b4.READ_MODE=1'b0; defparam p3b4.BIT_WIDTH_0=8; defparam p3b4.BIT_WIDTH_1=8; defparam p3b4.BLK_SEL_0=3'b100; defparam p3b4.BLK_SEL_1=3'b100; defparam p3b4.RESET_MODE="SYNC";

    SDPB p3b5 (.DO(block_do[29]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[3]),.CEB(ceb_page[3]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p3b5.READ_MODE=1'b0; defparam p3b5.BIT_WIDTH_0=8; defparam p3b5.BIT_WIDTH_1=8; defparam p3b5.BLK_SEL_0=3'b101; defparam p3b5.BLK_SEL_1=3'b101; defparam p3b5.RESET_MODE="SYNC";

    SDPB p3b6 (.DO(block_do[30]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[3]),.CEB(ceb_page[3]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p3b6.READ_MODE=1'b0; defparam p3b6.BIT_WIDTH_0=8; defparam p3b6.BIT_WIDTH_1=8; defparam p3b6.BLK_SEL_0=3'b110; defparam p3b6.BLK_SEL_1=3'b110; defparam p3b6.RESET_MODE="SYNC";

    SDPB p3b7 (.DO(block_do[31]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[3]),.CEB(ceb_page[3]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p3b7.READ_MODE=1'b0; defparam p3b7.BIT_WIDTH_0=8; defparam p3b7.BIT_WIDTH_1=8; defparam p3b7.BLK_SEL_0=3'b111; defparam p3b7.BLK_SEL_1=3'b111; defparam p3b7.RESET_MODE="SYNC";

    // ----- Page 4, blocks 32-39 -----
    SDPB p4b0 (.DO(block_do[32]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[4]),.CEB(ceb_page[4]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p4b0.READ_MODE=1'b0; defparam p4b0.BIT_WIDTH_0=8; defparam p4b0.BIT_WIDTH_1=8; defparam p4b0.BLK_SEL_0=3'b000; defparam p4b0.BLK_SEL_1=3'b000; defparam p4b0.RESET_MODE="SYNC";

    SDPB p4b1 (.DO(block_do[33]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[4]),.CEB(ceb_page[4]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p4b1.READ_MODE=1'b0; defparam p4b1.BIT_WIDTH_0=8; defparam p4b1.BIT_WIDTH_1=8; defparam p4b1.BLK_SEL_0=3'b001; defparam p4b1.BLK_SEL_1=3'b001; defparam p4b1.RESET_MODE="SYNC";

    SDPB p4b2 (.DO(block_do[34]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[4]),.CEB(ceb_page[4]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p4b2.READ_MODE=1'b0; defparam p4b2.BIT_WIDTH_0=8; defparam p4b2.BIT_WIDTH_1=8; defparam p4b2.BLK_SEL_0=3'b010; defparam p4b2.BLK_SEL_1=3'b010; defparam p4b2.RESET_MODE="SYNC";

    SDPB p4b3 (.DO(block_do[35]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[4]),.CEB(ceb_page[4]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p4b3.READ_MODE=1'b0; defparam p4b3.BIT_WIDTH_0=8; defparam p4b3.BIT_WIDTH_1=8; defparam p4b3.BLK_SEL_0=3'b011; defparam p4b3.BLK_SEL_1=3'b011; defparam p4b3.RESET_MODE="SYNC";

    SDPB p4b4 (.DO(block_do[36]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[4]),.CEB(ceb_page[4]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p4b4.READ_MODE=1'b0; defparam p4b4.BIT_WIDTH_0=8; defparam p4b4.BIT_WIDTH_1=8; defparam p4b4.BLK_SEL_0=3'b100; defparam p4b4.BLK_SEL_1=3'b100; defparam p4b4.RESET_MODE="SYNC";

    SDPB p4b5 (.DO(block_do[37]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[4]),.CEB(ceb_page[4]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p4b5.READ_MODE=1'b0; defparam p4b5.BIT_WIDTH_0=8; defparam p4b5.BIT_WIDTH_1=8; defparam p4b5.BLK_SEL_0=3'b101; defparam p4b5.BLK_SEL_1=3'b101; defparam p4b5.RESET_MODE="SYNC";

    SDPB p4b6 (.DO(block_do[38]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[4]),.CEB(ceb_page[4]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p4b6.READ_MODE=1'b0; defparam p4b6.BIT_WIDTH_0=8; defparam p4b6.BIT_WIDTH_1=8; defparam p4b6.BLK_SEL_0=3'b110; defparam p4b6.BLK_SEL_1=3'b110; defparam p4b6.RESET_MODE="SYNC";

    SDPB p4b7 (.DO(block_do[39]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[4]),.CEB(ceb_page[4]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p4b7.READ_MODE=1'b0; defparam p4b7.BIT_WIDTH_0=8; defparam p4b7.BIT_WIDTH_1=8; defparam p4b7.BLK_SEL_0=3'b111; defparam p4b7.BLK_SEL_1=3'b111; defparam p4b7.RESET_MODE="SYNC";

    // ----- Page 5, blocks 40-43 (partial page: only 4 blocks) -----
    SDPB p5b0 (.DO(block_do[40]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[5]),.CEB(ceb_page[5]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p5b0.READ_MODE=1'b0; defparam p5b0.BIT_WIDTH_0=8; defparam p5b0.BIT_WIDTH_1=8; defparam p5b0.BLK_SEL_0=3'b000; defparam p5b0.BLK_SEL_1=3'b000; defparam p5b0.RESET_MODE="SYNC";

    SDPB p5b1 (.DO(block_do[41]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[5]),.CEB(ceb_page[5]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p5b1.READ_MODE=1'b0; defparam p5b1.BIT_WIDTH_0=8; defparam p5b1.BIT_WIDTH_1=8; defparam p5b1.BLK_SEL_0=3'b001; defparam p5b1.BLK_SEL_1=3'b001; defparam p5b1.RESET_MODE="SYNC";

    SDPB p5b2 (.DO(block_do[42]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[5]),.CEB(ceb_page[5]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p5b2.READ_MODE=1'b0; defparam p5b2.BIT_WIDTH_0=8; defparam p5b2.BIT_WIDTH_1=8; defparam p5b2.BLK_SEL_0=3'b010; defparam p5b2.BLK_SEL_1=3'b010; defparam p5b2.RESET_MODE="SYNC";

    SDPB p5b3 (.DO(block_do[43]),.DI({{24{GND}},wr_data_332}),.ADA({wr_iaddr,GND,GND,GND}),.ADB({rd_iaddr,GND,GND,GND}),.CLKA(wr_clk),.CLKB(rd_clk),.OCE(VCC),.CEA(cea_page[5]),.CEB(ceb_page[5]),.BLKSELA(wr_blk),.BLKSELB(rd_blk),.RESETA(GND),.RESETB(GND));
    defparam p5b3.READ_MODE=1'b0; defparam p5b3.BIT_WIDTH_0=8; defparam p5b3.BIT_WIDTH_1=8; defparam p5b3.BLK_SEL_0=3'b011; defparam p5b3.BLK_SEL_1=3'b011; defparam p5b3.RESET_MODE="SYNC";

    // ---------------------------------------------------------------
    // Read mux: select the correct block's output
    // ---------------------------------------------------------------
    // With READ_MODE=0 (bypass), DO is registered inside the BSRAM
    // and updates on posedge rd_clk. We register our mux selects
    // by one cycle to align with the DO data.
    // ---------------------------------------------------------------
    reg [5:0] rd_block_idx_r;
    reg       rd_in_bounds_r;

    always @(posedge rd_clk) begin
        rd_block_idx_r <= {rd_page, rd_blk};
        rd_in_bounds_r <= (rd_x < H_RES) && (rd_y < V_RES);
    end

    // Select the matching block's 8-bit data from the 32-bit DO bus
    wire [7:0] rd_data_332 = block_do[rd_block_idx_r][7:0];

    // ---------------------------------------------------------------
    // RGB332 -> RGB888 expansion + output register
    // ---------------------------------------------------------------
    always @(posedge rd_clk) begin
        if (rd_in_bounds_r) begin
            rd_r <= {rd_data_332[7:5], rd_data_332[7:5], rd_data_332[7:6]};
            rd_g <= {rd_data_332[4:2], rd_data_332[4:2], rd_data_332[4:3]};
            rd_b <= {rd_data_332[1:0], rd_data_332[1:0], rd_data_332[1:0], rd_data_332[1:0]};
        end else begin
            rd_r <= 8'd0;
            rd_g <= 8'd0;
            rd_b <= 8'd0;
        end
    end

endmodule
