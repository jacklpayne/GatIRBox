# zybo_codec

Real-time cascaded-IR convolution of a guitar on the Zybo Z7-10 (PL only).
Line in goes through three FIR stages in series (107 ms, 107 ms, 1.07 s), each
with a dry/wet mix, to the headphone out. Stage sizes and number formats are
set in `rtl/ir_pkg.sv`.

SW0 audio on. SW1-SW3: stage 0-2 wet (up) or dry (down).

Coefficients now start at zero and are meant to be loaded over SPI by the MCU,
which isn't wired up yet, so for now a stage switched to wet is silent.

```
vivado -mode batch -source build.tcl
```

Program `build/zybo_codec.bit`.
