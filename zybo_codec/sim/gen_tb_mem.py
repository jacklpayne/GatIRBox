#!/usr/bin/env python3
"""Random coefficients for tb_cascade. Run from sim/work.

One coefficient per line in time order (tap k of the IR on line k), the order
they are written through the coefficient port. COEF_W and the FULL stage sizes
must match rtl/ir_pkg.sv.

tb_s*.mem: small stages (3 x 32, 1 x 32, 4 x 8 taps). Stages 0 and 1 stay out
of saturation; stage 2 uses the full COEF_W range so its output saturates.
tb_f*.mem: full-size stages for +define+FULL, scaled to about unity gain.
"""
import math
import random

COEF_W = 16

STAGES = (
    ("tb_s0.mem", 3 * 32, 1 << (COEF_W - 7)),
    ("tb_s1.mem", 1 * 32, 1 << (COEF_W - 6)),
    ("tb_s2.mem", 4 * 8, (1 << (COEF_W - 1)) - 1),
    ("tb_f0.mem", 5 * 1024, None),
    ("tb_f1.mem", 5 * 1024, None),
    ("tb_f2.mem", 25 * 2048, None),
)

rng = random.Random(1)
for name, ntaps, lim in STAGES:
    if lim is None:
        lim = int(math.sqrt(3 / ntaps) * (1 << (COEF_W - 1)) / 2)
    with open(name, "w", newline="\n") as f:
        for _ in range(ntaps):
            f.write(f"{rng.randint(-lim, lim) & ((1 << COEF_W) - 1):0{(COEF_W + 3) // 4}x}\n")
