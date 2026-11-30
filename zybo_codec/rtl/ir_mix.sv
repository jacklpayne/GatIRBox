// ir_mix.sv
// out = dry + g * wet. g ramps toward 1 (on) or 0 (off) by RAMP / 32768 per
// step: 1024 samples (21 ms) at RAMP = 32. out is valid 2 clocks after step.

module ir_mix #(
    parameter int RAMP = 32                     // must divide 32768
)(
    input  logic               clk,
    input  logic               rst,
    input  logic               step,            // once per sample
    input  logic               on,
    input  logic signed [23:0] dry,
    input  logic signed [23:0] wet,
    output logic signed [23:0] out
);

    function automatic logic signed [23:0] sat(input logic signed [42:0] s);
        return (s > 43'sd8388607) ? 24'sh7FFFFF : (s < -43'sd8388608) ? 24'sh800000 : s[23:0];
    endfunction

    logic [15:0]        g;                      // Q1.15
    logic signed [23:0] d;
    logic signed [40:0] p;
    logic               s1;

    always_ff @(posedge clk) begin
        s1 <= step & ~rst;
        if (rst) begin
            g   <= '0;
            out <= '0;
        end else begin
            if (step) begin
                d <= dry;
                p <= wet * $signed({1'b0, g});
                if ( on && g != 16'd32768) g <= g + RAMP;
                if (!on && g != 16'd0)     g <= g - RAMP;
            end
            if (s1) out <= sat(((d <<< 15) + p + 43'sd16384) >>> 15);
        end
    end

endmodule
