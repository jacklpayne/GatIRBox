// tb_ir_mix.sv
// Checks ir_mix bit-exactly against a model of the blend and slew, with
// random and full-scale dry / wet: full-scale ramp time, landing exactly on a
// target that isn't a multiple of RAMP, retargeting mid-ramp, force_dry, and
// exact dry / wet at the end points.

`timescale 1ns / 1ps

module tb_ir_mix;

    localparam int W = ir_pkg::WORD_W, RAMP = 64;
    localparam int FULL = (1 << W) - 1;

    logic clk = 0, rst = 1;
    always #40.690 clk = ~clk;                  // 12.288 MHz

    logic               step = 0, force_dry = 0;
    logic [W-1:0]       target = '0;
    logic signed [23:0] dry = 0, wet = 0, out;

    ir_mix #(.RAMP(RAMP), .WORD_W(W)) dut (
        .clk(clk), .rst(rst), .step(step), .target(target), .force_dry(force_dry),
        .dry(dry), .wet(wet), .out(out)
    );

    // ---------------- model ----------------
    int g = 0;                                  // model gain
    int errors = 0, steps = 0, seed = 5;

    function automatic logic signed [23:0] blend(input int d, input int w, input int gm);
        longint gs = gm + (gm >> (W - 1));
        return d + (((longint'(w) - d) * gs + (64'sd1 <<< (W - 1))) >>> W);
    endfunction

    task automatic fail(input string what, input int got, input int want);
        if (errors < 10) $display("FAIL step %0d %0s: %0d, want %0d", steps, what, got, want);
        errors++;
    endtask

    // One sample: check out against the model, then advance the model's slew.
    task automatic sample(input int d, input int w);
        int tgt, want;
        @(negedge clk);
        dry  = d;
        wet  = w;
        step = 1;
        @(negedge clk);
        step = 0;
        @(negedge clk);
        want = blend(d, w, g);
        if (out !== 24'(want)) fail("out", out, want);
        if (longint'(want - d) * (want - w) > 0) fail("out outside dry..wet", want, d);
        tgt = force_dry ? 0 : target;
        if (tgt > g)      g = (tgt - g > RAMP) ? g + RAMP : tgt;
        else if (tgt < g) g = (g - tgt > RAMP) ? g - RAMP : tgt;
        @(negedge clk);
        if (dut.g !== W'(g)) fail("g", dut.g, g);
        steps++;
    endtask

    function automatic int rnd24();
        return $random(seed) >>> 8;
    endfunction

    // Samples until g reaches the target; returns how many it took.
    task automatic settle(output int n);
        int tgt;
        n = 0;
        tgt = force_dry ? 0 : target;
        while (g != tgt && n < 5000) begin
            sample(rnd24(), rnd24());
            n++;
        end
        if (g != tgt) fail("never settled", g, tgt);
    endtask

    int n;

    initial begin
        repeat (4) @(posedge clk);
        rst = 0;

        // full dry: out is exactly dry
        repeat (20) sample(rnd24(), rnd24());

        // 0 -> full wet takes ceil(65535 / 64) = 1024 samples, then exactly wet
        target = FULL;
        settle(n);
        if (n != (FULL + RAMP - 1) / RAMP) fail("full-scale ramp samples", n, (FULL + RAMP - 1) / RAMP);
        repeat (20) begin
            automatic int d = rnd24(), w = rnd24();
            sample(d, w);
            if (out !== 24'(w)) fail("full wet", out, w);
        end

        // full-scale extremes at full wet, half and dry
        sample(24'sh7FFFFF, 24'sh800000);
        sample(24'sh800000, 24'sh7FFFFF);
        target = 16'h8000;
        settle(n);
        sample(24'sh7FFFFF, 24'sh800000);
        sample(24'sh800000, 24'sh7FFFFF);

        // a target that isn't a multiple of RAMP, from above and below
        target = 16'h1234;
        settle(n);
        target = 16'hFEDC;
        settle(n);
        target = 16'h0007;
        settle(n);

        // retarget mid-ramp
        target = FULL;
        repeat (100) sample(rnd24(), rnd24());
        target = 16'h4321;
        settle(n);

        // force_dry ramps to 0 regardless of target, then releases
        target   = FULL;
        settle(n);
        force_dry = 1;
        settle(n);
        if (n != (FULL + RAMP - 1) / RAMP) fail("force_dry ramp samples", n, (FULL + RAMP - 1) / RAMP);
        repeat (20) begin
            automatic int d = rnd24(), w = rnd24();
            sample(d, w);
            if (out !== 24'(d)) fail("forced dry", out, d);
        end
        force_dry = 0;
        settle(n);

        // random targets, some changed before landing
        repeat (40) begin
            target = $random(seed);
            repeat ($urandom_range(1, 600)) sample(rnd24(), rnd24());
        end
        settle(n);

        if (errors == 0) $display("PASS: %0d samples checked bit-exact", steps);
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end

endmodule
