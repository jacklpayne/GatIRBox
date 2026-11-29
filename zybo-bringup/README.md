# zybo-bringup

Pico 2 drives four GPIO lines into the Zybo Z7-10; the FPGA shows them on the LEDs.
SW0 inverts them.

## Wiring

| Pico 2        | Zybo Pmod JE | LED |
|---------------|--------------|-----|
| pin 22 (GP17) | JE1          | LD0 |
| pin 25 (GP19) | JE2          | LD1 |
| pin 21 (GP16) | JE3          | LD2 |
| pin 24 (GP18) | JE4          | LD3 |
| pin 23 (GND)  | JE5 (GND)    |     |

Don't connect 3V3 between boards

## Pico

1. Open `pico/` in VS Code with the Raspberry Pi Pico extension.
2. Compile, then hold BOOTSEL, plug in, and copy `build/zybo_hello.uf2` to the drive.
3. Open the serial monitor. Type `0`–`f` to set the outputs, or `n` to toggle auto-increment.

## Zybo

1. Set jumper JP5 to JTAG.
2. In the Vivado Tcl console:
   Navigate to current folder: `cd ./zybo-bringup/zybo` then run: `source create_project.tcl`
3. Generate Bitstream → Hardware Manager → Auto Connect → Program Device.
4. Program doesn't stay with Power Cycle

## SPI test

Same wires, used as an SPI link to `zybo_codec/spi_test`: GP17 = CS (JE1),
GP19 = MOSI (JE2), GP18 = SCK (JE4). GP16 / JE3 is unused.

1. Build `zybo_codec/spi_test` (`vivado -mode batch -source build.tcl` from that
   folder) and program `build/spi_test.bit`.
2. Compile and copy `build/spi_test.uf2` to the Pico.
3. In the serial monitor: `a` sends `0x00AF` (LD0 flashes), `x` sends `0x1234`
   (LD1 flashes), `r` repeats `0x00AF` every 500 ms, `f` switches SCK between
   1 and 10 MHz. LD2 shows CS low, LD3 is a heartbeat.

LD1 on `a` means bits arrive but are wrong (bit order, SPI mode, or a slipped bit).
