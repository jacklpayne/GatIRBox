// tb_cascade.v
// Checks ir_cascade bit-exactly against a direct convolution, at the real
// MCLK / FCLK ratio. Stage 2 is checked against the s1 the design produced,
// which also checks the one-frame pipelining.
//
// Default: small random stages from gen_tb_mem.py, 600 frames (impulse,
// silence, then noise), with each stage switched off and back on.
// +define+FULL: the real stages from ir/*.mem for 150 frames of noise, to check
// that both finish well inside the 256-MCLK frame.

`timescale 1ns / 1ps
`include "ir_params.vh"

module tb_cascade;

    localparam integer WORD_W = `IR_WORD_W, COEF_W = `IR_COEF_W;
    localparam integer SHIFT  = (WORD_W - 1) + `IR_COEF_FRAC - 23;

`ifdef FULL
    localparam integer N1 = 18, A1 = 11, N2 = 4, A2 = 11, FRAMES = 150, QUIET = 0;
    localparam         F1 = "../../ir/stage1.mem", F2 = "../../ir/stage2.mem";
`else
    localparam integer N1 = 3, A1 = 5, N2 = 2, A2 = 4, FRAMES = 600, QUIET = 60;
    localparam         F1 = "tb_s1.mem", F2 = "tb_s2.mem";
`endif
    localparam integer T1 = 1 << A1, T2 = 1 << A2;
    localparam integer OFF2 = 300, OFF1 = 450;  // stage 2 off at OFF2; stage 1 off, stage 2 on at OFF1
    localparam integer SETTLE = 12;             // fades take 8 samples at RAMP = 4096

    reg mclk = 0, fclk = 0, rst = 1;
    always #40.690 mclk = ~mclk;                // 12.288 MHz
    always #3.930  fclk = ~fclk;                // 127.23 MHz

    reg  [7:0]         cnt = 0;
    reg                frame = 0, on1 = 1, on2 = 1;
    reg  signed [23:0] x = 0;
    wire signed [23:0] s1, out;
    wire               done1, done2;

    ir_cascade #(
        .S1_NLANES(N1), .S1_TAPS_AW(A1), .S1_COEF(F1),
        .S2_NLANES(N2), .S2_TAPS_AW(A2), .S2_COEF(F2), .RAMP(4096)
    ) dut (
        .mclk(mclk), .fclk(fclk), .rst(rst), .frame(frame), .x(x), .on1(on1), .on2(on2),
        .s1(s1), .out(out), .done1(done1), .done2(done2)
    );

    // ---------------- model ----------------
    reg [N1*COEF_W-1:0] c1 [0:T1-1];
    reg [N2*COEF_W-1:0] c2 [0:T2-1];
    reg signed [23:0] xs [0:FRAMES];            // stage 1 input
    reg signed [23:0] us [0:FRAMES];            // stage 2 input: s1, one frame late

    initial begin
        $readmemh(F1, c1);
        $readmemh(F2, c2);
    end

    function signed [23:0] clamp(input signed [63:0] s);
        clamp = (s > 64'sd8388607) ? 24'sh7FFFFF : (s < -64'sd8388608) ? 24'sh800000 : s[23:0];
    endfunction

    // Stage output for frame k: in + on * IR(in), with the engine's rounding.
    function signed [23:0] stage(input integer s, input integer k, input on);
        reg signed [63:0]       acc;
        reg [N1*COEF_W-1:0]     w1;
        reg [N2*COEF_W-1:0]     w2;
        reg signed [COEF_W-1:0] c;
        reg signed [WORD_W-1:0] xw;
        integer t;
        begin
            acc = 0;
            for (t = 0; t < (s == 1 ? N1 * T1 : N2 * T2) && t <= k; t = t + 1) begin
                w1  = c1[t % T1];
                w2  = c2[t % T2];
                c   = (s == 1) ? w1[(t / T1) * COEF_W +: COEF_W] : w2[(t / T2) * COEF_W +: COEF_W];
                xw  = ((s == 1) ? xs[k - t] : us[k - t]) >>> (24 - WORD_W);
                acc = acc + xw * c;
            end
            stage = clamp(((s == 1) ? xs[k] : us[k]) + (on ? clamp((acc + (64'sd1 <<< (SHIFT - 1))) >>> SHIFT) : 24'sd0));
        end
    endfunction

    // ---------------- stimulus and checks ----------------
    integer n = -1, seed = 11, errors = 0, checks = 0, wet1 = 0, wet2 = 0, sat = 0;
    integer lat = 0, lat_max = 0;
    real    t0 = 0;
    reg     got1 = 0, got2 = 0, was1 = 1, was2 = 1;
    reg signed [23:0] w;

    task fail(input [8*40-1:0] what, input signed [23:0] got, input signed [23:0] want);
        begin
            if (errors < 10) $display("FAIL frame %0d %0s: %0d, want %0d", n, what, got, want);
            errors = errors + 1;
        end
    endtask

    always @(posedge mclk) begin
        cnt   <= rst ? 0 : cnt + 1;
        frame <= 0;

        if (done1 || done2) begin
            lat = ($realtime - t0) / 81.38;
            if (lat > lat_max) lat_max = lat;
        end
        if (done1) got1 = 1;
        if (done2) got2 = 1;

        if (!rst && cnt == 255) begin
            if (n >= 0) begin
                if (!got1 || !got2) fail("missing result", got1, got2);
                if (n >= SETTLE && !(n >= OFF2 && n < OFF2 + SETTLE) && !(n >= OFF1 && n < OFF1 + SETTLE)) begin
                    w = stage(1, n, was1);
                    if (s1 !== w) fail("stage 1", s1, w);
                    if (was1 && w != xs[n]) wet1 = wet1 + 1;
                    w = stage(2, n, was2);
                    if (out !== w) fail("stage 2", out, w);
                    if (was2 && w != us[n]) wet2 = wet2 + 1;
                    if (w == 24'sh7FFFFF || w == 24'sh800000) sat = sat + 1;
                    checks = checks + 1;
                end
            end
            got1 = 0;
            got2 = 0;

            if (n + 1 == FRAMES) begin
`ifndef FULL
                if (wet1 < 100 || wet2 < 100 || sat == 0) fail("test too weak", wet1, wet2);
`endif
                if (lat_max >= 250) fail("late result (MCLK)", lat_max, 250);
                if (errors == 0)
                    $display("PASS: %0d frames checked bit-exact (%0d / %0d wet, %0d saturated), results by MCLK %0d of 256",
                             checks, wet1, wet2, sat, lat_max);
                else
                    $display("FAIL: %0d errors", errors);
                $finish;
            end

            n     = n + 1;
            us[n] = s1;                         // stage 2 latches this s1 next clock
            xs[n] = (n == 0 && QUIET > 0) ? 24'sh400000 : (n < QUIET) ? 24'sd0 : ($random(seed) >>> 9);
            x     <= xs[n];
            frame <= 1;
            if (n == OFF2) on2 <= 0;
            if (n == OFF1) begin on1 <= 0; on2 <= 1; end
            was1 = (n < OFF1);
            was2 = (n < OFF2) || (n >= OFF1);
            t0   = $realtime;
        end
    end

    initial begin
        repeat (20) @(posedge mclk);
        rst = 0;
    end

endmodule
