# GatIRBox

**Status: Pre-alpha — still developing and linking submodules.**

GatIRBox is an open-source, FPGA-based guitar amplifier modeler and impulse-response (IR) loader. Its goal is to let musicians load multiple IRs from an SD card and apply them to a live guitar signal using low-latency FPGA convolution.

## Completed Work

- **FPGA DSP:** Parameterized convolution RTL (`conv.sv`), a draft three-stage cascade (`conv_cascade.sv`), and a Basys3 test wrapper.
- **OLED and controls:** SSD1309 SPI driver and a demo that reads one potentiometer and displays its value as a percentage.
- **SD-card reading:** Experimental FatFs code for mounting a card, listing files, reading a `.wav` file, and sending data over UART.
- **MCU–FPGA bring-up:** Pico 2 GPIO output and Zybo Z7-10 FPGA input/LED logic, with a SystemVerilog testbench and board constraints.
- **Zybo Codec Implementation:** Configured Zybo Z7-10 Codec to output audio data as platform for debug / test
- **MCU-controlled IR engine (Zybo):** Three cascaded convolution stages (107 ms, 107 ms, 1.07 s) with per-stage dry/wet mix, loaded and mixed by the MCU over a write-only SPI link. Includes `ir_prep.py` for making IR files for the SD card, testbenches for each block and the whole path, and an SPI link test design. See [zybo_codec](zybo_codec/README.md).
- **Design documentation:** An FPGA architecture draft and subsystem task lists.

On the Zybo, the three-stage convolution path, IR loading over SPI and the audio chain are integrated; they pass simulation and build, but haven't been tested on the board with the MCU yet. The MCU side of the IR transfer isn't finished yet: SD-card reading on the Pico 2 is in progress.

## Project Architecture

The intended system separates **control and file management** (RP2350 MCU) from **audio processing** (FPGA):

```text
SD card (.wav) ──> RP2350 MCU ──> FPGA IR memory / controls
                       ^                    |
             Pots / buttons / encoder       v
                       |              FPGA convolution
                       └──> SPI OLED

Guitar in ──> CS4270 ADC ──> FPGA DSP ──> CS4270 DAC ──> Guitar out
```

- **MCU:** Reads IR files, manages user input and display, and will transfer IR data and mix settings to the FPGA.
- **FPGA:** Will perform real-time convolution with up to three cascaded IRs and per-stage wet/dry mixing.
- **Audio codec:** The planned CS4270 converts between analog guitar audio and digital samples.

The intended final hardware uses an RP2350, Lattice iCE40 HX8K FPGA, 128×64 OLED, three potentiometers, three buttons, and one rotary encoder. The design targets 24-bit/96 kHz audio. See the [FPGA architecture draft](docs/FPGA%20architecture%20draft.png).

## Repository Structure

```text
src/FPGA/       Convolution RTL, cascade draft, and test wrapper
src/MCU/OLED/   SSD1309 driver and potentiometer display demo
src/MCU/SD_READER/  SD-card/FatFs experiments
zybo-bringup/   Pico-to-Zybo GPIO communication experiment
zybo_codec/     Zybo IR engine: codec, three-stage convolution, SPI IR loading
 docs/          Architecture diagram
```

## Next Steps

Write the MCU side of the IR transfer (stream `.bin` files from the SD card, send pot values as mixes; see [zybo_codec](zybo_codec/README.md#spi-link)); integrate SD-card reading and OLED controls; test the full signal path on the Zybo; and settle the final FPGA (see below) before developing the final PCB.

## Known Bugs / Issues

### RTL / Convolution
* In the `src/FPGA/conv.sv` draft, both the output and the internal accumulator need saturation logic to prevent overflow; currently, even one multiplication of two maximally sized samples can result in a wraparound that will inject randomness (noise and THD) into the output. (`zybo_codec` uses 48-bit accumulators and saturates its output.)
* The planned iCE40 HX8K has 128 kbit of block RAM and no DSP blocks; even one 100 ms stage needs about 154 kbit, so the `zybo_codec` design won't fit it. The FPGA (for example an ECP5) or external RAM needs choosing before the PCB.
* On the Zybo Z7-10, the IR engine uses all 60 block RAMs and meets timing with only about 0.6 ns to spare at 127 MHz. Stage 2 is 1.07 s rather than the 1.4 s asked for, which would need 76 block RAMs (a Z7-20 has 140).
* Audio Switch on Zybo Z7-10 codec debug implementation will occasionally add strange harmonic distortion when in an in between state.

### MCU / OLED
* Potentiometer display value caps at 99% rather than 100%.
* Potentiometer display values can rapidly flicker between two values if potentiometer is set to an intermediary point.

## Team

Evan Gehler · Ethan Mitchell · Alex Ospina · Jack Payne
