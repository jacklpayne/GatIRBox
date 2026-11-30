// tb_cascade.sv
// Checks ir_cascade's three stages bit-exactly against a direct convolution and
// blend, at the real MCLK / FCLK ratio. Coefficients from gen_tb_mem.py are
// loaded through the three write ports together (stage 1 backwards) before
// reset is released. Each stage is checked against the input the design gave
// it, the previous stage's output a frame earlier, which also checks the
// pipelining.
//
// Default: small stages of different sizes (one with a single lane), 600
// frames (impulse, silence, then noise): all wet, then partial mixes and each
// stage forced dry in turn.
// +define+FULL: the real stage sizes from ir_pkg with random coefficients, 150
// frames of noise, to check that all three finish well inside the 256-MCLK
// frame.

`timescale 1ns / 1ps

module tb_cascade;

    localparam int WORD_W = ir_pkg::WORD_W, COEF_W = ir_pkg::COEF_W;
    localparam int SHIFT  = (WORD_W - 1) + ir_pkg::COEF_FRAC - 23;
    localparam int WET    = (1 << WORD_W) - 1;

`ifdef FULL
    localparam int NL [3] = '{ir_pkg::NLANES0, ir_pkg::NLANES1, ir_pkg::NLANES2};
    localparam int AW [3] = '{ir_pkg::TAPS_AW0, ir_pkg::TAPS_AW1, ir_pkg::TAPS_AW2};
    localparam int FRAMES = 150, QUIET = 0;
    localparam     PRE    = "tb_f";
`else
    localparam int NL [3] = '{3, 1, 4};
    localparam int AW [3] = '{5, 5, 3};
    localparam int FRAMES = 600, QUIET = 60;
    localparam     PRE    = "tb_s";
`endif
    localparam int N [3]  = '{NL[0] << AW[0], NL[1] << AW[1], NL[2] << AW[2]};
    localparam int NMAX   = (N[0] > N[1] ? N[0] : N[1]) > N[2] ? (N[0] > N[1] ? N[0] : N[1]) : N[2];
    localparam int NLMAX  = (NL[0] > NL[1] ? NL[0] : NL[1]) > NL[2] ? (NL[0] > NL[1] ? NL[0] : NL[1]) : NL[2];
    localparam int AWMAX  = (AW[0] > AW[1] ? AW[0] : AW[1]) > AW[2] ? (AW[0] > AW[1] ? AW[0] : AW[1]) : AW[2];
    localparam int LANE_W = ir_pkg::lane_w(NLMAX);

    localparam int SETTLE  = 12;                // fades take at most 8 samples at RAMP = 8192
    localparam int CHG [4] = '{150, 250, 350, 450};

    // Settled gain of stage s from frame k; the stimulus below sets it.
    function automatic int gain(input int s, input int k);
        case (s)
            0:       return (k >= 450) ? 0       : (k >= 150) ? 'h6000 : WET;
            1:       return (k >= 450) ? 'h3000 : (k >= 350) ? 0       : WET;
            default: return (k >= 250 && k < 350) ? 0 : WET;
        endcase
    endfunction

    logic mclk = 0, fclk = 0, rst = 1;
    always #40.690 mclk = ~mclk;                // 12.288 MHz
    always #3.930  fclk = ~fclk;                // 127.23 MHz

    logic [7:0]              cnt = 0;
    logic                    frame = 0;
    logic [2:0][WORD_W-1:0]  tgt = {3{WORD_W'(WET)}};
    logic [2:0]              dry = '0;
    logic signed [23:0]      x = 0;
    logic signed [23:0]      s [3];
    logic signed [23:0]      out;
    logic [2:0]              done;

    logic [2:0]              cwe = '0;
    logic [2:0][LANE_W-1:0]  clane = '0;
    logic [2:0][AWMAX-1:0]   caddr = '0;
    logic [2:0][COEF_W-1:0]  cdata = '0;

    ir_cascade #(
        .NLANES0(NL[0]), .TAPS_AW0(AW[0]),
        .NLANES1(NL[1]), .TAPS_AW1(AW[1]),
        .NLANES2(NL[2]), .TAPS_AW2(AW[2]), .RAMP(8192)
    ) dut (
        .mclk(mclk), .fclk(fclk), .rst(rst), .frame(frame), .x(x),
        .mix_target(tgt), .force_dry(dry), .s(s), .out(out), .done(done),
        .cwe(cwe), .clane(clane), .caddr(caddr), .cdata(cdata)
    );

    // ---------------- model ----------------
    logic signed [COEF_W-1:0] h0 [N[0]], h1 [N[1]], h2 [N[2]];   // tap k on line k
    logic signed [23:0]       in [3][0:FRAMES]; // each stage's input per frame

    function automatic logic signed [COEF_W-1:0] coef(input int st, input int t);
        case (st)
            0:       return h0[t];
            1:       return h1[t];
            default: return h2[t];
        endcase
    endfunction

    function automatic logic signed [23:0] clamp(input logic signed [63:0] v);
        return (v > 64'sd8388607) ? 24'sh7FFFFF : (v < -64'sd8388608) ? 24'sh800000 : v[23:0];
    endfunction

    // ir_mix: dry + g * (wet - dry), g scaled so all ones is exactly wet.
    function automatic logic signed [23:0] blend(input int d, input int w, input int g);
        longint gs = g + (g >> (WORD_W - 1));
        return d + (((longint'(w) - d) * gs + (64'sd1 <<< (WORD_W - 1))) >>> WORD_W);
    endfunction

    // Output of stage st for frame k, settled, with the engine's rounding.
    function automatic logic signed [23:0] stage(input int st, input int k);
        logic signed [63:0] acc = 0;
        for (int t = 0; t < N[st] && t <= k; t++)
            acc += (in[st][k - t] >>> (24 - WORD_W)) * coef(st, t);
        return blend(in[st][k], clamp((acc + (64'sd1 <<< (SHIFT - 1))) >>> SHIFT), gain(st, k));
    endfunction

    function automatic bit changing(input int k);
        foreach (CHG[i]) if (k >= CHG[i] && k < CHG[i] + SETTLE) return 1;
        return 0;
    endfunction

    // ---------------- stimulus and checks ----------------
    int   n = -1, seed = 11, errors = 0, checks = 0, sat = 0;
    int   wet [3] = '{0, 0, 0};
    int   lat = 0, lat_max = 0;
    real  t0 = 0;
    logic [2:0] got = '0;
    logic signed [23:0] w;

    task automatic fail(input string what, input int gotv, input int want);
        if (errors < 10) $display("FAIL frame %0d %0s: %0d, want %0d", n, what, gotv, want);
        errors++;
    endtask

    always @(posedge mclk) begin
        cnt   <= rst ? 0 : cnt + 1;
        frame <= 0;

        if (|done) begin
            lat = ($realtime - t0) / 81.38;
            if (lat > lat_max) lat_max = lat;
        end
        got = got | done;

        if (!rst && cnt == 255) begin
            if (n >= 0) begin
                if (got != 3'b111) fail("missing result", got, 7);
                if (n >= SETTLE && !changing(n)) begin
                    for (int st = 0; st < 3; st++) begin
                        w = stage(st, n);
                        if (s[st] !== w) fail($sformatf("stage %0d", st), s[st], w);
                        if (gain(st, n) != 0 && w != in[st][n]) wet[st]++;
                    end
                    if (out !== s[2]) fail("out", out, s[2]);
                    if (s[2] == 24'sh7FFFFF || s[2] == 24'sh800000) sat++;
                    checks++;
                end
            end
            got = '0;

            if (n + 1 == FRAMES) begin
`ifndef FULL
                if (wet[0] < 100 || wet[1] < 100 || wet[2] < 100 || sat == 0)
                    fail("test too weak", wet[0] < wet[1] ? wet[0] : wet[1], wet[2]);
`endif
                if (lat_max >= 250) fail("late result (MCLK)", lat_max, 250);
                if (errors == 0)
                    $display("PASS: %0d frames checked bit-exact (%0d / %0d / %0d wet, %0d saturated), results by MCLK %0d of 256",
                             checks, wet[0], wet[1], wet[2], sat, lat_max);
                else
                    $display("FAIL: %0d errors", errors);
                $finish;
            end

            n++;
            in[0][n] = (n == 0 && QUIET > 0) ? 24'sh400000 : (n < QUIET) ? 24'sd0 : ($random(seed) >>> 9);
            in[1][n] = s[0];                    // the stages latch these next clock
            in[2][n] = s[1];
            x     <= in[0][n];
            frame <= 1;
            case (n)
                150: tgt[0] <= WORD_W'('h6000);
                250: dry[2] <= 1;
                350: begin dry[1] <= 1; dry[2] <= 0; end
                450: begin dry[0] <= 1; dry[1] <= 0; tgt[1] <= WORD_W'('h3000); end
                default: ;
            endcase
            t0 = $realtime;
        end
    end

    // Load all three stages through their write ports at once, stage 1
    // backwards, then release reset.
    initial begin
        $readmemh({PRE, "0.mem"}, h0);
        $readmemh({PRE, "1.mem"}, h1);
        $readmemh({PRE, "2.mem"}, h2);
        for (int k = 0; k < NMAX; k++) begin
            @(posedge fclk);
            for (int st = 0; st < 3; st++) begin
                if (k < N[st]) begin
                    automatic int kk = (st == 1) ? N[st] - 1 - k : k;
                    cwe[st]   <= 1;
                    clane[st] <= kk >> AW[st];
                    caddr[st] <= kk & ((1 << AW[st]) - 1);
                    cdata[st] <= coef(st, kk);
                end else begin
                    cwe[st] <= 0;
                end
            end
        end
        @(posedge fclk);
        cwe <= '0;
        repeat (20) @(posedge mclk);
        rst = 0;
    end

endmodule
