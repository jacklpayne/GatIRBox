#!/usr/bin/env python3
"""Make an IR file for one stage, for the MCU to stream to the FPGA.

    python ir_prep.py "UEMT250 0.8s.aif" --stage 2 -o plate.bin
    python ir_prep.py comb:500:0.9 --stage 0 --max-gain 12 -o comb.bin

The source is a WAV or AIFF file (left channel, any rate), or comb:HZ:FEEDBACK
for a feedback comb's impulse response. Files are resampled to 48 kHz and
trimmed of leading silence. The IR is cut to the stage's length with a short
fade, then scaled to play at --level dB against the dry signal (80 Hz - 6 kHz),
with its response peak capped at --max-gain dB. ir_mix crossfades dry to wet,
so the default 0 dB keeps the loudness steady as the mix changes.

Stage sizes (NLANESn x 2^TAPS_AWn taps) and the number formats (WORD_W,
COEF_W, COEF_FRAC) are read from rtl/ir_pkg.sv, so the file always matches
the FPGA build. --lanes / --taps / --bits / --frac / --word override them.

Output: the IRn frame payload, ready to send byte for byte after the IRn header:
big-endian WORD_W-bit words in time order (tap 0 first), each holding a
COEF_W-bit two's complement coefficient with COEF_FRAC fraction bits (Q1.15 by
default) in its top bits. Trailing zero taps are left off, since the FPGA fills
the rest of the stage with zeros. Needs numpy.
"""
import argparse
import math
import re
import struct
from pathlib import Path

import numpy as np

FS = 48000
PKG = Path(__file__).resolve().parent / "rtl" / "ir_pkg.sv"


def pkg_params():
    """The integer localparams of ir_pkg.sv, e.g. {"WORD_W": 16, ...}."""
    text = PKG.read_text()
    return {k: int(v) for k, v in re.findall(r"localparam\s+int\s+(\w+)\s*=\s*(\d+)\s*;", text)}


def chunks(d, endian):
    pos = 12
    while pos + 8 <= len(d):
        size = struct.unpack_from(endian + "I", d, pos + 4)[0]
        yield d[pos:pos + 4], d[pos + 8:pos + 8 + size]
        pos += 8 + size + (size & 1)


def read_audio(path):
    """Left channel of a WAV or AIFF file, and its sample rate."""
    d = Path(path).read_bytes()
    if d[:4] == b"RIFF":
        c = dict(chunks(d, "<"))
        tag, ch, rate, _, block, _ = struct.unpack_from("<HHIIHH", c[b"fmt "])
        if tag == 0xFFFE:                                   # WAVE_FORMAT_EXTENSIBLE
            tag = struct.unpack_from("<H", c[b"fmt "], 24)[0]
        if tag not in (1, 3):
            raise ValueError(f"{path}: unsupported WAV format {tag}")
        data, big, flt = c[b"data"], False, tag == 3
    elif d[:4] == b"FORM":
        c = dict(chunks(d, ">"))
        comm = c[b"COMM"]
        ch, _, bits = struct.unpack_from(">hIh", comm)
        e = comm[8:18]                                      # 80-bit float sample rate
        rate = int.from_bytes(e[2:10], "big") * 2.0 ** ((((e[0] & 0x7F) << 8) | e[1]) - 16446)
        comp = comm[18:22].lower() if d[8:12] == b"AIFC" else b"none"
        if comp not in (b"none", b"twos", b"sowt", b"fl32", b"fl64"):
            raise ValueError(f"{path}: unsupported AIFC compression {comp}")
        flt = comp in (b"fl32", b"fl64")
        block = ch * {b"fl32": 4, b"fl64": 8}.get(comp, (bits + 7) // 8)
        ssnd = c[b"SSND"]
        data, big = ssnd[8 + struct.unpack_from(">I", ssnd)[0]:], comp != b"sowt"
    else:
        raise ValueError(f"{path}: not a WAV or AIFF file")

    w = block // ch
    n = len(data) // block
    raw = np.ascontiguousarray(np.frombuffer(data[:n * block], np.uint8).reshape(n, ch, w)[:, 0, :])
    if flt:
        return raw.view((">" if big else "<") + f"f{w}")[:, 0].astype(float), int(round(rate))
    if w == 1:                                              # WAV 8-bit is unsigned, AIFF signed
        x = raw[:, 0].astype(np.int8) if big else raw[:, 0].astype(float) - 128
        return x / 128.0, int(round(rate))
    v = np.zeros(n, np.int64)
    for k in (range(w) if big else reversed(range(w))):
        v = (v << 8) | raw[:, k]
    v = np.where(v >= 1 << (8 * w - 1), v - (1 << (8 * w)), v)
    return v / 2.0 ** (8 * w - 1), int(round(rate))


def resample(x, fs_in):
    """Band-limited FFT resample, fine for a zero-padded IR."""
    if fs_in == FS:
        return x
    n_in = len(x) + 4096
    n_out = int(round(n_in * FS / fs_in))
    X = np.fft.rfft(x, n_in)
    Y = np.zeros(n_out // 2 + 1, complex)
    k = min(len(X), len(Y))
    Y[:k] = X[:k]
    if fs_in > FS:                                          # taper below the new Nyquist
        t = max(1, k // 20)
        Y[k - t:k] *= 0.5 * (1 + np.cos(np.pi * np.arange(t) / t))
    return (np.fft.irfft(Y, n_out) * n_out / n_in)[:int(round(len(x) * FS / fs_in))]


def comb(hz, fb):
    """Echoes every FS / hz samples, each fb times the last, down to -60 dB."""
    d = int(round(FS / hz))
    n = int(math.ceil(-60 / (20 * math.log10(fb))))
    h = np.zeros(d * n + 1)
    for k in range(1, n + 1):
        h[d * k] = fb ** k
    return h


def fit(h, ntaps, trim):
    """Optionally trim leading silence, then cut to ntaps with a fade."""
    if trim:
        h = h[max(0, int(np.argmax(np.abs(h) > np.abs(h).max() * 10 ** (-50 / 20))) - 4):]
    lost = np.sum(h[ntaps:] ** 2) / np.sum(h ** 2)
    out = np.zeros(ntaps)
    out[:min(ntaps, len(h))] = h[:ntaps]
    fade = min(2048, ntaps // 8)
    if len(h) > ntaps - fade:
        out[ntaps - fade:] *= 0.5 * (1 + np.cos(np.pi * np.arange(fade) / fade))
    return out, lost


def response(h):
    """Band level (equal weight per octave) and peak of |H|."""
    H = np.abs(np.fft.rfft(h, 1 << 17))
    f = np.fft.rfftfreq(1 << 17, 1 / FS)
    m = (f >= 80) & (f <= 6000)
    w = 1 / f[m]
    return math.sqrt(np.sum(w * H[m] ** 2) / np.sum(w)), H.max()


def main():
    p = pkg_params()
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("source", help="WAV / AIFF file, or comb:HZ:FEEDBACK")
    ap.add_argument("-o", "--out", type=Path, required=True, help="output .bin")
    ap.add_argument("--stage", type=int, choices=(0, 1, 2), help="size the IR for this stage")
    ap.add_argument("--lanes", type=int, help="lanes, instead of --stage")
    ap.add_argument("--taps", type=int, help="taps per lane, a power of 2, instead of --stage")
    ap.add_argument("--level", type=float, default=0.0, help="dB vs dry (default 0)")
    ap.add_argument("--max-gain", type=float, default=6.0, help="peak cap, dB vs dry (default 6)")
    ap.add_argument("--bits", type=int, default=p["COEF_W"], help=f"COEF_W (default {p['COEF_W']})")
    ap.add_argument("--frac", type=int, default=p["COEF_FRAC"], help=f"COEF_FRAC (default {p['COEF_FRAC']})")
    ap.add_argument("--word", type=int, default=p["WORD_W"], help=f"WORD_W (default {p['WORD_W']})")
    a = ap.parse_args()

    if a.stage is not None:
        a.lanes = a.lanes or p[f"NLANES{a.stage}"]
        a.taps = a.taps or 1 << p[f"TAPS_AW{a.stage}"]
    if not a.lanes or not a.taps:
        ap.error("give --stage, or both --lanes and --taps")
    if not 0 <= a.frac < a.bits <= a.word or a.word % 8:
        ap.error("need 0 <= --frac < --bits <= --word, with --word a multiple of 8")

    ntaps = a.lanes * a.taps
    if a.source.startswith("comb:"):
        _, hz, fb = a.source.split(":")
        h, lost = fit(comb(float(hz), float(fb)), ntaps, trim=False)
    else:
        x, rate = read_audio(a.source)
        h, lost = fit(resample(x, rate), ntaps, trim=True)

    rms, peak = response(h)
    full = 2.0 ** (a.bits - 1 - a.frac)                     # largest coefficient, 1.0 at Q1.15
    g = min(10 ** (a.level / 20) / rms, 10 ** (a.max_gain / 20) / peak, 0.99 * full / np.abs(h).max())
    lim = 1 << (a.bits - 1)
    q = np.clip(np.round(h * g * (1 << a.frac)), -lim, lim - 1).astype(np.int64)

    nz = np.flatnonzero(q)
    q = q[:nz[-1] + 1] if len(nz) else q[:0]                # the FPGA zero-fills the rest
    words = (q & ((1 << a.bits) - 1)) << (a.word - a.bits)
    data = b"".join(int(w).to_bytes(a.word // 8, "big") for w in words)
    a.out.parent.mkdir(parents=True, exist_ok=True)
    a.out.write_bytes(data)

    rms, peak = response(h * g)
    cut = f"{10 * math.log10(lost):.0f} dB" if lost > 0 else "none"
    print(f"{a.out}: {len(q)} of {ntaps} taps ({ntaps / FS:.3f} s), {len(data)} bytes, "
          f"Q{a.bits - a.frac}.{a.frac}, level {20 * math.log10(rms):+.1f} dB, "
          f"peak {20 * math.log10(peak):+.1f} dB, energy cut off {cut}")


if __name__ == "__main__":
    main()
