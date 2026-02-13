# TFT SPI to HDMI Bridge — Tang Nano 20K

Captures SPI display signals from an **ESP32-P4** (or any MCU) driving an **ILI9341/ST7789** TFT display (320×240 RGB565) and outputs the image over **HDMI** at 640×480 @ 60 Hz with 2× integer scaling.

## Architecture

```
ESP32-P4                  Tang Nano 20K (GW2AR-18C)                    HDMI Monitor
┌──────────┐   SPI Bus    ┌────────────────────────────────────────┐     ┌──────────┐
│          │──CLK───────▶│ spi_receiver ──▶ framebuffer            │     │          │
│          │──MOSI──────▶│  (27 MHz)        320×240 RGB332         │     │          │
│ SPI TFT  │──CS#───────▶│                    │                    │     │ 640×480  │
│ Driver   │──DC────────▶│              vga_timing ──▶ fb_scaler   │────▶│  @ 60 Hz │
│          │              │              (25.2 MHz)      │          │TMDS │          │
│          │              │                       hdmi_out ◀────────│     │          │
│          │              │                     (126 MHz serial)    │     │          │
└──────────┘              └────────────────────────────────────────┘     └──────────┘
```

### Signal Flow

1. **SPI Receiver** — Synchronizes external SPI signals (CLK, MOSI, CS#, DC) into the 27 MHz FPGA clock domain. Decodes ILI9341/ST7789 commands (`0x2A` CASET, `0x2B` RASET, `0x2C` RAMWR) and extracts RGB565 pixel data with x/y coordinates.

2. **Framebuffer** — 320×240 dual-port RAM inferred as Gowin BSRAM (614 Kbit of 828 Kbit available). Write side converts RGB565 → RGB332 (8-bit). Read side expands RGB332 → RGB888 via bit replication.

3. **VGA Timing Generator** — Generates 640×480 @ 60 Hz timing (H/V sync, data enable, pixel coordinates) from the 25.2 MHz pixel clock.

4. **Framebuffer Scaler** — Maps 640×480 coordinates back to 320×240 using integer division by 2 (bit shift). Adds pipeline delay to match framebuffer read latency.

5. **HDMI Output** — Custom TMDS 8b/10b encoder with DC balancing, Gowin OSER10 10:1 serializers, and ELVDS_OBUF differential output buffers.

6. **PLL** — Gowin rPLL converts 27 MHz crystal → 126 MHz serial clock, then CLKDIV /5 → 25.2 MHz pixel clock.

### Clock Domains

| Clock | Frequency | Source | Used By |
|-------|-----------|--------|---------|
| `clk_27m` | 27 MHz | Crystal (pin 4) | SPI receiver, framebuffer write |
| `pix_clk` | 25.2 MHz | PLL → CLKDIV | VGA timing, framebuffer read, TMDS encode |
| `serial_clk` | 126 MHz | PLL | OSER10 serializers |

## Hardware Setup

### Board
- **Tang Nano 20K** — Sipeed FPGA board with Gowin GW2AR-LV18QN88C8/I7
- 20,736 LUT4, 15,552 FFs, 828 Kbit BSRAM, 2× PLL
- On-board HDMI connector, 27 MHz crystal, USB-C for programming

### Wiring (ESP32-P4 → Tang Nano 20K)

Connect the following SPI signals from your ESP32-P4 to the Tang Nano 20K GPIO header:

| Signal | ESP32-P4 GPIO | Tang Nano 20K Pin | Header Position |
|--------|---------------|-------------------|-----------------|
| SPI CLK | Your SPI CLK pin | Pin 73 | Right header, pin 25 |
| SPI MOSI | Your SPI MOSI pin | Pin 74 | Right header, pin 26 |
| SPI CS# | Your SPI CS pin | Pin 75 | Right header, pin 27 |
| SPI DC | Your DC/RS pin | Pin 76 | Right header, pin 28 |
| **GND** | **GND** | **GND** | **Any GND pin** |

> ⚠️ **Important:** Both ESP32-P4 and Tang Nano 20K operate at 3.3V logic — direct connection is safe. **Always connect GND between the two boards!**

> 📌 **Do NOT connect VCC/3.3V between boards** — each should be powered independently via USB.

### HDMI Output

Connect an HDMI cable from the Tang Nano 20K's on-board HDMI connector to your monitor. The output is 640×480 @ 60 Hz (DVI-compatible, no audio).

### Status LEDs

| LED | Meaning (active = lit) |
|-----|------------------------|
| LED0 | PLL locked |
| LED1 | Reset active |
| LED2 | SPI CS active (transfer in progress) |
| LED3 | Heartbeat (~1 Hz blink) |
| LED4 | Pixel write activity |
| LED5 | Unused (off) |

## Building

### Requirements

- [Gowin EDA](https://www.gowinsemi.com/en/support/download_eda/) (Education or Standard Edition)
- Tang Nano 20K board

### Steps

1. **Create a new Gowin FPGA project:**
   - Part: `GW2AR-LV18QN88C8/I7`
   - Device: `GW2AR-18C`
   - Package: `QFN88`

2. **Add source files** — All `.v` files from `src/`:
   - `top.v` (set as top module)
   - `spi_receiver.v`
   - `framebuffer.v`
   - `vga_timing.v`
   - `fb_scaler.v`
   - `tmds_encoder.v`
   - `hdmi_out.v`
   - `hdmi_pll.v`

3. **Add constraint files:**
   - Physical constraints: `src/tft_to_hdmi.cst`
   - Timing constraints: `src/tft_to_hdmi.sdc`

4. **Synthesize, Place & Route, then Generate Bitstream**

5. **Program the board** via Gowin Programmer (USB-JTAG on Tang Nano 20K)

## ESP32-P4 SPI Configuration

Your ESP32-P4 should be configured to drive a standard SPI TFT display (ILI9341 or ST7789). The FPGA passively sniffs the SPI bus.

**Supported SPI Modes:**
- SPI Mode 0 (CPOL=0, CPHA=0) — default for ILI9341/ST7789
- MSB first
- Max tested SPI clock: ~20 MHz (limited by 27 MHz FPGA sampling rate — Nyquist)

**Supported Commands:**
| Command | Name | Description |
|---------|------|-------------|
| `0x2A` | CASET | Column address set (start/end X) |
| `0x2B` | RASET | Row address set (start/end Y) |
| `0x2C` | RAMWR | Start pixel data write |
| `0x3C` | RAMWRC | Continue pixel data write |

> 💡 **Tip:** For best results, keep SPI clock ≤ 10 MHz. The FPGA samples SPI signals at 27 MHz, so the theoretical maximum SPI clock is ~13.5 MHz (Nyquist limit). Lower clock speeds are more reliable.

## Project Structure

```
tft-emu-fpga/
├── README.md                   ← This file
└── src/
    ├── top.v                   ← Top-level module
    ├── spi_receiver.v          ← SPI signal capture & command decode
    ├── framebuffer.v           ← 320×240 RGB332 dual-port BSRAM
    ├── vga_timing.v            ← 640×480 @ 60Hz timing generator
    ├── fb_scaler.v             ← 2× integer scaler
    ├── tmds_encoder.v          ← TMDS 8b/10b DVI encoder
    ├── hdmi_out.v              ← TMDS serialization + diff output
    ├── hdmi_pll.v              ← PLL (27→126 MHz) + CLKDIV (/5)
    ├── tft_to_hdmi.cst         ← Physical pin constraints
    └── tft_to_hdmi.sdc         ← Timing constraints
```

## Limitations & Notes

- **Color depth:** RGB332 (8-bit) storage due to BSRAM size constraints. Some color banding is expected compared to the original RGB565 (16-bit) signal.
- **No audio:** DVI-compatible output only (no HDMI audio).
- **SPI speed:** Keep SPI clock well below 13.5 MHz for reliable capture.
- **Single buffer:** No double-buffering — partial updates may be visible during fast redraws.
- **Resolution:** Fixed 320×240 input, 640×480 HDMI output. Other TFT resolutions would require code changes.

## License

MIT
