# zybo_codec

Real-time cascaded-IR convolution of a guitar on the Zybo Z7-10 (PL only).
Line in goes through three FIR stages in series (107 ms, 107 ms, 1.07 s), each
with a dry/wet mix, to the headphone out. Stage sizes and number formats are
set in `rtl/ir_pkg.sv`.

SW0 audio on. SW1-SW3: stage 0-2 on (up, follows the MCU's mix) or bypassed
(down, dry).

The MCU loads the IRs and sets the mixes over SPI (mode 0, 16-bit words) on
Pmod JE: JE1 CS, JE2 MOSI, JE4 SCK, JE5 GND. Every stage is dry until then.

```
vivado -mode batch -source build.tcl
```

Program `build/zybo_codec.bit`.
