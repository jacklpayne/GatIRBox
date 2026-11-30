// tb_system.sv
// End-to-end check of ir_engine: an SPI master model loads the three IRs and
// sets their mixes while audio frames run, and every stage's output is checked
// bit-exactly against a direct convolution and blend once it has settled.
//
//   - all stages fully wet from reset, passing the input while unloaded
//     (power-up impulse, plus stage 2's test echo), then dry with MIX = 0
//   - full, short and over-long IR loads, then three different mixes
//   - bypass on one stage
//   - reloading an IR the MCU's way (MIX to 0, load, MIX back)
//   - reloading an IR without fading first: force_dry must pull the stage
//     toward dry during the load
//   - changing a mix
//
// Small stages of different sizes keep the SPI loads short.

`timescale 1ns / 1ps

module tb_system;

    localparam int W = ir_pkg::WORD_W, COEF_W = ir_pkg::COEF_W;
    localparam int SHIFT = (W - 1) + ir_pkg::COEF_FRAC - 23;
    localparam int NL [3] = '{3, 1, 4};
    localparam int AW [3] = '{5, 5, 3};
    localparam int N  [3] = '{NL[0] << AW[0], NL[1] << AW[1], NL[2] << AW[2]};
    localparam int NMAX   = ir_pkg::max3(N[0], N[1], N[2]);
    localparam int FRAMES = 900;
    localparam int SETTLE = 12;                 // fades take at most 8 samples at RAMP = 8192
    localparam int ECHO   = 20;                 // stage 2 power-up echo tap (lane 2, address 4)

    logic mclk = 0, fclk = 0, rst = 1;
    always #40.690 mclk = ~mclk;                // 12.288 MHz
    always #3.930  fclk = ~fclk;                // 127.23 MHz

    logic               sck = 0, mosi = 0, cs_n = 1;
    logic [7:0]         cnt = 0;
    logic               frame = 0;
    logic signed [23:0] x = 0;
    logic [2:0]         bypass = '0;
    logic signed [23:0] s [3];
    logic signed [23:0] out;
    logic [2:0]         done;

    ir_engine #(
        .NLANES0(NL[0]), .TAPS_AW0(AW[0]), .NLANES1(NL[1]), .TAPS_AW1(AW[1]),
        .NLANES2(NL[2]), .TAPS_AW2(AW[2]), .RAMP(8192),
        .ECHO_TAP0(-1), .ECHO_TAP1(-1), .ECHO_TAP2(ECHO), .ECHO_GAIN('h4000),
        .MIN_WORDS(20)
    ) dut (
        .mclk(mclk), .fclk(fclk), .rst(rst),
        .spi_sck(sck), .spi_mosi(mosi), .spi_cs_n(cs_n),
        .frame(frame), .x(x), .bypass(bypass), .s(s), .out(out), .done(done),
        .spi_active(), .ir_hdr(), .ir_end(), .ir_full()
    );

    // ---------------- model ----------------
    logic signed [COEF_W-1:0] h [3][NMAX];      // what each stage should hold
    logic signed [23:0]       in [3][0:FRAMES]; // each stage's input per frame
    int                       g [3] = '{'hFFFF, 'hFFFF, 'hFFFF};  // settled gains, wet from reset

    localparam int UNITY = 'h7FFF;              // power-up impulse, tap 0
    initial foreach (h[st, t]) h[st][t] = (t == 0) ? UNITY : (st == 2 && t == ECHO) ? 'h4000 : 0;

    function automatic logic signed [23:0] clamp(input logic signed [63:0] v);
        return (v > 64'sd8388607) ? 24'sh7FFFFF : (v < -64'sd8388608) ? 24'sh800000 : v[23:0];
    endfunction

    function automatic logic signed [23:0] blend(input int d, input int w, input int gm);
        longint gs = gm + (gm >> (W - 1));
        return d + (((longint'(w) - d) * gs + (64'sd1 <<< (W - 1))) >>> W);
    endfunction

    function automatic logic signed [23:0] stage(input int st, input int k);
        logic signed [63:0] acc = 0;
        for (int t = 0; t < N[st] && t <= k; t++)
            acc += (in[st][k - t] >>> (24 - W)) * h[st][t];
        return blend(in[st][k], clamp((acc + (64'sd1 <<< (SHIFT - 1))) >>> SHIFT), g[st]);
    endfunction

    // ---------------- frames and checks ----------------
    int   n = -1, seed = 7, errors = 0, checks = 0;
    int   wet [3] = '{0, 0, 0};
    bit   check_en = 0;
    logic signed [23:0] w;

    task automatic fail(input string what, input int got, input int want);
        if (errors < 10) $display("FAIL frame %0d %0s: %0d, want %0d", n, what, got, want);
        errors++;
    endtask

    always @(posedge mclk) begin
        cnt   <= rst ? 0 : cnt + 1;
        frame <= 0;
        if (!rst && cnt == 255) begin
            if (n >= 0 && check_en) begin
                for (int st = 0; st < 3; st++) begin
                    w = stage(st, n);
                    if (s[st] !== w) fail($sformatf("stage %0d", st), s[st], w);
                    if (g[st] != 0 && w != in[st][n]) wet[st]++;
                end
                checks++;
            end
            if (n + 1 == FRAMES) begin
                fail("ran out of frames", n, FRAMES);
                $finish;
            end
            n++;
            in[0][n] = $random(seed) >>> 9;
            in[1][n] = s[0];
            in[2][n] = s[1];
            x     <= in[0][n];
            frame <= 1;
        end
    end

    // lowest stage 0 gain while tracking, to see force_dry act
    bit tracking = 0;
    int gmin     = 0;
    always @(posedge mclk)
        if (tracking && dut.u_cascade.stage[0].u_mix.g < gmin) gmin = dut.u_cascade.stage[0].u_mix.g;

    // debug outputs: frames seen (CS low) and IRn headers
    int   cs_frames = 0;
    int   hdrs [3]  = '{0, 0, 0};
    int   ends [3]  = '{0, 0, 0};
    int   fulls [3] = '{0, 0, 0};
    logic act_d     = 0;
    always @(posedge fclk) begin
        act_d <= dut.spi_active;
        if (dut.spi_active && !act_d) cs_frames++;
        for (int st = 0; st < 3; st++) begin
            if (dut.ir_hdr[st]) hdrs[st]++;
            if (dut.ir_end[st]) begin
                ends[st]++;
                if (dut.ir_full[st]) fulls[st]++;
            end
        end
    end

    task automatic frames(input int m);
        automatic int t = n + m;
        wait (n >= t);
    endtask

    // Stop checking, run an action, then wait for the fades before checking.
    task automatic quiet;  check_en = 0; endtask
    task automatic resume; frames(SETTLE); check_en = 1; endtask

    // ---------------- SPI master, 10 MHz ----------------
    task automatic bits(input logic [W-1:0] v);
        for (int b = 0; b < W; b++) begin
            mosi = v[W-1-b];
            #50 sck = 1;
            #50 sck = 0;
        end
    endtask

    task automatic hdr(input logic [7:0] b);
        for (int i = 7; i >= 0; i--) begin
            mosi = b[i];
            #50 sck = 1;
            #50 sck = 0;
        end
    endtask

    task automatic ir(input int st, input int cnt_w);
        #50 cs_n = 0;
        #50 hdr(8'hA8 | st);
        for (int k = 0; k < cnt_w; k++) begin
            automatic logic [W-1:0] v = (st == 2) ? $urandom : ($urandom & 16'h0FFF) - 16'h0800;
            bits(v);
            if (k < N[st]) h[st][k] = v;
        end
        #50 cs_n = 1;
        #100;
        for (int k = cnt_w; k < N[st]; k++) h[st][k] = 0;
    endtask

    task automatic mix(input int st, input logic [W-1:0] v);
        #50 cs_n = 0;
        #50 hdr(8'hAB + st);
        bits(v);
        #50 cs_n = 1;
        #100;
    endtask

    // ---------------- sequence ----------------
    initial begin
        repeat (20) @(posedge mclk);
        rst = 0;

        // wet from reset; unloaded stages pass the input (impulse, 1 - 2^-15)
        frames(SETTLE); check_en = 1;
        frames(40);

        // MIX = 0: dry
        quiet;
        for (int st = 0; st < 3; st++) begin mix(st, 16'h0000); g[st] = 0; end
        resume;
        frames(40);

        // load all three while audio runs, then mix
        quiet;
        ir(0, N[0]);                            // full
        ir(1, 20);                              // short: zero tail
        ir(2, N[2] + 5);                        // over-long: extra ignored
        mix(0, 16'hFFFF); g[0] = 'hFFFF;
        mix(1, 16'h8000); g[1] = 'h8000;
        mix(2, 16'h3000); g[2] = 'h3000;
        resume;
        frames(150);

        // bypass stage 1
        quiet; bypass[1] = 1; g[1] = 0; resume;
        frames(60);
        quiet; bypass[1] = 0; g[1] = 'h8000; resume;
        frames(60);

        // reload IR2 the MCU's way
        quiet;
        mix(2, 0); g[2] = 0;
        frames(SETTLE);
        ir(2, 9);
        mix(2, 16'hC000); g[2] = 'hC000;
        resume;
        frames(100);

        // reload IR0 without fading first: the 50-word load lasts about 4
        // frames, so force_dry should take g at least 2 steps down
        quiet;
        gmin = 'hFFFF; tracking = 1;
        ir(0, 50);
        tracking = 0;
        if (gmin > 'hFFFF - 2 * 8192) fail("force_dry during load, stage 0 gain", gmin, 'hFFFF - 2 * 8192);
        resume;
        frames(100);

        // change a mix
        quiet; mix(0, 16'h4000); g[0] = 'h4000; resume;
        frames(100);

        if (wet[0] < 300 || wet[1] < 300 || wet[2] < 300) fail("test too weak", wet[0], wet[2]);
        if (cs_frames != 14) fail("spi_active frames", cs_frames, 14);  // 5 IR + 9 MIX frames
        if (hdrs[0] != 2 || hdrs[1] != 1 || hdrs[2] != 2) fail("IR headers (0 / 2)", hdrs[0], hdrs[2]);
        if (ends[0] != 2 || ends[1] != 1 || ends[2] != 2) fail("IR frame ends (0 / 2)", ends[0], ends[2]);
        // >= 20 words: IR0 96 and 50, IR1 20, IR2 32 (of 37 sent) but not 9
        if (fulls[0] != 2 || fulls[1] != 1 || fulls[2] != 1) fail("full IR frames (0 / 2)", fulls[0], fulls[2]);
        if (errors == 0)
            $display("PASS: %0d frames checked bit-exact (%0d / %0d / %0d wet)", checks, wet[0], wet[1], wet[2]);
        else
            $display("FAIL: %0d errors", errors);
        $finish;
    end

endmodule
