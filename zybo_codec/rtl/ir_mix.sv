// ir_mix.sv
// Dry/wet blend: out = dry + g * (wet - dry), g unsigned Q0.WORD_W, so
// target 0 is fully dry and all ones fully wet (g is scaled by 1 + 2^-WORD_W
// so all ones lands exactly on wet). out always lies between dry and wet.
//
// Each step, g slews toward target (0 while force_dry) by RAMP, landing
// exactly on it: full scale takes 1024 samples (21 ms) at RAMP = 64, which
// also removes zipper noise from pot moves. out is valid 2 clocks after step.

module ir_mix #(
    parameter int RAMP   = 64,
    parameter int WORD_W = ir_pkg::WORD_W
)(
    input  logic               clk,
    input  logic               rst,
    input  logic               step,            // once per sample
    input  logic [WORD_W-1:0]  target,
    input  logic               force_dry,
    input  logic signed [23:0] dry,
    input  logic signed [23:0] wet,
    output logic signed [23:0] out
);

    if (RAMP < 1 || RAMP >= (1 << WORD_W))
        $error("ir_mix: RAMP = %0d must be from 1 to 2^WORD_W - 1", RAMP);

    logic [WORD_W-1:0]         g;
    logic signed [23:0]        d;
    logic signed [WORD_W+25:0] p;               // (wet - dry) * gs
    logic                      s1;

    wire [WORD_W-1:0] tgt = force_dry ? '0 : target;
    wire [WORD_W:0]   gs  = {1'b0, g} + g[WORD_W-1];  // 0 .. 2^WORD_W

    always_ff @(posedge clk) begin
        s1 <= step & ~rst;
        if (rst) begin
            g   <= '0;
            out <= '0;
        end else begin
            if (step) begin
                d <= dry;
                p <= (25'(wet) - 25'(dry)) * $signed({1'b0, gs});
                if (tgt > g)      g <= (tgt - g > RAMP) ? g + RAMP : tgt;
                else if (tgt < g) g <= (g - tgt > RAMP) ? g - RAMP : tgt;
            end
            if (s1) out <= d + 24'((p + (1 << (WORD_W - 1))) >>> WORD_W);
        end
    end

endmodule
