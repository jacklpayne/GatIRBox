// ir_cascade.sv
// Two IR stages in series, each added to its own input:
//
//   s1  = x  + on1 * IR1(x)
//   out = s1 + on2 * IR2(s1)
//
// Stage 1 takes most of a frame, so stage 2 runs on the previous frame's s1.

module ir_cascade #(
    parameter int S1_NLANES  = 18,
    parameter int S1_TAPS_AW = 11,              // 0.77 s
    parameter     S1_COEF    = "stage1.mem",
    parameter int S2_NLANES  = 4,
    parameter int S2_TAPS_AW = 11,              // 171 ms
    parameter     S2_COEF    = "stage2.mem",
    parameter int RAMP       = 32,
    parameter int WORD_W     = ir_pkg::WORD_W,
    parameter int COEF_W     = ir_pkg::COEF_W,
    parameter int COEF_FRAC  = ir_pkg::COEF_FRAC
)(
    input  logic               mclk,
    input  logic               fclk,
    input  logic               rst,
    input  logic               frame,
    input  logic signed [23:0] x,
    input  logic               on1,
    input  logic               on2,
    output logic signed [23:0] s1,
    output logic signed [23:0] out,
    output logic               done1,
    output logic               done2
);

    logic signed [23:0] y1, xd1, y2, xd2;

    ir_bridge #(
        .NLANES(S1_NLANES), .TAPS_AW(S1_TAPS_AW), .COEF(S1_COEF),
        .WORD_W(WORD_W), .COEF_W(COEF_W), .COEF_FRAC(COEF_FRAC)
    ) u_ir1 (
        .mclk(mclk), .fclk(fclk), .rst(rst), .frame(frame), .x(x),
        .y(y1), .xd(xd1), .done(done1)
    );

    ir_mix #(.RAMP(RAMP)) u_mix1 (
        .clk(mclk), .rst(rst), .step(done1), .on(on1), .dry(xd1), .wet(y1), .out(s1)
    );

    ir_bridge #(
        .NLANES(S2_NLANES), .TAPS_AW(S2_TAPS_AW), .COEF(S2_COEF),
        .WORD_W(WORD_W), .COEF_W(COEF_W), .COEF_FRAC(COEF_FRAC)
    ) u_ir2 (
        .mclk(mclk), .fclk(fclk), .rst(rst), .frame(frame), .x(s1),
        .y(y2), .xd(xd2), .done(done2)
    );

    ir_mix #(.RAMP(RAMP)) u_mix2 (
        .clk(mclk), .rst(rst), .step(done2), .on(on2), .dry(xd2), .wet(y2), .out(out)
    );

endmodule
