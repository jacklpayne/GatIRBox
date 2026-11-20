#!/usr/bin/env python3
"""Random coefficients for tb_cascade. Run from sim/work.

Stage 1 (3 lanes x 32 taps) stays out of saturation; stage 2 (2 lanes x 16
taps) uses the full 18-bit range so its output saturates.
"""
import random

rng = random.Random(1)
for name, lanes, taps, lim in (("tb_s1.mem", 3, 32, 1 << 11), ("tb_s2.mem", 2, 16, (1 << 17) - 1)):
    c = [rng.randint(-lim, lim) for _ in range(lanes * taps)]
    with open(name, "w", newline="\n") as f:
        for i in range(taps):
            word = 0
            for j in range(lanes):
                word |= (c[j * taps + i] & 0x3FFFF) << (18 * j)
            f.write(f"{word:0{(lanes * 18 + 3) // 4}x}\n")
