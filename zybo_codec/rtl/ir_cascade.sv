// ir_cascade.sv
// Three IR stages in series, each a dry/wet blend of its own input:
//
//   s[0] = x    + g0 * (IR0(x)    - x)
//   s[1] = s[0] + g1 * (IR1(s[0]) - s[0])
//   s[2] = s[1] + g2 * (IR2(s[1]) - s[1])
//
// gn slews toward mix_target[n] (0 = dry, all ones = wet), or to 0 while
// force_dry[n]. Each stage runs on the previous frame's output of the stage
// before it, so each adds one sample of latency.
//
// Stage n is NLANESn lanes of 2^TAPS_AWn taps, with its own FCLK coefficient
// write port, so a write to one stage never waits for another. The clane /
// caddr ports are as wide as the widest stage; stage n uses the low
// lane_w(NLANESn) / TAPS_AWn bits.

module ir_cascade #(
    parameter int NLANES0   = ir_pkg::NLANES0,
    parameter int TAPS_AW0  = ir_pkg::TAPS_AW0,
    parameter int NLANES1   = ir_pkg::NLANES1,
    parameter int TAPS_AW1  = ir_pkg::TAPS_AW1,
    parameter int NLANES2   = ir_pkg::NLANES2,
    parameter int TAPS_AW2  = ir_pkg::TAPS_AW2,
    parameter int RAMP      = 64,
    parameter int WORD_W    = ir_pkg::WORD_W,
    parameter int COEF_W    = ir_pkg::COEF_W,
    parameter int COEF_FRAC = ir_pkg::COEF_FRAC,
    parameter int ECHO_TAP0 = ir_pkg::ECHO_TAP0,
    parameter int ECHO_TAP1 = ir_pkg::ECHO_TAP1,
    parameter int ECHO_TAP2 = ir_pkg::ECHO_TAP2,
    parameter int ECHO_GAIN = ir_pkg::ECHO_GAIN,

    localparam int LANE_W = ir_pkg::lane_w(ir_pkg::max3(NLANES0, NLANES1, NLANES2)),
    localparam int ADDR_W = ir_pkg::max3(TAPS_AW0, TAPS_AW1, TAPS_AW2)
)(
    input  logic                         mclk,
    input  logic                         fclk,
    input  logic                         rst,
    input  logic                         frame,
    input  logic signed [23:0]           x,
    input  logic [2:0][WORD_W-1:0]       mix_target,
    input  logic [2:0]                   force_dry,
    output logic signed [23:0]           s [3],     // stage outputs, MCLK
    output logic signed [23:0]           out,       // s[2]
    output logic [2:0]                   done,      // s[n] updated

    input  logic [2:0]                   cwe,       // FCLK coefficient writes
    input  logic [2:0][LANE_W-1:0]       clane,
    input  logic [2:0][ADDR_W-1:0]       caddr,
    input  logic [2:0][COEF_W-1:0]       cdata
);

    logic signed [23:0] in [3];

    assign in[0] = x;
    assign in[1] = s[0];
    assign in[2] = s[1];
    assign out   = s[2];

    for (genvar n = 0; n < 3; n++) begin : stage
        localparam int NL = (n == 0) ? NLANES0  : (n == 1) ? NLANES1  : NLANES2;
        localparam int AW = (n == 0) ? TAPS_AW0 : (n == 1) ? TAPS_AW1 : TAPS_AW2;
        localparam int ET = (n == 0) ? ECHO_TAP0 : (n == 1) ? ECHO_TAP1 : ECHO_TAP2;

        logic signed [23:0] y, xd;

        ir_bridge #(
            .NLANES(NL), .TAPS_AW(AW),
            .WORD_W(WORD_W), .COEF_W(COEF_W), .COEF_FRAC(COEF_FRAC),
            .ECHO_TAP(ET), .ECHO_GAIN(ECHO_GAIN)
        ) u_ir (
            .mclk(mclk), .fclk(fclk), .rst(rst), .frame(frame), .x(in[n]),
            .y(y), .xd(xd), .done(done[n]),
            .cwe(cwe[n]), .clane(clane[n][ir_pkg::lane_w(NL)-1:0]),
            .caddr(caddr[n][AW-1:0]), .cdata(cdata[n])
        );

        ir_mix #(.RAMP(RAMP), .WORD_W(WORD_W)) u_mix (
            .clk(mclk), .rst(rst), .step(done[n]), .target(mix_target[n]),
            .force_dry(force_dry[n]), .dry(xd), .wet(y), .out(s[n])
        );
    end

endmodule
