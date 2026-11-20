# zybo_codec

Real-time cascaded-IR convolution of a guitar on the Zybo Z7-10 (PL only).
Line in goes through two FIR stages in series, a 0.77 s plate and a 171 ms
comb, to the headphone out.

SW0 audio on, SW1 plate, SW2 comb, SW3 test tone.

```
python ir_prep.py <plate IR .wav/.aif> -o ir/stage1.mem
vivado -mode batch -source build.tcl
```

Program `build/zybo_codec.bit`.
