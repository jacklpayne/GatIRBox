# zybo_codec

Real-time cascaded-IR convolution of a guitar on the Zybo Z7-10 (PL only).
Line in goes through three FIR stages in series, each with its own dry/wet
mix, to the headphone out. An MCU loads the three IRs and sets the mixes over
SPI.

| Stage | Length | Lanes x taps |
|---|---|---|
| 0 | 107 ms | 5 x 1024 |
| 1 | 107 ms | 5 x 1024 |
| 2 | 1.07 s | 25 x 2048 |

Stage sizes and number formats (16-bit words, Q1.15 coefficients) are set in
`rtl/ir_pkg.sv`. `ir_prep.py` reads them from there.

## Controls

| Switch | | LED | |
|---|---|---|---|
| SW0 | audio on | LD0 | codec configured |
| SW1 | stage 0 on | LD1 | codec I2C NACK |
| SW2 | stage 1 on | LD2 | input above -40 dBFS |
| SW3 | stage 2 on | LD3 | input above -1 dBFS |

A stage switched down is bypassed (dry). Switched up, it follows the MCU's
mix. Every stage starts with zero coefficients and a dry mix, so the board
passes audio through until the MCU loads it.

## SPI link

Write-only: the FPGA has no MISO, so the MCU's constants must match
`rtl/ir_pkg.sv`.

| Zybo | FPGA pin | Signal |
|---|---|---|
| JE1 | V12 | CS (pulled up) |
| JE2 | W16 | MOSI |
| JE4 | H15 | SCK |
| JE5 | | GND |

Mode 0, MSB first, 16-bit words (two bytes each). SCK up to about 15 MHz;
10 MHz is a good choice. Drive CS as a GPIO rather than the SPI peripheral's
CSn, so one frame can stay open across several SD card reads. SCK may pause
while CS is low. A partial word when CS rises is dropped.

`spi_test/` is a standalone design for checking the link: it lights LD0 when
it receives `0x00AF`. See `../zybo-bringup/README.md`.

### Frames

Each CS-low frame is one header word followed by payload words.

| Header bits | |
|---|---|
| [15:12] | `0xA` sync. Anything else: the frame is ignored |
| [11:3] | reserved, send 0 |
| [2:0] | target: 0-2 = IR0-IR2, 3-5 = MIX0-MIX2. 6-7: the frame is ignored |

**IRn** (`0xA000`-`0xA002`): the coefficients in time order, tap 0 first, as
written by `ir_prep.py`. Up to N words, the stage's tap count; words past N are
ignored. When CS rises, the FPGA writes zeros over the rest of the stage, one
tap per FCLK cycle (0.4 ms for stage 2). An IRn frame that arrives while stage n
is still filling is ignored; the other stages are unaffected. Stage n is forced
dry from the header until it is filled.

**MIXn** (`0xA003`-`0xA005`): one word, unsigned. `0x0000` is fully dry and
`0xFFFF` fully wet. The stage slews to the new value over up to 21 ms, so
changes don't click. Extra words are ignored.

### Loading an IR

1. Send MIXn = 0 and wait about 25 ms for the stage to fade to dry.
2. Lower CS, send the IRn header, then stream the `.bin` file, holding CS low
   between SD reads. Raise CS.
3. Send MIXn with the current pot value.

The FPGA also forces the stage dry during a load, but that fade starts at the
header and can't finish before the new coefficients start arriving, so step 1
is what keeps a load silent.

## IR files

`ir_prep.py` resamples a WAV or AIFF to 48 kHz, trims leading silence, cuts it
to the stage's length with a short fade, sets its level against the dry signal
and quantizes it to Q1.15. The output `.bin` is the IR frame's payload, ready
to copy to the SD card and stream as is. Needs Python 3 and numpy.

```
python ir_prep.py "UEMT250 0.8s.aif" --stage 2 -o plate.bin
python ir_prep.py comb:500:0.9 --stage 0 --max-gain 12 -o comb.bin
```

A file made for a longer stage is cut off (the extra words are ignored); one
for a shorter stage is zero-filled. `--level` (default 0 dB) and `--max-gain`
(default +6 dB) set the loudness; run with `-h` for the rest.

## Build

```
vivado -mode batch -source build.tcl
```

Program `build/zybo_codec.bit`. On the Z7-10 the design uses all 60 block RAMs
and 38 of 80 DSPs, and meets timing at 127 MHz with about 0.6 ns of slack.

## Simulation

Testbenches in `sim/`, for xsim (Vivado 2026.1). Compile `rtl/ir_pkg.sv` first.
`tb_cascade` needs the coefficient files from `sim/gen_tb_mem.py` in the run
directory. Run from a folder outside OneDrive, which can lock xsim's files.

| Testbench | Sources |
|---|---|
| `tb_spi_rx` | `spi_rx` |
| `tb_ir_mix` | `ir_mix` |
| `tb_ir_ctrl` | `spi_rx`, `ir_ctrl` |
| `tb_cascade` (`-d FULL` for full-size stages) | `ir_cascade`, `ir_bridge`, `ir_conv`, `ir_mix` |
| `tb_system` | `ir_engine`, `spi_rx`, `ir_ctrl`, `ir_cascade`, `ir_bridge`, `ir_conv`, `ir_mix` |

For example, with `Z` set to this folder:

```
python $Z/sim/gen_tb_mem.py
xvlog -sv $Z/rtl/ir_pkg.sv $Z/rtl/ir_cascade.sv $Z/rtl/ir_bridge.sv $Z/rtl/ir_conv.sv $Z/rtl/ir_mix.sv $Z/sim/tb_cascade.sv
xelab tb_cascade -s tb
xsim tb -R
```
