// ir_pkg.sv
// Shared IR engine parameters, used as the defaults of every module's
// parameters. ir_prep.py (--bits / --frac) and the MCU's fpga_link.h must
// match, since the FPGA has no readback.
//
// WORD_W     data word: SPI payload words (sent as WORD_W / 8 bytes, MSB
//            first), history samples (top WORD_W bits of the 24-bit sample)
//            and mix values (unsigned Q0.WORD_W)
// COEF_W     coefficient width in BRAM and on the DSP B port
// COEF_FRAC  coefficient fraction bits, Q1.15 at 16 / 15
// NLANESn    stage n lanes (DSPs); TAPS_AWn: log2 taps per lane
// FRAME_CLKS FCLK cycles per 48 kHz frame (127.23 MHz), the per-stage budget
// HDR_SYNC   top 5 bits of an SPI frame's header byte; the low 3 are the target
// ECHO_TAPn  power-up IR: every stage starts as a unit impulse; ECHO_TAPn >= 0
//            adds a tap of ECHO_GAIN there, a test delay (-1: none)

package ir_pkg;

    localparam int WORD_W     = 16;
    localparam int COEF_W     = 16;
    localparam int COEF_FRAC  = 15;

    localparam int NLANES0    = 5;              // 5 x 1024 = 5120 taps, 107 ms
    localparam int TAPS_AW0   = 10;
    localparam int NLANES1    = 5;              // 5 x 1024 = 5120 taps, 107 ms
    localparam int TAPS_AW1   = 10;
    localparam int NLANES2    = 25;             // 25 x 2048 = 51,200 taps, 1.07 s
    localparam int TAPS_AW2   = 11;

    localparam int FRAME_CLKS = 2646;

    localparam bit [4:0] HDR_SYNC = 5'b10101;

    localparam int ECHO_TAP0  = -1;
    localparam int ECHO_TAP1  = -1;
    localparam int ECHO_TAP2  = 24000;          // 0.5 s
    localparam int ECHO_GAIN  = 'h4000;         // 0.5 (-6 dB) at Q1.15

    // Width of a lane index (clane) for a stage of nlanes lanes
    function automatic int lane_w(input int nlanes);
        return (nlanes > 1) ? $clog2(nlanes) : 1;
    endfunction

    function automatic int max3(input int a, input int b, input int c);
        return (a > b ? a : b) > c ? (a > b ? a : b) : c;
    endfunction

endpackage
