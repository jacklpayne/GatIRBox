// ir_params.vh
// Shared IR engine parameters, used as the defaults of every module's
// parameters. ir_prep.py (--bits / --frac) and the MCU's fpga_link.h must
// match, since the FPGA has no readback.
//
// WORD_W     data word: SPI words, history samples (top WORD_W bits of the
//            24-bit sample) and mix values (unsigned Q0.WORD_W)
// COEF_W     coefficient width in BRAM and on the DSP B port
// COEF_FRAC  coefficient fraction bits, Q1.15 at 16 / 15
// NLANESn    stage n lanes (DSPs); TAPS_AWn: log2 taps per lane
// FRAME_CLKS FCLK cycles per 48 kHz frame (127.23 MHz), the per-stage budget

`ifndef IR_PARAMS_VH
`define IR_PARAMS_VH

`define IR_WORD_W     16
`define IR_COEF_W     16
`define IR_COEF_FRAC  15

`define IR_NLANES0    5                         // 5 x 1024 = 5120 taps, 107 ms
`define IR_TAPS_AW0   10
`define IR_NLANES1    5                         // 5 x 1024 = 5120 taps, 107 ms
`define IR_TAPS_AW1   10
`define IR_NLANES2    25                        // 25 x 2048 = 51,200 taps, 1.07 s
`define IR_TAPS_AW2   11

`define IR_FRAME_CLKS 2646

`endif
