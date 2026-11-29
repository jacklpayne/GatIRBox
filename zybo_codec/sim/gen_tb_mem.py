#!/usr/bin/env python3
"""Random coefficients for tb_cascade. Run from sim/work.

Stage 1 (3 lanes x 32 taps) stays out of saturation; stage 2 (2 lanes x 16
taps) uses the full COEF_W range so its output saturates. COEF_W must match
rtl/ir_params.vh.
"""
import random

COEF_W = 16

rng = random.Random(1)
for name, lanes, taps, lim in (("tb_s1.mem", 3, 32, 1 << (COEF_W - 7)),
                               ("tb_s2.mem", 2, 16, (1 << (COEF_W - 1)) - 1)):
    c = [rng.randint(-lim, lim) for _ in range(lanes * taps)]
    with open(name, "w", newline="\n") as f:
        for i in range(taps):
            word = 0
            for j in range(lanes):
                word |= (c[j * taps + i] & ((1 << COEF_W) - 1)) << (COEF_W * j)
            f.write(f"{word:0{(lanes * COEF_W + 3) // 4}x}\n")
